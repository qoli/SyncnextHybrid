import Combine
import XCTest
@testable import SyncnextHybrid

@MainActor
final class HybridAudioSelectionObservationTests: XCTestCase {
    private final class Engine {
        @Published var tracks = [1, 2]
        @Published var selectedID: Int? = 1
    }

    func testTrackListRefreshCannotHideSelectionOrPublishItWithOldRevision() async {
        let engine = Engine()
        var revision = 0
        var snapshots: [(Int?, Int)] = []
        let refreshed = expectation(description: "track list and selection refreshed")
        refreshed.expectedFulfillmentCount = 2
        let refresh: @MainActor () -> Void = {
            snapshots.append((engine.selectedID, revision))
            refreshed.fulfill()
        }
        let tracks = engine.$tracks.dropFirst().sink { _ in
            Task { @MainActor in refresh() }
        }
        let selection = HybridAudioSelectionObservation.observe(
            engine.$selectedID,
            onChange: { _ in revision += 1 },
            refresh: refresh
        )
        defer { tracks.cancel(); selection.cancel() }

        // Native HLS publishes the list and the selected index in one actor turn.
        engine.tracks = [1, 2, 3]
        engine.selectedID = 2
        XCTAssertEqual(revision, 1)
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertEqual(snapshots.map(\.0), [2, 2])
        XCTAssertEqual(snapshots.map(\.1), [1, 1])
    }

    func testDuplicateAndRapidSelectionsInvalidateOnlyOnTransitions() {
        let engine = Engine()
        var changes: [Int?] = []
        let selection = HybridAudioSelectionObservation.observe(
            engine.$selectedID,
            onChange: { changes.append($0) },
            refresh: {}
        )
        defer { selection.cancel() }

        engine.selectedID = 1
        XCTAssertTrue(changes.isEmpty)
        engine.selectedID = 2
        engine.selectedID = 2
        engine.selectedID = 1
        engine.selectedID = nil
        engine.selectedID = nil
        engine.selectedID = 1
        XCTAssertEqual(changes, [2, 1, nil, 1])
    }
}
