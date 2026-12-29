import Combine
import XCTest
@testable import AetherEngine
@testable import SyncnextHybrid

final class HybridSeekEndPolicyTests: XCTestCase {
    func testEndBoundaryMatchesPinnedAetherContract() {
        for time in [0, 1_342.93, 1_342.94, 1_343.34, 1_343.44, 1_500] {
            XCTAssertEqual(
                HybridSeekEndPolicy.isAtEnd(
                    time: time, duration: 1_343.44, isLive: false
                ),
                AetherEngine.isAtEndOfMedia(
                    currentTime: time, duration: 1_343.44, isLive: false
                ),
                "time=\(time)"
            )
        }
    }

    func testOnlyAutomaticTailSkipNormalizesToExactEnd() throws {
        XCTAssertEqual(
            try HybridSeekEndPolicy.target(
                requested: 1_343.34, duration: 1_343.44,
                isLive: false, intent: .automaticSkip
            ),
            1_343.44
        )
        XCTAssertEqual(
            try HybridSeekEndPolicy.target(
                requested: 1_343.34, duration: 1_343.44,
                isLive: false, intent: .position
            ),
            1_343.34
        )
        XCTAssertEqual(
            try HybridSeekEndPolicy.target(
                requested: 59.7, duration: 1_343.44,
                isLive: false, intent: .automaticSkip
            ),
            59.7
        )
    }

    func testLiveAndUnknownDurationNeverBecomeTailCompletion() {
        for (duration, isLive) in [(0.0, false), (100.0, true), (.infinity, false)] {
            XCTAssertEqual(
                HybridSeekEndPolicy.disposition(
                    target: 100, duration: duration,
                    isLive: isLive, intent: .automaticSkip
                ),
                .none
            )
        }
    }
}

@MainActor
final class HybridSeekTransportTests: XCTestCase {
    func testProgrammaticProxyAdoptsTheTicketOnceBeforeRestoringRate() async throws {
        for (requested, landed, rate) in [(7.0, 6.0, Float(0)), (7.4, 8.0, Float(1.5))] {
            let engine = RecordingSeekEngine()
            engine.landingOffset = landed - requested
            engine.clockAfterLanding = 2.25
            let timeline = SeekTimeline(rate: rate)
            let generation = timeline.begin(to: requested)
            var accepted: [Double] = []
            try await HybridSeekTransport.perform(
                engine: engine, target: requested, intent: .position, proxyOrigin: .programmatic,
                isCurrent: { timeline.isCurrent(generation) },
                acceptLanding: { landing in
                    XCTAssertEqual(engine.commands, [.seek(requested)])
                    XCTAssertEqual(landing.renderer?.eventID, 1)
                    accepted.append(try XCTUnwrap(landing.renderer?.time))
                    return timeline.accept(landing, generation: generation)
                }
            )
            XCTAssertEqual(accepted, [landed])
            XCTAssertEqual(timeline.state.seekGeneration, generation)
            XCTAssertEqual(timeline.state.currentTime, landed)
            XCTAssertEqual(timeline.state.rate, rate)
            XCTAssertEqual(engine.commands, rate == 0
                ? [.seek(requested), .pause] : [.seek(requested), .rate(rate), .play])
        }
    }

    func testExactAndNativePathsDoNotAdoptAProxyLanding() async throws {
        let paths: [(HybridProxyNavigation.Origin?, HybridPlaybackSeekIntent)] = [
            (.programmatic, .automaticSkip), (nil, .position), (nil, .automaticSkip),
        ]
        for (origin, intent) in paths {
            let engine = RecordingSeekEngine()
            try await HybridSeekTransport.perform(
                engine: engine, target: 7.4, intent: intent, proxyOrigin: origin,
                isCurrent: { true }, acceptLanding: { landing in
                    XCTAssertNil(landing.renderer)
                    return .preserveTransport
                }
            )
            XCTAssertEqual(engine.exactSeeks, [intent == .automaticSkip])
        }
    }

    func testOnlyMatchingProgrammaticTicketMayLandEvenAtSameTarget() throws {
        var events = HybridProxySeekEvents(target: 7)
        events.record(.init(id: 1, origin: .programmatic, outcome: .superseded, target: 7))
        events.record(.init(id: 2, origin: .pictureInPicture, outcome: .began, target: 7))
        events.record(.init(id: 3, origin: .programmatic, outcome: .began, target: 9))
        events.record(.init(id: 4, origin: .programmatic, outcome: .began, target: 7))
        events.record(.init(id: 1, origin: .programmatic, outcome: .landed(renderedTime: 8), target: 7))
        events.record(.init(id: 4, origin: .programmatic, outcome: .landed(renderedTime: 8), target: 9))
        XCTAssertThrowsError(try events.landing())
        events.record(.init(id: 4, origin: .programmatic, outcome: .landed(renderedTime: 6), target: 7))
        events.record(.init(id: 4, origin: .programmatic, outcome: .landed(renderedTime: 8), target: 7))
        XCTAssertEqual(try events.landing(), .init(eventID: 4, time: 6))
    }

    func testMissingFailedAndInvalidLandingsCannotUseClockOrTarget() async throws {
        for outcome: SeekEvent.Outcome? in [
            nil, .rejected(.sourceNotSeekable), .stalled, .superseded,
            .landed(renderedTime: .nan), .landed(renderedTime: -1), .landed(renderedTime: .infinity),
        ] {
            let engine = RecordingSeekEngine()
            engine.emitActualLanding = false
            engine.otherOutcome = outcome
            do {
                try await HybridSeekTransport.perform(
                    engine: engine, target: 7, intent: .position, proxyOrigin: .programmatic,
                    isCurrent: { true }, acceptLanding: { _ in
                        XCTFail("Unconfirmed position")
                        return .restoreRate(1)
                    }
                )
                XCTFail("Expected a seek failure")
            } catch is HybridProxySeekEvents.Failure {
                XCTAssertEqual(engine.commands, [.seek(7)])
            }
        }
    }

    func testAVKitNavigationResumesPausedTimelineAfterLanding() async throws {
        let engine = RecordingSeekEngine()
        let timeline = SeekTimeline(rate: 0)
        let target = 39.765
        engine.landingOffset = 40 - target
        let generation = timeline.begin(to: target, resumeRate: 1.5)

        XCTAssertEqual(timeline.state.rate, 1.5)
        XCTAssertEqual(timeline.state.phase, .waitingToPlay)

        try await HybridSeekTransport.perform(
            engine: engine, target: target, intent: .position,
            proxyOrigin: .avKit,
            isCurrent: { timeline.isCurrent(generation) },
            acceptLanding: {
                XCTAssertEqual(engine.commands, [.seek(target)])
                XCTAssertEqual($0.renderer?.time, 40)
                return timeline.accept($0, generation: generation, origin: .avKit)
            }
        )

        XCTAssertEqual(engine.commands, [.seek(target), .rate(1.5), .play])
        XCTAssertEqual(engine.exactSeeks, [false])
        XCTAssertEqual(timeline.state.phase, .playing)
        XCTAssertEqual(timeline.state.currentTime, target)
        XCTAssertTrue(timeline.state.awaitingResumedLanding)
        XCTAssertFalse(timeline.authority.alignAfterResume(
            generation: generation, clocks: .init(client: target + 0.1, presentation: 40.1), uptime: 0.1
        ))
        XCTAssertTrue(timeline.authority.alignAfterResume(
            generation: generation, clocks: .init(client: target + 0.4, presentation: 40.4), uptime: 0.3
        ))
        let aligned = timeline.authority.snapshot(uptime: 0.3)
        XCTAssertEqual(aligned.currentTime, 40.4)
        XCTAssertEqual(aligned.rate, 1.5)
        XCTAssertEqual(aligned.seekGeneration, generation)
        XCTAssertEqual(engine.commands, [.seek(target), .rate(1.5), .play])
    }

    func testAVKitRewindAndForwardAllowKeyframesWithoutChangingTailIntent() async throws {
        let engine = RecordingSeekEngine()
        for target in [63.912, 53.911, 44.111, 34.111, 47.708, engine.duration] {
            let result = try await HybridSeekTransport.perform(
                engine: engine, target: target, intent: .position, proxyOrigin: .avKit,
                isCurrent: { true }, acceptLanding: { _ in .preserveTransport }
            )
            XCTAssertEqual(engine.exactSeeks.last, false)
            XCTAssertEqual(result, target == engine.duration ? .parked : HybridSeekEndDisposition.none)
        }
    }

    func testProgrammaticAndNativePositionKeepOrdinarySeek() async throws {
        for origin in [nil, HybridProxyNavigation.Origin.programmatic] {
            let engine = RecordingSeekEngine()
            for intent in [HybridPlaybackSeekIntent.position, .automaticSkip] {
                try await HybridSeekTransport.perform(
                    engine: engine, target: 23, intent: intent, proxyOrigin: origin,
                    isCurrent: { true }, acceptLanding: { _ in .preserveTransport }
                )
            }
            XCTAssertEqual(engine.exactSeeks, [false, true])
        }
    }

    func testLogReproductionParksBothClocksWithoutEngineReplay() async throws {
        let engine = RecordingSeekEngine()
        let timeline = SeekTimeline()
        let generation = timeline.begin(to: 1_343.34)

        try await HybridSeekTransport.perform(
            engine: engine, target: 1_343.34, intent: .position,
            isCurrent: { timeline.isCurrent(generation) },
            acceptLanding: { timeline.accept($0, generation: generation) }
        )

        XCTAssertEqual(engine.currentTime, 1_343.34)
        XCTAssertEqual(engine.playCount, 0)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertEqual(timeline.state.currentTime, 1_343.34)
        XCTAssertEqual(timeline.state.phase, .paused)
        XCTAssertEqual(timeline.state.rate, 0)
    }

    func testExactAndOutOfRangeEndSeeksNeverReplay() async throws {
        for requested in [1_343.44, 1_500.0] {
            let engine = RecordingSeekEngine()
            let timeline = SeekTimeline()
            let target = try HybridSeekEndPolicy.target(
                requested: requested, duration: engine.duration,
                isLive: false, intent: .position
            )
            let generation = timeline.begin(to: target)
            try await HybridSeekTransport.perform(
                engine: engine, target: target, intent: .position,
                isCurrent: { timeline.isCurrent(generation) },
                acceptLanding: { timeline.accept($0, generation: generation) }
            )

            XCTAssertEqual(engine.currentTime, engine.duration)
            XCTAssertEqual(engine.playCount, 0)
            XCTAssertEqual(timeline.state.phase, .paused)
        }
    }

    func testMeasuredTailLandingDoesNotTurnMidstreamResumeIntoReplay() async throws {
        let engine = RecordingSeekEngine()
        engine.landingOffset = 0.2
        let timeline = SeekTimeline()
        let generation = timeline.begin(to: 1_342.84)
        let result = try await HybridSeekTransport.perform(
            engine: engine, target: 1_342.84, intent: .automaticSkip,
            isCurrent: { timeline.isCurrent(generation) },
            acceptLanding: { timeline.accept($0, generation: generation) }
        )

        XCTAssertEqual(result, .parked)
        XCTAssertEqual(engine.currentTime, 1_343.04, accuracy: 0.001)
        XCTAssertEqual(engine.playCount, 0)
        XCTAssertEqual(timeline.state.phase, .paused)
    }

    func testAutomaticTailSkipCompletesAuthorityInsteadOfReplaying() async throws {
        let engine = RecordingSeekEngine()
        let timeline = SeekTimeline()
        let target = try HybridSeekEndPolicy.target(
            requested: 1_343.34, duration: engine.duration,
            isLive: false, intent: .automaticSkip
        )
        let generation = timeline.begin(to: target)
        try await HybridSeekTransport.perform(
            engine: engine, target: target, intent: .automaticSkip,
            isCurrent: { timeline.isCurrent(generation) },
            acceptLanding: { timeline.accept($0, generation: generation) }
        )

        XCTAssertEqual(engine.currentTime, engine.duration)
        XCTAssertEqual(engine.playCount, 0)
        XCTAssertEqual(timeline.state.phase, .ended)
        XCTAssertEqual(timeline.state.currentTime, engine.duration)
        XCTAssertEqual(timeline.state.rate, 0)
    }

    func testMidstreamSkipRestoresPlaybackAndSelectedSpeed() async throws {
        let engine = RecordingSeekEngine()
        let timeline = SeekTimeline(rate: 1.5)
        let generation = timeline.begin(to: 59.7)
        try await HybridSeekTransport.perform(
            engine: engine, target: 59.7, intent: .automaticSkip,
            isCurrent: { timeline.isCurrent(generation) },
            acceptLanding: { timeline.accept($0, generation: generation) }
        )

        XCTAssertEqual(engine.commands, [.seek(59.7), .rate(1.5), .play])
        XCTAssertEqual(engine.currentTime, 59.7)
        XCTAssertTrue(engine.isPlaying)
        XCTAssertEqual(timeline.state.phase, .playing)
    }

    func testPausedEndRemainsSeekableBackwards() async throws {
        let engine = RecordingSeekEngine()
        let timeline = SeekTimeline(rate: 0)
        for target in [1_343.34, 20.0] {
            let generation = timeline.begin(to: target)
            try await HybridSeekTransport.perform(
                engine: engine, target: target, intent: .position,
                isCurrent: { timeline.isCurrent(generation) },
                acceptLanding: { timeline.accept($0, generation: generation) }
            )
        }

        XCTAssertEqual(engine.currentTime, 20)
        XCTAssertEqual(engine.playCount, 0)
        XCTAssertEqual(timeline.state.currentTime, 20)
        XCTAssertEqual(timeline.state.phase, .paused)
    }

    func testReplaySeeksBothClocksToZeroBeforePlay() async throws {
        let engine = RecordingSeekEngine()
        let timeline = SeekTimeline()
        let tail = timeline.begin(to: engine.duration)
        try await HybridSeekTransport.perform(
            engine: engine, target: engine.duration, intent: .automaticSkip,
            isCurrent: { timeline.isCurrent(tail) },
            acceptLanding: { timeline.accept($0, generation: tail) }
        )
        let replay = timeline.begin(to: 0)
        timeline.setRate(1.5)
        engine.commands.removeAll()
        try await HybridSeekTransport.perform(
            engine: engine, target: 0, intent: .position,
            isCurrent: { timeline.isCurrent(replay) },
            acceptLanding: { timeline.accept($0, generation: replay) }
        )

        XCTAssertEqual(engine.commands, [.seek(0), .rate(1.5), .play])
        XCTAssertEqual(engine.currentTime, 0)
        XCTAssertEqual(timeline.state.currentTime, 0)
        XCTAssertEqual(timeline.state.phase, .playing)
        XCTAssertEqual(timeline.state.seekGeneration, tail + 1)
    }

    func testPauseDuringReplayWinsOverOriginalPlayIntent() async throws {
        let engine = RecordingSeekEngine()
        engine.suspendSeeks = true
        let timeline = SeekTimeline()
        let generation = timeline.begin(to: 0)
        var starts = engine.seekStarts.makeAsyncIterator()
        let operation = Task {
            try await HybridSeekTransport.perform(
                engine: engine, target: 0, intent: .position,
                isCurrent: { timeline.isCurrent(generation) },
                acceptLanding: { timeline.accept($0, generation: generation) }
            )
        }
        _ = await starts.next()
        timeline.setRate(0)
        engine.finishSeek(to: 0)
        _ = try await operation.value

        XCTAssertEqual(engine.playCount, 0)
        XCTAssertEqual(timeline.state.phase, .paused)
    }

    func testOlderTailResponseCannotFinishNewerMidstreamSeek() async throws {
        let engine = RecordingSeekEngine()
        engine.suspendSeeks = true
        let timeline = SeekTimeline()
        var starts = engine.seekStarts.makeAsyncIterator()
        let firstGeneration = timeline.begin(to: engine.duration)
        let first = Task {
            try await HybridSeekTransport.perform(
                engine: engine, target: engine.duration, intent: .automaticSkip,
                isCurrent: { timeline.isCurrent(firstGeneration) },
                acceptLanding: { timeline.accept($0, generation: firstGeneration) }
            )
        }
        _ = await starts.next()
        let secondGeneration = timeline.begin(to: 20)
        let second = Task {
            try await HybridSeekTransport.perform(
                engine: engine, target: 20, intent: .position,
                isCurrent: { timeline.isCurrent(secondGeneration) },
                acceptLanding: { timeline.accept($0, generation: secondGeneration) }
            )
        }
        _ = await starts.next()
        engine.finishSeek(to: 20)
        _ = try await second.value
        engine.finishSeek(to: engine.duration)
        let stale = try await first.value

        XCTAssertNil(stale)
        XCTAssertEqual(engine.currentTime, 20)
        XCTAssertEqual(engine.playCount, 1)
        XCTAssertEqual(timeline.state.phase, .playing)
        XCTAssertEqual(timeline.state.currentTime, 20)
        XCTAssertFalse(timeline.authority.completeSeek(generation: firstGeneration, uptime: 0))
    }

    func testSupersededProxyPositionCannotPublishOrRestoreRateAfterNewerLanding() async throws {
        let engine = RecordingSeekEngine()
        engine.suspendSeeks = true
        let timeline = SeekTimeline()
        var starts = engine.seekStarts.makeAsyncIterator()
        let firstGeneration = timeline.begin(to: 7)
        let first = Task {
            try await HybridSeekTransport.perform(
                engine: engine, target: 7, intent: .position, proxyOrigin: .programmatic,
                isCurrent: { timeline.isCurrent(firstGeneration) },
                acceptLanding: { _ in
                    XCTFail("Stale renderer landing")
                    return .superseded
                }
            )
        }
        _ = await starts.next()
        let secondGeneration = timeline.begin(to: 7.4)
        engine.suspendSeeks = false
        engine.landingOffset = 0.6
        try await HybridSeekTransport.perform(
            engine: engine, target: 7.4, intent: .position, proxyOrigin: .programmatic,
            isCurrent: { timeline.isCurrent(secondGeneration) },
            acceptLanding: { timeline.accept($0, generation: secondGeneration) }
        )
        engine.finishSeek(to: 7)
        let stale = try await first.value
        XCTAssertNil(stale)
        XCTAssertEqual(timeline.state.currentTime, 8)
        XCTAssertEqual(engine.commands, [.seek(7), .seek(7.4), .rate(1), .play])
    }

    func testTerminalRendererIsReopenedBeforeExplicitReplay() async throws {
        let engine = RecordingSeekEngine()
        engine.hybridHasEnded = true
        try await HybridSeekTransport.perform(
            engine: engine, target: 0, intent: .position,
            isCurrent: { true }, acceptLanding: { _ in .restoreRate(1) }
        )

        XCTAssertEqual(engine.commands, [.reload, .seek(0), .rate(1), .play])
    }

    func testReplayReloadFailureIsReportedWithoutSeekOrPlay() async {
        let engine = RecordingSeekEngine()
        engine.hybridHasEnded = true
        engine.reloadFails = true
        do {
            try await HybridSeekTransport.perform(
                engine: engine, target: 0, intent: .position,
                isCurrent: { true }, acceptLanding: { _ in .restoreRate(1) }
            )
            XCTFail("Expected the explicit replay reload to fail")
        } catch {
            XCTAssertEqual(error as? RecordingSeekEngine.Failure, .reload)
        }
        XCTAssertEqual(engine.commands, [.reload])
    }

    func testPinnedAetherTailSeekDoesNotTakeItsImplicitReplayPath() async throws {
        let engine = try AetherEngine()
        engine.duration = 1_343.44
        engine.state = .playing
        let result = try await HybridSeekTransport.perform(
            engine: engine, target: 1_343.34, intent: .position,
            isCurrent: { true }, acceptLanding: { _ in .restoreRate(1) }
        )
        await Task.yield()

        XCTAssertEqual(result, .parked)
        XCTAssertEqual(engine.currentTime, 1_343.34, accuracy: 0.000_001)
        XCTAssertEqual(engine.state, .paused)
    }

    func testPinnedAetherPublishesPositionOnProxyTicketBeforeReturn() async throws {
        let engine = try AetherEngine()
        engine.duration = 90
        engine.state = .playing
        var tickets = [UInt64]()
        for target in [7.4, 7.4, 89.9, 0] {
            try await HybridSeekTransport.perform(
                engine: engine, target: target, intent: .position, proxyOrigin: .programmatic,
                isCurrent: { true },
                acceptLanding: { landing in
                    let renderer = try XCTUnwrap(landing.renderer)
                    XCTAssertEqual(renderer.time, target, accuracy: 0.000_001)
                    tickets.append(renderer.eventID)
                    return .restoreRate(0)
                }
            )
        }
        XCTAssertEqual(Set(tickets).count, 4)
    }
}

@MainActor
private final class SeekTimeline {
    var authority = HybridHLSTimelineAuthority(
        duration: 1_343.44, initialPosition: 1_314, uptime: 0
    )

    init(rate: Float = 1) {
        authority.markReady(uptime: 0)
        authority.setRate(rate, uptime: 0)
    }

    var state: HybridHLSTimelineState { authority.snapshot(uptime: 0) }

    func begin(to target: Double, resumeRate: Float? = nil) -> UInt64 {
        authority.seek(to: target, resumeRate: resumeRate, uptime: 0)
    }

    func setRate(_ rate: Float) { authority.setRate(rate, uptime: 0) }

    func isCurrent(_ generation: UInt64) -> Bool {
        state.seekGeneration == generation
    }

    func accept(
        _ landing: HybridSeekTransport.Landing,
        generation: UInt64,
        origin: HybridProxyNavigation.Origin = .programmatic
    ) -> HybridSeekTransport.Completion {
        guard authority.acknowledgeSeekResponse(
            generation: generation, renderedTime: landing.renderer?.time, origin: origin, uptime: 0
        ) else { return .superseded }
        let disposition = landing.disposition
        switch disposition {
        case .completed:
            _ = authority.completeSeek(generation: generation, uptime: 0)
        case .none, .parked:
            if disposition == .parked { setRate(0) }
            _ = authority.recordResolvedSegment(
                Int(state.currentTime), requestGeneration: generation, uptime: 0
            )
        }
        return .restoreRate(state.rate)
    }
}

@MainActor
private final class RecordingSeekEngine: HybridSeekEngine {
    enum Command: Equatable {
        case reload, seek(Double), pause, rate(Float), play
    }
    enum Failure: Error { case reload }

    let duration = 1_343.44
    let isLive = false
    var hybridHasEnded = false
    var currentTime = 1_314.0
    var isPlaying = true
    var commands: [Command] = []
    var playCount = 0
    var reloadFails = false
    var suspendSeeks = false
    var landingOffset = 0.0
    var clockAfterLanding: Double?
    var emitActualLanding = true
    var otherOutcome: SeekEvent.Outcome?
    var exactSeeks: [Bool] = []
    private let events = PassthroughSubject<SeekEvent, Never>()
    var seekEvents: AnyPublisher<SeekEvent, Never> { events.eraseToAnyPublisher() }
    let seekStarts: AsyncStream<Double>
    private let starts: AsyncStream<Double>.Continuation
    private var seeks: [Double: CheckedContinuation<Void, Never>] = [:]
    private var generation = 0

    init() {
        (seekStarts, starts) = AsyncStream<Double>.makeStream()
    }

    func seek(to seconds: Double, exact: Bool) async {
        commands.append(.seek(seconds))
        exactSeeks.append(exact)
        generation += 1
        let operation = generation
        events.send(.init(id: UInt64(operation), origin: .programmatic, outcome: .began, target: seconds))
        if suspendSeeks {
            await withCheckedContinuation { continuation in
                seeks[seconds] = continuation
                starts.yield(seconds)
            }
        }
        guard operation == generation else {
            events.send(.init(id: UInt64(operation), origin: .programmatic, outcome: .superseded, target: seconds))
            return
        }
        currentTime = seconds + landingOffset
        if let outcome = emitActualLanding ? .landed(renderedTime: currentTime) : otherOutcome {
            events.send(.init(id: UInt64(operation), origin: .programmatic, outcome: outcome, target: seconds))
        }
        if let clockAfterLanding { currentTime = clockAfterLanding }
        if HybridSeekEndPolicy.isAtEnd(time: currentTime, duration: duration, isLive: false) {
            isPlaying = false
        }
    }

    func finishSeek(to target: Double) {
        seeks.removeValue(forKey: target)?.resume()
    }

    func reloadAtCurrentPosition() async throws {
        commands.append(.reload)
        if reloadFails { throw Failure.reload }
        hybridHasEnded = false
    }

    func pause() { commands.append(.pause); isPlaying = false }
    func setRate(_ rate: Float) { commands.append(.rate(rate)) }

    func play() {
        commands.append(.play)
        playCount += 1
        if HybridSeekEndPolicy.isAtEnd(time: currentTime, duration: duration, isLive: false) {
            currentTime = 0
        }
        isPlaying = true
    }
}
