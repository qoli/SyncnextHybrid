import AetherEngine
import AVFoundation
import XCTest
@testable import SyncnextHybrid

final class HybridHeadphoneSpatialAudioTests: XCTestCase {
    func testHeadphoneRequestSurvivesRenewalButNeverTakesOverLiveHLS() throws {
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/video"))
        XCTAssertFalse(try HybridPlaybackRequest(url: url).headphoneSpatialAudio)
        let request = try HybridPlaybackRequest(url: url, objectAudioRendering: .apac(.l714), headphoneSpatialAudio: true)
        let renewed = try request.replacingSource(url: url, httpHeaders: [:], initialPosition: 12)
        XCTAssertTrue(renewed.headphoneSpatialAudio)
        XCTAssertFalse(renewed.stereoSurround)
        for admission in [HybridRemoteSourceAdmission.aetherDefault(.confirmedNonHLS), .hlsVOD, .hlsLive,
                          .hlsVODHEVCMPEGTS(duration: 8, evidence: .standardStreamType(0x24))] {
            let options = HybridPlaybackPlan.make(request: renewed, externalSubtitles: [], admission: admission).options
            XCTAssertEqual(options.objectAudioRendering, .apac(.l714))
            XCTAssertEqual(options.audioShaping.clamped.binaural, admission != .hlsLive)
            XCTAssertEqual(options.audioShaping.clamped.stereoSurround, admission != .hlsLive)
            XCTAssertEqual(options.nativeRemoteHLS, admission == .hlsLive || admission == .hlsVOD)
        }
        let off = try renewed.replacingSource(url: url, httpHeaders: [:], initialPosition: 34, headphoneSpatialAudio: false)
        XCTAssertFalse(off.headphoneSpatialAudio)
        let plan = HybridPlaybackPlan.make(request: off, externalSubtitles: [], admission: .hlsVOD)
        XCTAssertFalse(plan.options.audioShaping.isActive)
    }

    func testHeadphonesOverrideSpeakersWithoutClearingOtherShaping() {
        var shaping = AudioShaping(dialogueGainDB: 3)
        HybridSurroundMode(stereoSurround: true, headphoneSpatialAudio: true).apply(to: &shaping)
        XCTAssertTrue(shaping.clamped.binaural && shaping.clamped.stereoSurround)
        HybridSurroundMode(stereoSurround: true, headphoneSpatialAudio: false).apply(to: &shaping)
        XCTAssertTrue(shaping.clamped.stereoSurround)
        XCTAssertFalse(shaping.binaural)
        HybridSurroundMode.off.apply(to: &shaping)
        XCTAssertEqual(shaping, AudioShaping(dialogueGainDB: 3))
    }

    @MainActor
    func testItemSpatializationIsSuppressedAndRestoredOnReplacementAndStop() {
        let policy = HybridBinauralItemPolicy()
        let first = AVPlayerItem(asset: AVMutableComposition())
        let second = AVPlayerItem(asset: AVMutableComposition())
        first.allowedAudioSpatializationFormats = .multichannel
        let secondOriginal = second.allowedAudioSpatializationFormats
        policy.update(first)
        policy.update(first)
        XCTAssertTrue(first.allowedAudioSpatializationFormats.isEmpty)
        policy.update(second)
        XCTAssertEqual(first.allowedAudioSpatializationFormats, .multichannel)
        XCTAssertTrue(second.allowedAudioSpatializationFormats.isEmpty)
        policy.update(nil)
        XCTAssertEqual(second.allowedAudioSpatializationFormats, secondOriginal)
    }
}
