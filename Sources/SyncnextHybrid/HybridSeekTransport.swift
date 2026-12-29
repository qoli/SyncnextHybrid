import AetherEngine
import Combine
import Foundation

public enum HybridPlaybackSeekIntent: Sendable, Equatable {
    /// Position the playhead; reaching the end parks playback without finishing it.
    case position
    /// Skip a detected segment; a segment reaching the media end finishes playback.
    case automaticSkip
}

enum HybridSeekEndDisposition: Equatable {
    case none
    case parked
    case completed
}

enum HybridSeekEndPolicy {
    // Compatibility with the pinned AetherEngine #164 park/replay contract.
    // This is its existing end tolerance, not an offset applied to seek targets.
    static let tolerance: Double = 0.5

    static func target(
        requested: Double,
        duration: Double,
        isLive: Bool,
        intent: HybridPlaybackSeekIntent
    ) throws -> Double {
        let bounded = try HybridSeekTargetPolicy.target(
            requested: requested,
            duration: duration
        )
        return disposition(
            target: bounded,
            duration: duration,
            isLive: isLive,
            intent: intent
        ) == .completed ? duration : bounded
    }

    static func isAtEnd(
        time: Double,
        duration: Double,
        isLive: Bool
    ) -> Bool {
        !isLive && duration.isFinite && duration > 0
            && time >= duration - tolerance
    }

    static func disposition(
        target: Double,
        duration: Double,
        isLive: Bool,
        intent: HybridPlaybackSeekIntent
    ) -> HybridSeekEndDisposition {
        guard isAtEnd(time: target, duration: duration, isLive: isLive) else {
            return .none
        }
        return intent == .automaticSkip ? .completed : .parked
    }
}

@MainActor
protocol HybridSeekEngine: AnyObject {
    var currentTime: Double { get }
    var duration: Double { get }
    var isLive: Bool { get }
    var hybridHasEnded: Bool { get }
    var seekEvents: AnyPublisher<SeekEvent, Never> { get }
    func seek(to seconds: Double, exact: Bool) async
    func reloadAtCurrentPosition() async throws
    func pause()
    func play()
    func setRate(_ rate: Float)
}

extension AetherEngine: HybridSeekEngine {
    var hybridHasEnded: Bool { state == .ended }
}

/// One subscription spans one engine call. Aether closes a previous ticket
/// *before* publishing the new .began, even for two identical destinations.
struct HybridProxySeekEvents {
    let target: Double
    private(set) var id: UInt64?
    private(set) var outcome: SeekEvent.Outcome?

    mutating func record(_ event: SeekEvent) {
        guard event.origin == .programmatic, event.target == target, outcome == nil else { return }
        if id == nil {
            switch event.outcome {
            case .began:
                id = event.id
            case .rejected:
                outcome = event.outcome
            default:
                break
            }
        } else if event.id == id, event.isTerminal {
            outcome = event.outcome
        }
    }

    struct Landing: Equatable {
        let eventID: UInt64
        let time: Double
    }

    enum Failure: Error, Equatable {
        case missingLanding(SeekEvent.Outcome?)
        case invalidLanding(Double)
    }

    func landing() throws -> Landing {
        guard let id, case .landed(let time) = outcome else {
            throw Failure.missingLanding(outcome)
        }
        guard time.isFinite, time >= 0 else { throw Failure.invalidLanding(time) }
        return Landing(eventID: id, time: time)
    }
}

/// Executes the renderer half of a navigation. The owner accepts the landing
/// on its authoritative timeline before this code restores transport. Keeping
/// this boundary outside the tvOS presentation also makes the real dispatch
/// order testable without an AVPlayerViewController.
@MainActor
enum HybridSeekTransport {
    struct Landing {
        let disposition: HybridSeekEndDisposition
        let renderer: HybridProxySeekEvents.Landing?
    }

    enum Completion {
        case superseded
        case preserveTransport
        case restoreRate(Float)
    }

    @discardableResult
    static func perform(
        engine: any HybridSeekEngine,
        target: Double,
        intent: HybridPlaybackSeekIntent,
        proxyOrigin: HybridProxyNavigation.Origin? = nil,
        isCurrent: () -> Bool,
        acceptLanding: (Landing) throws -> Completion
    ) async throws -> HybridSeekEndDisposition? {
        guard isCurrent() else { return nil }
        // Aether's organic .ended is terminal. An explicit new navigation
        // reopens that same session before positioning it; it never asks
        // play() to revive or implicitly rewind a finished renderer.
        if engine.hybridHasEnded {
            try await engine.reloadAtCurrentPosition()
            guard isCurrent() else { return nil }
        }
        try Task.checkCancellation()
        // AVKit has already committed the carrier to this target. Snapping
        // dav1d to a different keyframe would leave the picture out of sync.
        let exact = intent == .automaticSkip || proxyOrigin == .avKit
        // Only a programmatic Proxy position can choose a different client
        // destination. Capture synchronously, on Aether's main-actor publisher.
        // A later clock sample could belong to preroll or to another seek.
        var events = HybridProxySeekEvents(target: target)
        let observation = proxyOrigin == .programmatic && !exact
            ? engine.seekEvents.sink { events.record($0) } : nil
        defer { observation?.cancel() }
        await engine.seek(to: target, exact: exact)
        try Task.checkCancellation()
        guard isCurrent() else { return nil }
        let renderer = try observation.map { _ in try events.landing() }

        var disposition = HybridSeekEndPolicy.disposition(
            target: target,
            duration: engine.duration,
            isLive: engine.isLive,
            intent: intent
        )
        if disposition == .none,
           HybridSeekEndPolicy.isAtEnd(
               time: renderer?.time ?? engine.currentTime,
               duration: engine.duration,
               isLive: engine.isLive
           ) {
            // AVPlayer's measured landing can be nearer the end than the
            // requested target. It must not turn the resume into a rewind.
            // Only an intentional tail skip is allowed to finish the item.
            disposition = .parked
        }
        if disposition != .none {
            // pause() also stops the actual host; Aether's parked state alone
            // does not authorize a play press, which would rewind to zero.
            engine.pause()
        }
        let completion = try acceptLanding(Landing(disposition: disposition, renderer: renderer))
        guard isCurrent() else { return nil }
        switch completion {
        case .superseded:
            return nil
        case .preserveTransport:
            break
        case .restoreRate(let rate):
            if rate == 0 {
                engine.pause()
            } else if disposition == .none {
                // A paused speed change only seeds Aether's resume rate (#730).
                // Seed it before Play, and never send Play to a tail landing.
                engine.setRate(rate)
                engine.play()
            }
        }
        return disposition
    }
}
