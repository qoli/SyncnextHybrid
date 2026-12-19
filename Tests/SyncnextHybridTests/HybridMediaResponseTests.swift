import Foundation
import XCTest
@testable import SyncnextHybrid

final class HybridMediaResponseTests: XCTestCase {
    private let source = String(repeating: "a", count: 64)

    func testActualTransportResponseFormatPreservesStatusAndIdentity() throws {
        // seq=500 is not an HTTP 500 (the original incident's diagnostic trap).
        let response = try XCTUnwrap(HybridMediaResponse(diagnosticLine:
            "MEDIA_REQUEST event=response request=example sourceID=\(source) "
                + "resourceID=\(source) transport=avio-held-http1 range=bytes=3296886784- "
                + "seq=500 uptimeMs=100 bytes=0 deltaBytes=0 cancelRequested=false "
                + "afterCancelBytes=0 finished=false status=404"
        ))
        XCTAssertEqual(response.status, 404)
        XCTAssertEqual(response.sourceID, source)
        XCTAssertEqual(response.resourceID, source)
    }

    func testFinishedTransferRequiresUncancelledFailureAndPreservesResource() throws {
        let resource = String(repeating: "b", count: 64)
        let prefix = "MEDIA_REQUEST event=finished sourceID=\(source) resourceID=\(resource) "
            + "transport=avio-range finished=true "
        let line = prefix + "cancelRequested=false errorCode=-1005"
        let transfer = try XCTUnwrap(HybridMediaTransfer(diagnosticLine: line))
        XCTAssertTrue(transfer.isAVIO)
        XCTAssertEqual(transfer.result, .transportError(NSURLErrorNetworkConnectionLost))
        XCTAssertEqual(transfer.resourceID, resource)
        XCTAssertNil(HybridMediaResponse(diagnosticLine: line))
        for suffix in ["cancelRequested=true errorCode=-1005", "cancelRequested=false errorCode=-999",
                       "cancelRequested=false errorCode=0", "errorCode=-1001"] {
            XCTAssertNil(HybridMediaTransfer(diagnosticLine: prefix + suffix))
        }
    }

    func testProgressAndUnclassifiedLinesCannotBecomeFailures() {
        for line in [
            "MEDIA_REQUEST event=progress sourceID=\(source) resourceID=\(source) seq=500 bytes=404",
            "MEDIA_REQUEST event=response sourceID=\(source) resourceID=\(source)",
            "MEDIA_REQUEST event=response sourceID=invalid resourceID=\(source) status=404",
            "unrelated event=response sourceID=\(source) resourceID=\(source) status=404",
        ] {
            XCTAssertNil(HybridMediaResponse(diagnosticLine: line))
        }
    }

    func testSourceRebindingPreservesOptionsAndExternalSubtitle() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/old"))
        let newURL = try XCTUnwrap(URL(string: "https://example.invalid/new"))
        let subtitle = HybridExternalSubtitle(url: url.appendingPathExtension("srt"), language: "zh")
        let request = try HybridPlaybackRequest(
            url: url, httpHeaders: ["Authorization": "old-fixture"], heldSourceConnection: true,
            externalSubtitles: [subtitle], preferredAudioLanguages: ["ja"],
            preferredSubtitleLanguages: ["zh"], preferredForwardBufferDuration: 30,
            preferDualLayerDolbyVision: true
        )
        let renewed = try request.replacingSource(url: newURL, httpHeaders: ["X-Fixture": "new"], initialPosition: 2364.74,
                                                 initialAudioTrackID: 2)
        XCTAssertEqual(renewed.url, newURL)
        XCTAssertEqual(renewed.httpHeaders, ["X-Fixture": "new"])
        XCTAssertEqual(renewed.initialPosition, 2364.74)
        XCTAssertEqual(renewed.initialAudioTrackID, 2)
        XCTAssertEqual(renewed.externalSubtitles, [subtitle])
        XCTAssertEqual(renewed.preferredAudioLanguages, ["ja"])
        XCTAssertEqual(renewed.preferredSubtitleLanguages, ["zh"])
        XCTAssertEqual(renewed.preferredForwardBufferDuration, 30)
        XCTAssertTrue(renewed.heldSourceConnection)
        XCTAssertTrue(renewed.preferDualLayerDolbyVision)
    }
}
