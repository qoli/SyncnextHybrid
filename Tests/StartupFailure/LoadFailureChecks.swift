import Foundation

private enum HybridPlaybackError: Error {
    case sourceLoadFailed(String)
}

private enum HybridDiagnosticEmitter {
    static func emit(_ message: String) {}
}

@MainActor
private final class StartupDiagnostics {
    private(set) var observing = true
    func mark(_ event: String, probeBytes: Int64? = nil) {}
    func stop() { observing = false }
}

private struct LoadOptions {
    let probesize: Int64 = 1_048_576
}

private struct Plan {
    let url = URL(string: "https://example.invalid/video")!
    let options = LoadOptions()
}

private struct Request {
    let initialPosition: Double? = nil
    let initialAudioTrackID: Int32? = nil
}

@MainActor
private final class Engine {
    let failure: (any Error)?
    private(set) var preferredDisplayRate: Double?
    private(set) var bound = true
    private(set) var stopCount = 0
    private(set) var demuxerOpen = false

    init(failure: (any Error)?) { self.failure = failure }

    func load(url: URL, startPosition: Double?, options: LoadOptions, audioSourceStreamIndex: Int32?) async throws {
        preferredDisplayRate = 24
        demuxerOpen = true
        if let failure { throw failure }
    }

    func stop() {
        stopCount += 1
        preferredDisplayRate = nil
        demuxerOpen = false
    }

    func unbind(view: Int) { bound = false }
}

@MainActor
private struct LoadFixture {
    let engine: Engine
    let startupDiagnostics = StartupDiagnostics()
    let diagnosticsID = "load-failure-check"
    let plan = Plan()
    let request = Request()
    let surface = 0

    func load() async throws {
        // PRODUCTION_ENGINE_LOAD
    }
}

@main
private struct LoadFailureChecks {
    @MainActor
    static func main() async throws {
        let failures: [any Error] = [
            NSError(domain: "HLSVideoEngine", code: -1),
            CancellationError(),
        ]
        for failure in failures {
            let fixture = LoadFixture(engine: Engine(failure: failure))
            do {
                try await fixture.load()
                fatalError("The original load failure must still reach the caller")
            } catch HybridPlaybackError.sourceLoadFailed(let reason) {
                precondition(reason == String(describing: failure), "Preserve the original error diagnostic")
                precondition(fixture.engine.preferredDisplayRate == nil,
                             "A failed startup must release negotiated 24 Hz before reporting its error")
                precondition(fixture.engine.stopCount == 1 && !fixture.engine.demuxerOpen,
                             "The incomplete engine must be stopped, including its source resources")
                precondition(!fixture.engine.bound && !fixture.startupDiagnostics.observing,
                             "Failed startup must detach its surface and startup observation")
            }
        }

        let successful = LoadFixture(engine: Engine(failure: nil))
        try await successful.load()
        precondition(successful.engine.preferredDisplayRate == 24 && successful.engine.stopCount == 0,
                     "A successful load must retain its negotiated playback mode")
        precondition(successful.engine.bound && successful.startupDiagnostics.observing,
                     "A successful load must remain attached for session initialization")
        print("Playback load failure checks passed: 24 Hz release, source failure, cancellation, diagnostics and successful-load ownership")
    }
}
