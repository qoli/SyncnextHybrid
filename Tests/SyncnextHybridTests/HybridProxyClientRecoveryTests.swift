import CoreMedia
import XCTest
@testable import SyncnextHybrid

final class HybridProxyClientRecoveryTests: XCTestCase {
    func testDirectPlayCanOnlyResumeTheConfirmedPausedGeneration() {
        let position = CMTime(value: 7_401_869, timescale: 1_000_000)
        let reported = CMTime(value: 7_401, timescale: 1_000)
        var selection = HybridProxyPausedSelection(generation: 5, landing: position)
        XCTAssertFalse(selection.shouldResume(generation: 5, from: reported))
        selection.observe(isPlay: true)
        XCTAssertTrue(selection.shouldResume(generation: 5, from: reported))
        XCTAssertFalse(selection.shouldResume(generation: 6, from: reported))
        XCTAssertFalse(selection.shouldResume(generation: 5, from: CMTime(value: 7_402, timescale: 1_000)))
        XCTAssertFalse(selection.shouldResume(generation: 5, from: .invalid))
        selection.observe(isPlay: false)
        XCTAssertFalse(selection.shouldResume(generation: 5, from: reported))
    }

    func testScrubbingBeforePlayPreservesAVKitNavigationEvenAtTheOldPosition() {
        let position = CMTime(value: 36_000, timescale: 1_000)
        var selection = HybridProxyPausedSelection(generation: 2, landing: position)
        selection.observe(isPlay: false)
        selection.observe(isPlay: true)
        XCTAssertFalse(selection.shouldResume(generation: 2, from: position))
    }

    private var recovery = HybridProxyClientRecovery.idle

    private func sample(
        _ uptime: Double, _ lag: Double, waiting: Bool = false, generation: UInt64 = 6,
        rendererReady: Bool = true
    ) -> Bool {
        recovery.shouldCorrect(
            generation: generation, waiting: waiting, rendererReady: rendererReady,
            lag: lag, uptime: uptime
        )
    }

    func testLandingRequiresProgressBackToTargetAfterScheduledStart() {
        var gate = HybridProxySeekStability(generation: 33, target: 85.44)
        // Aether reported 85.44 while the timebase still read 75.44.
        XCTAssertFalse(gate.observe(generation: 33, serverTime: 85.44, runningTime: 75.44))
        XCTAssertFalse(gate.observe(generation: 33, serverTime: 85.44, runningTime: nil))
        XCTAssertFalse(gate.observe(generation: 33, serverTime: 85.44, runningTime: 85.193))
        XCTAssertFalse(gate.observe(generation: 33, serverTime: 85.6, runningTime: 85.35))
        XCTAssertTrue(gate.observe(generation: 33, serverTime: 85.69, runningTime: 85.44))
        XCTAssertFalse(gate.observe(generation: 33, serverTime: 85.7, runningTime: 85.44))
        XCTAssertFalse(gate.observe(generation: 33, serverTime: 85.7, runningTime: 85.43))
    }

    func testRewindRejectsOldClockAndSupersededGeneration() {
        var gate = HybridProxySeekStability(generation: 6, target: 125.44)
        XCTAssertFalse(gate.observe(generation: 6, serverTime: 125.44, runningTime: 135.44))
        XCTAssertFalse(gate.observe(generation: 6, serverTime: 125.45, runningTime: 135.45))
        XCTAssertFalse(gate.observe(generation: 5, serverTime: 125.46, runningTime: 125.45))
        // Both ticks may arrive after the renderer crossed the target.
        XCTAssertFalse(gate.observe(generation: 6, serverTime: 125.75, runningTime: 125.5))
        XCTAssertTrue(gate.observe(generation: 6, serverTime: 126, runningTime: 125.75))
        XCTAssertFalse(gate.observe(generation: 7, serverTime: 126.25, runningTime: 126))
        gate.interrupt()
        XCTAssertFalse(gate.observe(generation: 6, serverTime: 126.5, runningTime: 126.25))
    }

    func testInvalidOrHeldClockCannotBridgeObservations() {
        var gate = HybridProxySeekStability(generation: 1, target: 0)
        for time: Double? in [nil, .nan, .infinity, -.infinity] {
            XCTAssertFalse(gate.observe(generation: 1, serverTime: 1, runningTime: 0.75))
            XCTAssertFalse(gate.observe(generation: 1, serverTime: 1, runningTime: time))
            XCTAssertFalse(gate.observe(generation: 1, serverTime: 1.25, runningTime: 1))
        }
        XCTAssertFalse(gate.observe(generation: 1, serverTime: .nan, runningTime: 1.25))
    }

    func testEarlyAudioRestartCannotAuthorizeCorrectionToDistantServer() {
        var gate = HybridProxySeekStability(generation: 6, target: 75.44)
        XCTAssertFalse(sample(0, 1, waiting: true, rendererReady: false))
        for t in [0.0, 0.5, 2, 3, 4] {
            let ready = gate.observe(generation: 6, serverTime: 75.969 + t, runningTime: 73.724 + t)
            XCTAssertFalse(ready)
            XCTAssertFalse(sample(t, 1, rendererReady: ready))
        }
        // Preserve the client wait and require a fresh confirmation interval.
        XCTAssertFalse(sample(5, 1, rendererReady: true))
        XCTAssertFalse(sample(5.25, 1, rendererReady: false))
        XCTAssertFalse(sample(6, 1, rendererReady: true))
        XCTAssertTrue(sample(6.25, 1, rendererReady: true))
    }

    func testOnlyStablePostTargetSamplesCountTowardLagConfirmation() {
        var gate = HybridProxySeekStability(generation: 6, target: 75.44)
        func tick(_ t: Double, _ clock: Double?, waiting: Bool = false) -> Bool {
            let ready = gate.observe(generation: 6, serverTime: 75.44 + t, runningTime: clock)
            return sample(t, 0.8, waiting: waiting, rendererReady: ready)
        }
        XCTAssertFalse(tick(0, nil, waiting: true))
        XCTAssertFalse(tick(0.1, 75.29))
        XCTAssertFalse(tick(0.2, 75.39))
        XCTAssertFalse(tick(0.5, 75.69))
        XCTAssertFalse(tick(0.75, 75.69)) // The clock stopped advancing.
        XCTAssertFalse(tick(1, 76.19))
        XCTAssertTrue(tick(1.25, 76.44))
        XCTAssertFalse(tick(1.5, 76.69, waiting: true))
        recovery.didComplete(generation: 6)
        XCTAssertFalse(tick(2, 77.19))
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
