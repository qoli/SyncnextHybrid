import Foundation

/// A carrier can run out of HLS segments while the Server keeps playing.
/// Only a measured wait followed by sustained lag can trigger a client seek.
enum HybridProxyClientRecovery {
    case idle
    case waiting(UInt64)
    case confirming(UInt64, since: TimeInterval)
    case correcting(UInt64)
    case settling(UInt64)

    private static let lagThreshold = 0.5
    private static let confirmationInterval = 0.25

    mutating func shouldCorrect(
        generation: UInt64,
        waiting: Bool,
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
}
