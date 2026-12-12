import XCTest
@testable import SyncnextHybrid

final class HybridProxyClientRecoveryTests: XCTestCase {
    private var recovery = HybridProxyClientRecovery.idle

    private func sample(
        _ uptime: Double, _ lag: Double, waiting: Bool = false, generation: UInt64 = 6
    ) -> Bool {
        recovery.shouldCorrect(
            generation: generation, waiting: waiting, lag: lag, uptime: uptime
        )
    }

    func testVP9WaitAndResumeCorrectOnlyThePersistentClientLag() {
        XCTAssertFalse(sample(10.251, 76.235 - 75.880, waiting: true))
        XCTAssertFalse(sample(11.093, 77.122 - 75.880, waiting: true))
        XCTAssertFalse(sample(11.297, 77.235 - 76.119))
        XCTAssertFalse(sample(11.506, 77.485 - 76.328))
        XCTAssertTrue(sample(11.720, 77.735 - 76.542))
        XCTAssertFalse(sample(12, 1, waiting: true))
        recovery.didComplete(generation: 6)
        XCTAssertFalse(sample(12.5, 1, waiting: true))
        XCTAssertFalse(sample(13, 1))
        XCTAssertFalse(sample(14, 1))
        // After realignment a separate stall can recover in the same generation.
        XCTAssertFalse(sample(15, 0.1))
        XCTAssertFalse(sample(16, 1, waiting: true))
        XCTAssertFalse(sample(17, 1))
        XCTAssertTrue(sample(17.25, 1))
    }

    func testNoWaitTransientOrInvalidLagNeverSeeks() {
        XCTAssertFalse(sample(1, 2))
        XCTAssertFalse(sample(2, 2))
        for delta in [0.5, -1, .nan, .infinity] {
            XCTAssertFalse(sample(3, 1, waiting: true))
            XCTAssertFalse(sample(4, 1))
            XCTAssertFalse(sample(4.2, delta))
            XCTAssertFalse(sample(5, 1))
            XCTAssertFalse(sample(6, 1))
        }
    }

    func testNewNavigationDiscardsConfirmationAndOldCompletion() {
        XCTAssertFalse(sample(1, 0, waiting: true))
        XCTAssertFalse(sample(2, 1))
        XCTAssertFalse(sample(3, 1, generation: 7))
        XCTAssertFalse(sample(4, 1, waiting: true, generation: 7))
        XCTAssertFalse(sample(5, 1, generation: 7))
        XCTAssertTrue(sample(6, 1, generation: 7))
        XCTAssertFalse(sample(7, 1, waiting: true, generation: 8))
        recovery.didComplete(generation: 7)
        XCTAssertFalse(sample(8, 1, generation: 8))
        XCTAssertTrue(sample(9, 1, generation: 8))
    }
}
