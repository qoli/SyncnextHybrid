import Foundation

/// A seek response can precede the timebase change. Sample only after that
/// response, on the Server's existing ticks, without driving either clock.
struct HybridProxySeekStability {
    let generation: UInt64
    let target: Double
    private var previousTime: Double?

    init(generation: UInt64, target: Double) {
        self.generation = generation
        self.target = target
    }

    mutating func interrupt() {
        previousTime = nil
    }

    mutating func observe(
        generation: UInt64,
        serverTime: Double,
        runningTime: Double?
    ) -> Bool {
        guard generation == self.generation else { return false }
        // A previous landing can still be visible after a rewind. Also avoid
        // pulling the carrier ahead when the renderer restarted far too early.
        guard let time = runningTime, time.isFinite,
              abs(serverTime - time) <= HybridProxyClientRecovery.lagThreshold else {
            previousTime = nil
            return false
        }
        defer { previousTime = time }
        guard let previousTime else { return false }
        return time > previousTime && time >= target
    }
}

/// A carrier can run out of HLS segments while the Server keeps playing.
/// Only a measured wait followed by sustained lag can trigger a client seek.
enum HybridProxyClientRecovery {
    case idle
    case waiting(UInt64)
    case confirming(UInt64, since: TimeInterval)
    case correcting(UInt64)
    case settling(UInt64)

    fileprivate static let lagThreshold = 0.5
    private static let confirmationInterval = 0.25

    mutating func shouldCorrect(
        generation: UInt64,
        waiting: Bool,
        rendererReady: Bool,
        lag: @autoclosure () -> Double,
        uptime: TimeInterval
    ) -> Bool {
        switch self {
        case .correcting(generation):
            return false
        case .settling(generation):
            // A wait caused by our own seek must not arm another seek.
            if !waiting, abs(lag()) <= Self.lagThreshold { self = .idle }
            return false
        case _ where waiting:
            self = .waiting(generation)
            return false
        case .waiting(generation), .confirming(generation, _):
            // Keep the actual wait, but never count unstable time toward
            // the sustained lag required for a correction.
            guard rendererReady else {
                self = .waiting(generation)
                return false
            }
            let delta = lag()
            guard delta.isFinite, delta > Self.lagThreshold else {
                self = .idle
                return false
            }
            guard case .confirming(_, let since) = self else {
                self = .confirming(generation, since: uptime)
                return false
            }
            guard uptime - since >= Self.confirmationInterval else { return false }
            self = .correcting(generation)
            return true
        default:
            self = .idle
            return false
        }
    }

    mutating func didComplete(generation: UInt64) {
        guard case .correcting(generation) = self else { return }
        self = .settling(generation)
    }
}

struct HybridProxyNavigation: Equatable {
    enum Origin: Equatable {
        case avKit
        case programmatic
    }

    let generation: UInt64
    let oldTime: Double
    let targetTime: Double
    let origin: Origin
    let intent: HybridPlaybackSeekIntent

    init(
        generation: UInt64,
        oldTime: Double,
        targetTime: Double,
        origin: Origin = .avKit,
        intent: HybridPlaybackSeekIntent = .position
    ) {
        self.generation = generation
        self.oldTime = oldTime
        self.targetTime = targetTime
        self.origin = origin
        self.intent = intent
    }

    var distance: Double {
        abs(targetTime - oldTime)
    }

    /// willResume has no generation. Match both ends of the outstanding
    /// selection, allowing conversion to the 600 Hz return value and back.
    func matchesAVKitResume(from old: Double, to target: Double) -> Bool {
        let tolerance = 2.0 / 600
        return origin == .avKit && abs(old - oldTime) <= tolerance
            && abs(target - targetTime) <= tolerance
    }
}
