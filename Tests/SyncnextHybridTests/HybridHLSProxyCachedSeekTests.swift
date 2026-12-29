import XCTest
@testable import SyncnextHybrid

final class HybridHLSProxyCachedSeekTests: XCTestCase {
    func testAVKitKeepsSelectedWindowUntilPlaybackThenRebasesOnceInEitherDirection() {
        for actual in [34.0, 40.0] {
            var authority = makeAuthority()
            let generation = authority.seek(to: 37, uptime: 1)
            XCTAssertTrue(authority.acknowledgeSeekResponse(
                generation: generation, renderedTime: actual, origin: .avKit, uptime: 2
            ))
            XCTAssertEqual(authority.snapshot(uptime: 3).currentTime, 37)
            XCTAssertFalse(authority.recordResolvedSegment(Int(actual), requestGeneration: generation, uptime: 3))
            XCTAssertFalse(authority.alignAfterResume(
                generation: generation, clocks: .init(client: 37.1, presentation: actual + 0.1), uptime: 4
            ))
            XCTAssertTrue(authority.recordResolvedSegment(37, requestGeneration: generation, uptime: 5))
            XCTAssertFalse(authority.alignAfterResume(
                generation: generation, clocks: .init(client: 37.2, presentation: actual + 0.1), uptime: 5.2
            ))
            XCTAssertTrue(authority.alignAfterResume(
                generation: generation, clocks: .init(client: 37.5, presentation: actual + 0.4), uptime: 5.5
            ))
            XCTAssertFalse(authority.alignAfterResume(
                generation: generation, clocks: .init(client: 39, presentation: actual + 3), uptime: 6
            ))
            let resumed = authority.snapshot(uptime: 6.5)
            XCTAssertEqual(resumed.currentTime, actual + 1.4, accuracy: 0.0001)
            XCTAssertEqual(resumed.resolvedSegmentIndices, [37])
            XCTAssertFalse(resumed.awaitingResumedLanding)
            XCTAssertEqual(resumed.rate, 1)
            XCTAssertEqual(resumed.seekGeneration, generation)
        }
    }

    func testAVKitCachedSeekCannotRebaseWhilePausedHeldOrOnStaleEvidence() {
        var authority = makeAuthority()
        let generation = authority.seek(to: 23, uptime: 1)
        XCTAssertTrue(authority.recordClientSeekLanding(
            generation: generation, position: 23, loadedRanges: [22..<25], uptime: 1
        ))
        XCTAssertTrue(authority.acknowledgeSeekResponse(
            generation: generation, renderedTime: 22, origin: .avKit, uptime: 1
        ))
        XCTAssertEqual(authority.snapshot(uptime: 1).phase, .playing)
        let first = HybridProxyRunningClocks(client: 23.1, presentation: 22.1)
        let next = HybridProxyRunningClocks(client: 23.2, presentation: 22.2)
        XCTAssertFalse(authority.alignAfterResume(generation: generation, clocks: first, uptime: 1.1))
        authority.setRate(0, uptime: 1.1)
        XCTAssertFalse(authority.alignAfterResume(generation: generation, clocks: next, uptime: 2))
        XCTAssertEqual(authority.snapshot(uptime: 3).currentTime, 23.1, accuracy: 0.0001)
        authority.setRate(1, uptime: 3)
        XCTAssertFalse(authority.alignAfterResume(generation: generation, clocks: first, uptime: 3.1))
        XCTAssertFalse(authority.alignAfterResume(generation: generation, clocks: nil, uptime: 3.2))
        XCTAssertFalse(authority.alignAfterResume(generation: generation, clocks: next, uptime: 3.3))
        XCTAssertFalse(authority.alignAfterResume(generation: generation, clocks: next, uptime: 3.4))
        for time in [Double.nan, .infinity, -1, 21.9, 90] {
            XCTAssertFalse(authority.alignAfterResume(
                generation: generation, clocks: .init(client: 23.3, presentation: time), uptime: 3.5
            ))
        }
        let newer = authority.seek(to: 23, uptime: 4)
        XCTAssertTrue(authority.acknowledgeSeekResponse(
            generation: newer, renderedTime: 23, origin: .avKit, uptime: 4
        ))
        XCTAssertTrue(authority.recordResolvedSegment(23, requestGeneration: newer, uptime: 4))
        XCTAssertFalse(authority.alignAfterResume(generation: generation, clocks: next, uptime: 4.2))
        XCTAssertFalse(authority.snapshot(uptime: 4.3).awaitingResumedLanding)
        XCTAssertEqual(authority.snapshot(uptime: 4.3).currentTime, 23.3, accuracy: 0.0001)
    }

    func testTerminalMaterialDiscardsPendingAVKitAlignment() {
        for phase in [HybridHLSProxySupplyPhase.ended, .failed("decode")] {
            var authority = makeAuthority()
            let generation = authority.seek(to: 23, uptime: 1)
            XCTAssertTrue(authority.acknowledgeSeekResponse(
                generation: generation, renderedTime: 22, origin: .avKit, uptime: 1
            ))
            XCTAssertTrue(authority.recordResolvedSegment(23, requestGeneration: generation, uptime: 1))
            XCTAssertTrue(authority.snapshot(uptime: 1).awaitingResumedLanding)
            authority.update(material: .init(phase: phase, bufferedThrough: 23), uptime: 1.1)
            XCTAssertFalse(authority.snapshot(uptime: 2).awaitingResumedLanding)
        }
    }

    func testOnlyTheLandedWindowCanReleaseThisGeneration() {
        var authority = makeAuthority()
        let generation = authority.seek(to: 15, uptime: 1)
        XCTAssertFalse(authority.recordResolvedSegment(15, requestGeneration: generation, uptime: 2))
        XCTAssertTrue(authority.acknowledgeSeekResponse(generation: generation, renderedTime: 12, uptime: 3))
        XCTAssertEqual(authority.snapshot(uptime: 6).currentTime, 12)
        XCTAssertEqual(authority.snapshot(uptime: 6).phase, .waitingToPlay)
        XCTAssertFalse(authority.acknowledgeSeekResponse(generation: generation, renderedTime: 15, uptime: 6))
        XCTAssertFalse(authority.recordResolvedSegment(15, requestGeneration: generation, uptime: 7))
        XCTAssertTrue(authority.recordResolvedSegment(12, requestGeneration: generation, uptime: 8))
        XCTAssertEqual(authority.snapshot(uptime: 9).currentTime, 13)
        XCTAssertEqual(authority.snapshot(uptime: 9).resolvedSegmentIndices, [12])
        XCTAssertFalse(authority.acknowledgeSeekResponse(generation: generation, renderedTime: 12, uptime: 9))
    }

    func testAdjustedSeekRequiresFreshClientEvidenceAndKeepsLatestPause() {
        var authority = makeAuthority()
        let generation = authority.seek(to: 7, uptime: 1)
        XCTAssertTrue(authority.recordClientSeekLanding(
            generation: generation, position: 7, loadedRanges: [6..<10], uptime: 2
        ))
        authority.setRate(0, uptime: 3)
        XCTAssertTrue(authority.acknowledgeSeekResponse(generation: generation, renderedTime: 6, uptime: 4))
        XCTAssertEqual(authority.snapshot(uptime: 5).phase, .paused)
        XCTAssertEqual(authority.snapshot(uptime: 5).currentTime, 6)
        authority.setRate(1.5, uptime: 5)
        XCTAssertEqual(authority.snapshot(uptime: 6).phase, .waitingToPlay)
        XCTAssertTrue(authority.recordClientSeekLanding(
            generation: generation, position: 6, loadedRanges: [6..<10], uptime: 7
        ))
        XCTAssertEqual(authority.snapshot(uptime: 8).currentTime, 7.5)
        XCTAssertEqual(authority.snapshot(uptime: 8).resolvedSegmentIndices, [])
    }

    func testOldOrInvalidRendererResponsesCannotReplaceTheNewPlayhead() {
        var authority = makeAuthority()
        let old = authority.seek(to: 7.4, uptime: 1)
        let current = authority.seek(to: 7.4, uptime: 2)
        XCTAssertFalse(authority.acknowledgeSeekResponse(generation: old, renderedTime: 6, uptime: 3))
        for value: Double in [-1, .nan, .infinity, 90.1] {
            XCTAssertFalse(authority.acknowledgeSeekResponse(generation: current, renderedTime: value, uptime: 3))
            XCTAssertEqual(authority.snapshot(uptime: 3).currentTime, 7.4)
        }
        XCTAssertTrue(authority.acknowledgeSeekResponse(generation: current, renderedTime: 8, uptime: 4))
        XCTAssertTrue(authority.completeSeek(generation: current, uptime: 5))
        XCTAssertFalse(authority.acknowledgeSeekResponse(generation: current, renderedTime: 6, uptime: 6))
        XCTAssertEqual(authority.snapshot(uptime: 6).currentTime, 90)
        XCTAssertEqual(authority.snapshot(uptime: 6).phase, .ended)
    }

    func testFailedSeekDoesNotAdvanceOrTakeLateEvidence() {
        var authority = makeAuthority()
        let generation = authority.seek(to: 7, uptime: 1)
        authority.update(material: .init(phase: .failed("stalled"), bufferedThrough: 0), uptime: 2)
        XCTAssertEqual(authority.snapshot(uptime: 3).phase, .failed("stalled"))
        XCTAssertEqual(authority.snapshot(uptime: 3).rate, 0)
        XCTAssertFalse(authority.acknowledgeSeekResponse(generation: generation, renderedTime: 6, uptime: 4))
        XCTAssertFalse(authority.recordClientSeekLanding(
            generation: generation, position: 7, loadedRanges: [6..<10], uptime: 5
        ))
        let next = authority.seek(to: 7.4, resumeRate: 1, uptime: 6)
        authority.update(material: .init(phase: .flowing, bufferedThrough: 15), uptime: 7)
        XCTAssertTrue(authority.acknowledgeSeekResponse(generation: next, renderedTime: 8, uptime: 8))
        XCTAssertTrue(authority.recordResolvedSegment(8, requestGeneration: next, uptime: 9))
        XCTAssertEqual(authority.snapshot(uptime: 10).currentTime, 9)
    }

    func testCachedRepeatUnblocksClockWithoutInventingAResolvedSegment() {
        var authority = makeAuthority()
        let first = authority.seek(to: 37, uptime: 1)
        XCTAssertTrue(authority.acknowledgeSeekResponse(generation: first, uptime: 1))
        XCTAssertTrue(authority.recordResolvedSegment(37, requestGeneration: first, uptime: 1))

        let repeated = authority.seek(to: 37, uptime: 2)
        XCTAssertTrue(authority.acknowledgeSeekResponse(generation: repeated, uptime: 2))
        XCTAssertFalse(authority.recordResolvedSegment(39, requestGeneration: repeated, uptime: 2))
        XCTAssertFalse(canReleaseNextSegment(authority.snapshot(uptime: 2)))
        XCTAssertEqual(authority.snapshot(uptime: 12).currentTime, 37)

        XCTAssertTrue(authority.recordClientSeekLanding(
            generation: repeated, position: 37.125,
            loadedRanges: [37..<39.933], uptime: 12
        ))
        let landed = authority.snapshot(uptime: 12)
        XCTAssertEqual(landed.phase, .playing)
        XCTAssertEqual(landed.currentTime, 37) // Server clock, not client position.
        XCTAssertEqual(landed.resolvedSegmentIndices, []) // Cache caused no GET.
        let advanced = authority.snapshot(uptime: 22)
        XCTAssertEqual(advanced.currentTime, 47)
        XCTAssertTrue(canReleaseNextSegment(advanced))
    }

    func testCachedLandingAndEngineResponseAreBothRequiredInEitherOrder() {
        for clientFirst in [false, true] {
            var authority = makeAuthority()
            let generation = authority.seek(to: 23, uptime: 1)
            if clientFirst {
                XCTAssertTrue(authority.recordClientSeekLanding(
                    generation: generation, position: 23,
                    loadedRanges: [23..<25.933], uptime: 2
                ))
            } else {
                XCTAssertTrue(authority.acknowledgeSeekResponse(generation: generation, uptime: 2))
            }
            XCTAssertEqual(authority.snapshot(uptime: 5).phase, .waitingToPlay)
            XCTAssertEqual(authority.snapshot(uptime: 5).currentTime, 23)
            if clientFirst {
                XCTAssertTrue(authority.acknowledgeSeekResponse(generation: generation, uptime: 5))
            } else {
                XCTAssertTrue(authority.recordClientSeekLanding(
                    generation: generation, position: 23,
                    loadedRanges: [23..<25.933], uptime: 5
                ))
            }
            XCTAssertEqual(authority.snapshot(uptime: 15).currentTime, 33)
        }
    }

    func testStaleResponsesAndLandingsCannotCompleteSameTargetNewGeneration() {
        var authority = makeAuthority()
        let old = authority.seek(to: 23, uptime: 1)
        let current = authority.seek(to: 23, uptime: 2)
        XCTAssertFalse(authority.acknowledgeSeekResponse(generation: old, uptime: 3))
        XCTAssertFalse(authority.recordClientSeekLanding(
            generation: old, position: 23, loadedRanges: [23..<26], uptime: 3
        ))
        XCTAssertTrue(authority.acknowledgeSeekResponse(generation: current, uptime: 4))
        XCTAssertEqual(authority.snapshot(uptime: 5).phase, .waitingToPlay)
        XCTAssertTrue(authority.recordClientSeekLanding(
            generation: current, position: 23, loadedRanges: [23..<26], uptime: 5
        ))
        XCTAssertEqual(authority.snapshot(uptime: 6).currentTime, 24)
    }

    func testUnbufferedOrOffTargetClientPositionCannotConfirmLanding() {
        var authority = makeAuthority()
        let generation = authority.seek(to: 23, uptime: 1)
        XCTAssertTrue(authority.acknowledgeSeekResponse(generation: generation, uptime: 1))
        let invalid: [(Double, [Range<Double>])] = [
            (23, []), (23, [0..<3]), (20, [20..<26]), (.nan, [23..<26]),
        ]
        for (index, landing) in invalid.enumerated() {
            let (position, ranges) = landing
            let uptime = Double(2 + index * 2)
            XCTAssertFalse(authority.recordClientSeekLanding(
                generation: generation, position: position, loadedRanges: ranges, uptime: uptime
            ))
            XCTAssertEqual(authority.snapshot(uptime: uptime + 1).phase, .waitingToPlay)
            XCTAssertEqual(authority.snapshot(uptime: uptime + 1).currentTime, 23)
        }
    }

    func testCachedLandingPreservesPauseAndMaterialWaiting() {
        var authority = makeAuthority()
        authority.setRate(0, uptime: 1)
        let generation = authority.seek(to: 23, uptime: 1)
        authority.update(material: .init(phase: .waiting, bufferedThrough: 23), uptime: 1)
        XCTAssertTrue(authority.recordClientSeekLanding(
            generation: generation, position: 23, loadedRanges: [23..<26], uptime: 2
        ))
        XCTAssertTrue(authority.acknowledgeSeekResponse(generation: generation, uptime: 2))
        XCTAssertEqual(authority.snapshot(uptime: 5).phase, .paused)
        XCTAssertEqual(authority.snapshot(uptime: 5).rate, 0)
        authority.setRate(1, uptime: 5)
        XCTAssertEqual(authority.snapshot(uptime: 6).phase, .waitingToPlay)
        XCTAssertEqual(authority.snapshot(uptime: 6).currentTime, 23)
        authority.update(material: .init(phase: .flowing, bufferedThrough: 40), uptime: 6)
        XCTAssertEqual(authority.snapshot(uptime: 7).currentTime, 24)
    }

    func testLateClientLandingDoesNotReviveCompletedTail() {
        var authority = makeAuthority()
        let generation = authority.seek(to: 90, uptime: 1)
        XCTAssertTrue(authority.acknowledgeSeekResponse(generation: generation, uptime: 2))
        XCTAssertTrue(authority.completeSeek(generation: generation, uptime: 2))
        XCTAssertFalse(authority.recordClientSeekLanding(
            generation: generation, position: 89.5, loadedRanges: [89..<90], uptime: 3
        ))
        let ended = authority.snapshot(uptime: 10)
        XCTAssertEqual(ended.phase, .ended)
        XCTAssertEqual(ended.currentTime, 90)
        XCTAssertEqual(ended.rate, 0)
    }

    private func makeAuthority() -> HybridHLSTimelineAuthority {
        var authority = HybridHLSTimelineAuthority(duration: 90, initialPosition: 0, uptime: 0)
        authority.markReady(uptime: 0)
        authority.setRate(1, uptime: 0)
        return authority
    }

    private func canReleaseNextSegment(_ state: HybridHLSTimelineState) -> Bool {
        HybridHLSProxyReleasePolicy.canRelease(
            segmentStart: 40, authoritativePlayhead: state.currentTime,
            bufferedThrough: 49, duration: 90, lead: 3
        )
    }
}
