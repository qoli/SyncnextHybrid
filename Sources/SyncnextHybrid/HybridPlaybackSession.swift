#if os(tvOS)
import AetherEngine
import AVFoundation
import AVKit
import Combine
import Foundation
import UIKit

@MainActor
public final class HybridPlaybackSession:
    NSObject,
    ObservableObject,
    @preconcurrency AVPlayerViewControllerDelegate
{
    public let request: HybridPlaybackRequest
    public let events: AsyncStream<HybridPlaybackEvent>

    @Published public private(set) var avPlayer: AVPlayer
    @Published public private(set) var snapshot: HybridPlaybackSnapshot

    public var hlsProxyServerObservation:
        HybridHLSProxyServerObservation?
    {
        guard let proxyContext,
              avPlayer === proxyContext.player else {
            return nil
        }
        let state = proxyContext.timeline.state
        return HybridHLSProxyServerObservation(
            seekGeneration: state.seekGeneration,
            resolvedSegmentIndices: state.resolvedSegmentIndices
        )
    }

    private struct ProxyContext {
        let timeline: HybridHLSTimelineProxy
        let player: AVPlayer
        let duration: Double
    }

    private let engine: AetherEngine
    private let surface: AetherPlayerView
    private let proxyContext: ProxyContext?
    private let sourceAdmission: HybridRemoteSourceAdmission
    private var manifestFallbackServer: HybridHLSManifestServer?
    private var proxyTimeline: HybridHLSTimelineProxy {
        guard let proxyContext else {
            preconditionFailure("Proxy timeline requested by native AVPlayer route")
        }
        return proxyContext.timeline
    }
    private var proxyPlayer: AVPlayer {
        guard let proxyContext else {
            preconditionFailure("Proxy player requested by native AVPlayer route")
        }
        return proxyContext.player
    }
    private var proxyDuration: Double {
        guard let proxyContext else {
            preconditionFailure("Proxy duration requested by native AVPlayer route")
        }
        return proxyContext.duration
    }
    private let diagnosticsID = String(
        UUID().uuidString.prefix(8)
    )
    private let eventContinuation: AsyncStream<HybridPlaybackEvent>.Continuation

    private weak var attachedController: AVPlayerViewController?
    private weak var previousControllerDelegate:
        (any AVPlayerViewControllerDelegate)?
    private var previousCustomMenuItems: [UIMenuElement] = []
    private var observations = Set<AnyCancellable>()
    private var proxyRateObservation: NSKeyValueObservation?
    private var proxyNavigationTasks:
        [UInt64: Task<Void, Never>] = [:]
    private var completedProxyClientSeekGenerations: Set<UInt64> = []
    private struct PendingServerSeekContext {
        let oldTime: Double
        let origin: HybridProxyNavigation.Origin
    }
    private var pendingServerSeekContext: PendingServerSeekContext?
    private var requestedRate: Float = 1
    private var lastLoggedHLSMaterial: HybridHLSProxyMaterial?
    private var stopped = false
    private var foregroundRecovery =
        HybridForegroundRecoveryCoordinator()
    private var foregroundRecoveryTask: Task<Void, Never>?
    private var audioSelectionRevision: UInt64 = 0
    private var lastNativePlayerIdentity: ObjectIdentifier?

    public init(request: HybridPlaybackRequest) async throws {
        self.request = request

        let eventPair = AsyncStream<HybridPlaybackEvent>.makeStream()
        events = eventPair.stream
        eventContinuation = eventPair.continuation

        do {
            engine = try AetherEngine()
        } catch {
            throw HybridPlaybackError.sourceLoadFailed(
                String(describing: error)
            )
        }
        surface = AetherPlayerView()
        engine.bind(view: surface)

        let externalSubtitles = request.externalSubtitles.map {
            ExternalSubtitleTrack(
                url: $0.url,
                name: $0.name,
                language: $0.language,
                httpHeaders: $0.httpHeaders,
                formatHint: $0.formatHint
            )
        }
        let admission = try await
            HybridRemoteSourceAdmission.classify(
                url: request.url,
                httpHeaders: request.httpHeaders
            )
        sourceAdmission = admission
        let originalPlan = HybridPlaybackPlan.make(
            request: request,
            externalSubtitles: externalSubtitles,
            admission: admission
        )
        let prepared: (plan: HybridPlaybackPlan, server: HybridHLSManifestServer?)
        do {
            prepared = try await originalPlan.prepareManifestFallback()
        } catch is CancellationError {
            engine.unbind(view: surface)
            throw CancellationError()
        } catch {
            HybridDiagnosticEmitter.emit(
                "SYNCNEXT_HYBRID_MANIFEST_FALLBACK session=\(diagnosticsID) event=failed"
                    + " reason=preparation-failed"
            )
            engine.unbind(view: surface)
            throw HybridPlaybackError.sourceLoadFailed(String(describing: error))
        }
        let plan = prepared.plan
        manifestFallbackServer = prepared.server
        var initialized = false
        defer {
            if !initialized { prepared.server?.stop() }
        }
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_ADMISSION "
                + "session=\(diagnosticsID) "
                + "\(admission.diagnosticFields) "
                + "originalSourceID="
                + HybridPlaybackPlan.sourceID(request.url) + " "
                + "\(plan.diagnosticFields) "
                + "nativeRemoteHLS=\(plan.options.nativeRemoteHLS) "
                + "heldSourceConnection=\(plan.options.heldSourceConnection) "
                + "isLive=\(plan.options.isLive)"
        )
        do {
            try await engine.load(
                url: plan.url,
                startPosition: request.initialPosition,
                options: plan.options
            )
        } catch {
            let nsError = error as NSError
            HybridDiagnosticEmitter.emit(
                "SYNCNEXT_HYBRID_LOAD "
                    + "session=\(diagnosticsID) event=failed "
                    + "errorType=\(String(describing: type(of: error))) "
                    + "domain=\(nsError.domain) code=\(nsError.code)"
            )
            engine.unbind(view: surface)
            throw HybridPlaybackError.sourceLoadFailed(
                String(describing: error)
            )
        }

        guard engine.currentAVPlayer != nil
                || engine.sourceVideoWidth > 0
                || engine.sourceVideoHeight > 0 else {
            engine.stop()
            engine.unbind(view: surface)
            throw HybridPlaybackError.pureAudioUnsupported
        }

        let initialRoute: HybridPlaybackRoute
        if let nativePlayer = engine.currentAVPlayer {
            proxyContext = nil
            avPlayer = nativePlayer
            initialRoute = .nativeAVPlayer
            engine.unbind(view: surface)
            lastNativePlayerIdentity = ObjectIdentifier(nativePlayer)
        } else {
            let proxyDuration = try HybridProxyDurationPolicy.duration(
                admission: admission,
                engineDuration: engine.duration
            )
            let timeline = try await ProxyMediaFactory.makeTimeline(
                duration: proxyDuration,
                initialPosition: request.initialPosition ?? 0,
                initialBufferedThrough:
                    HybridHLSProxyMaterialPolicy.bufferedThrough(
                        bufferedPosition: engine.bufferedPosition,
                        renderedSourceTime: engine.sourceTime
                    )
            )
            let context = ProxyContext(
                timeline: timeline,
                player: timeline.player,
                duration: proxyDuration
            )
            proxyContext = context
            avPlayer = context.player
            initialRoute = .avKitProxy
            lastNativePlayerIdentity = nil
        }
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_ROUTE "
                + "session=\(diagnosticsID) event=selected "
                + "route=\(initialRoute) "
                + "nativePlayerPresent=\(engine.currentAVPlayer != nil) "
                + "proxyCreated=\(proxyContext != nil)"
        )
        snapshot = Self.makeSnapshot(
            engine: engine,
            route: initialRoute,
            proxyState: proxyContext?.timeline.state,
            sourceAdmission: sourceAdmission,
            nativeRate: requestedRate,
            audioSelectionRevision: audioSelectionRevision
        )

        super.init()
        proxyContext?.timeline.setEventHandler { [weak self] event in
            self?.handleProxyServerEvent(event)
        }
        installObservers()
        applyAetherMaterial()
        if snapshot.route == .avKitProxy,
           let initialPosition = request.initialPosition,
           initialPosition > 0 {
            try await seek(to: initialPosition)
        }
        publishSnapshot()
        initialized = true
    }

    public func attach(
        to controller: AVPlayerViewController
    ) throws {
        guard !stopped else {
            throw HybridPlaybackError.sessionStopped
        }
        if attachedController !== controller {
            detach()
        }
        attachedController = controller
        previousControllerDelegate = controller.delegate
        previousCustomMenuItems = controller.transportBarCustomMenuItems
        controller.delegate = self
        controller.player = avPlayer
        controller.transportBarCustomMenuItems =
            previousCustomMenuItems + makeTrackMenus()
        try updateSurfaceAttachment(for: snapshot.route)
    }

    public func detach() {
        guard let controller = attachedController else {
            return
        }
        surface.removeFromSuperview()
        engine.unbind(view: surface)
        controller.transportBarCustomMenuItems = previousCustomMenuItems
        controller.delegate = previousControllerDelegate
        controller.player = nil
        attachedController = nil
        previousControllerDelegate = nil
        previousCustomMenuItems = []
    }

    public func playerViewController(
        _ playerViewController: AVPlayerViewController,
        timeToSeekAfterUserNavigatedFrom oldTime: CMTime,
        to targetTime: CMTime
    ) -> CMTime {
        guard !stopped,
              attachedController === playerViewController,
              snapshot.route == .avKitProxy,
              let proxyContext else {
            return targetTime
        }
        proxyDiagnostics(
            "navigation-target-received",
            "old=\(oldTime.seconds)",
            "target=\(targetTime.seconds)",
            "engineTime=\(engine.currentTime)",
            "proxyTime=\(proxyContext.player.currentTime().seconds)",
            "duration=\(engine.duration)",
            "requestedRate=\(requestedRate)"
        )
        guard oldTime.seconds.isFinite,
              targetTime.seconds.isFinite,
              proxyContext.duration.isFinite,
              proxyContext.duration > 0 else {
            proxyDiagnostics(
                "navigation-target-rejected",
                "reason=invalid-time-or-duration"
            )
            return targetTime
        }

        let boundedOld = max(0, min(oldTime.seconds, proxyContext.duration))
        let boundedTarget = max(
            0,
            min(targetTime.seconds, proxyContext.duration)
        )
        // AVKit asks for its final user-selected time before it performs the
        // client seek. This is the deliberate fast path: establish the same
        // authoritative Server generation and waitingToPlay state, but send
        // Aether the operation directly from the AVKit UI callback instead of
        // reflecting it back through the Server's seekRequested event.
        let generation = proxyContext.timeline.prepareSeek(
            to: boundedTarget,
            emitsSeekRequest: false
        )
        proxyDiagnostics(
            "avkit-seek-projected",
            "generation=\(generation)",
            "target=\(boundedTarget)",
            "serverPhase=\(proxyContext.timeline.state.phase)"
        )
        forwardProxySeekToAether(
            HybridProxyNavigation(
                generation: generation,
                oldTime: boundedOld,
                targetTime: boundedTarget,
                origin: .avKit
            )
        )
        return CMTime(seconds: boundedTarget, preferredTimescale: 600)
    }

    public func playerViewController(
        _ playerViewController: AVPlayerViewController,
        willResumePlaybackAfterUserNavigatedFrom oldTime: CMTime,
        to targetTime: CMTime
    ) {
        guard !stopped,
              attachedController === playerViewController,
              snapshot.route == .avKitProxy,
              let proxyContext else {
            return
        }
        // Completion observation only. The operation was already accepted in
        // timeToSeekAfterUserNavigatedFrom, before AVKit began its HLS seek.
        proxyDiagnostics(
            "navigation-will-resume",
            "old=\(oldTime.seconds)",
            "target=\(targetTime.seconds)",
            "serverGeneration=\(proxyContext.timeline.state.seekGeneration)",
            "serverPhase=\(proxyContext.timeline.state.phase)"
        )
        markAVKitProxyClientSeekCompleted(
            generation: proxyContext.timeline.state.seekGeneration
        )
    }

    public func play() {
        guard !stopped else {
            return
        }
        requestedRate = max(requestedRate, 1)
        guard snapshot.route == .avKitProxy else {
            engine.play()
            engine.setRate(requestedRate)
            publishSnapshot()
            return
        }
        commandProxyRate(requestedRate, reason: "public-play")
        publishSnapshot()
    }

    public func pause() {
        guard !stopped else {
            return
        }
        guard snapshot.route == .avKitProxy else {
            engine.pause()
            publishSnapshot()
            return
        }
        commandProxyRate(0, reason: "public-pause")
        publishSnapshot()
    }

    public func seek(to seconds: Double) async throws {
        guard !stopped else {
            throw HybridPlaybackError.sessionStopped
        }
        let target = try HybridSeekTargetPolicy.target(
            requested: seconds,
            duration: engine.duration
        )
        guard snapshot.route == .avKitProxy else {
            await engine.seek(to: target)
            publishSnapshot()
            return
        }
        let oldTime = proxyTimeline.state.currentTime
        proxyDiagnostics(
            "public-seek-began",
            "target=\(target)",
            "requestedRate=\(requestedRate)",
            "enginePhase=\(engine.playbackPhase)",
            "engineTime=\(engine.currentTime)",
            "proxyTime=\(proxyPlayer.currentTime().seconds)"
        )
        pendingServerSeekContext = PendingServerSeekContext(
            oldTime: oldTime,
            origin: .programmatic
        )
        proxyTimeline.prepareSeek(to: target)
        requestProxyAuthoritySeek(
            to: target,
            reason: "public-seek-begin"
        )
        publishSnapshot()
    }

    /// Client-side completion is diagnostic synchronization for App UI
    /// capture. It never replaces the HLS Proxy Server's seek authority.
    public func hasAVKitProxyClientCompletedSeek(
        generation: UInt64
    ) -> Bool {
        completedProxyClientSeekGenerations.contains(generation)
    }

    public func setRate(_ rate: Float) {
        guard !stopped else {
            return
        }
        let bounded = max(0, min(rate, engine.maxSupportedRate))
        requestedRate = bounded
        guard snapshot.route == .avKitProxy else {
            if bounded == 0 {
                engine.pause()
            } else {
                engine.setRate(bounded)
            }
            publishSnapshot()
            return
        }
        commandProxyRate(bounded, reason: "public-set-rate")
        publishSnapshot()
    }

    /// Accepts mounted-player lifecycle edges. The presentation layer only
    /// reports UIKit state; this session owns recovery, route rebinding, and
    /// transport restoration.
    public func handleLifecycle(
        _ event: HybridPlaybackLifecycleEvent
    ) {
        guard !stopped else {
            lifecycleDiagnostics(
                "event-ignored",
                "reason=session-stopped",
                "eventName=\(event)"
            )
            return
        }
        switch event {
        case .enteredBackground:
            foregroundRecoveryTask?.cancel()
            foregroundRecoveryTask = nil
            let resumeRate = foregroundResumeRate()
            guard let recovery = foregroundRecovery.enterBackground(
                resumeRate: resumeRate
            ) else {
                return
            }
            lifecycleDiagnostics(
                "background-entered",
                "epoch=\(recovery.epoch)",
                "route=\(snapshot.route)",
                "resumeRate=\(lifecycleRateField(resumeRate))",
                "enginePhase=\(engine.playbackPhase)"
            )
        case .becameActive:
            guard let recovery =
                    foregroundRecovery.beginForegroundRecovery() else {
                lifecycleDiagnostics(
                    "active-ignored",
                    "reason=no-backgrounded-session",
                    "phase=\(foregroundRecovery.phase)"
                )
                return
            }
            lifecycleDiagnostics(
                "recovery-began",
                "epoch=\(recovery.epoch)",
                "route=\(snapshot.route)",
                "resumeRate=\(lifecycleRateField(recovery.resumeRate))"
            )
            foregroundRecoveryTask = Task { @MainActor [weak self] in
                await self?.recoverAfterForegroundTransition(recovery)
            }
        }
    }

    public func selectAudioTrack(id: Int) {
        guard !stopped,
              engine.audioTracks.contains(where: { $0.id == id }) else {
            return
        }
        engine.selectAudioTrack(index: id)
    }

    /// One-shot PCM for fingerprint v2. Provider resolution is explicit:
    /// loopback VOD reuses Aether's SegmentCache, while native HLS and normal
    /// seekable sources use an independent bounded cursor bound to the same
    /// audio selection captured for that request. Playback audio changes do not
    /// invalidate an in-flight fingerprint batch.
    public func fingerprintAudio(
        request fingerprintRequest: HybridFingerprintAudioRequest,
        audioSelection: HybridRemoteHLSAudioSelection? = nil,
        onProgress: HybridFingerprintAudioProgressHandler? = nil
    ) async throws -> HybridFingerprintAudioBatch {
        guard !stopped else {
            throw HybridFingerprintAudioError.sessionStopped
        }

        guard fingerprintRequest.deadlineSeconds.isFinite,
              fingerprintRequest.deadlineSeconds > 0 else {
            throw HybridFingerprintAudioError.invalidDeadline
        }
        let provider = try HybridFingerprintAudioProviderResolver.resolve(
            admission: sourceAdmission, region: fingerprintRequest.region
        )
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_FINGERPRINT_PROVIDER "
                + "session=\(diagnosticsID) "
                + "provider=\(provider.rawValue) "
                + "range=\(String(format: "%.3f", fingerprintRequest.sourceRange.lowerBound))..."
                + "\(String(format: "%.3f", fingerprintRequest.sourceRange.upperBound))"
        )

        let batch: HybridFingerprintAudioBatch
        do {
            switch provider {
            case .segmentCache:
                let cached = try await engine.fingerprintAudio(
                    in: fingerprintRequest.sourceRange
                )
                batch = HybridFingerprintAudioBatch(
                    buffers: cached.buffers.map {
                        HybridFingerprintAudioBuffer(
                            buffer: $0.buffer,
                            sourceTime: $0.sourceTime,
                            discontinuity: $0.discontinuity
                        )
                    },
                    sourceRange: cached.sourceRange,
                    provider: .segmentCache,
                    segmentCount: cached.segmentCount,
                    preparationSeconds: cached.cacheWaitSeconds,
                    cacheWaitSeconds: cached.cacheWaitSeconds,
                    decodeSeconds: cached.decodeSeconds
                )
            case .independentRemoteHLS:
                let selection: HybridRemoteHLSAudioSelection
                if let audioSelection {
                    selection = audioSelection
                } else {
                    selection = try await nativeHLSAudioSelection()
                }
                let source = HybridIndependentFingerprintAudioSource.remoteHLS(
                    HybridRemoteHLSAudioRequest(
                        url: request.url,
                        httpHeaders: request.httpHeaders,
                        selection: selection
                    )
                )
                batch = try await Task.detached(priority: .utility) {
                    try await HybridIndependentFingerprintAudio.decode(
                        source: source,
                        range: fingerprintRequest.sourceRange,
                        deadlineSeconds: fingerprintRequest.deadlineSeconds,
                        onProgress: onProgress
                    )
                }.value
            case .independentDemuxer:
                let selectedTrack = engine.audioTracks.first {
                    $0.id == engine.activeAudioTrackIndex
                }
                let source = HybridIndependentFingerprintAudioSource.demuxer(
                    url: request.url,
                    httpHeaders: request.httpHeaders,
                    selectedTrack: selectedTrack
                )
                batch = try await Task.detached(priority: .utility) {
                    try await HybridIndependentFingerprintAudio.decode(
                        source: source,
                        range: fingerprintRequest.sourceRange,
                        deadlineSeconds: fingerprintRequest.deadlineSeconds,
                        onProgress: onProgress
                    )
                }.value
            }
        } catch let error as AetherFingerprintAudioError {
            HybridDiagnosticEmitter.emit("SYNCNEXT_HYBRID_FINGERPRINT_CACHE event=failed error=\(error)")
            switch error {
            case .invalidRange:
                throw HybridFingerprintAudioError.invalidRange
            case .loopbackVODRequired, .sourceAxisUnavailable:
                throw HybridFingerprintAudioError.sourceUnavailable
            case .audioTrackUnavailable:
                throw HybridFingerprintAudioError.audioTrackUnavailable
            case .segmentUnavailable, .segmentTimelineUnavailable, .segmentDecodeFailed:
                throw HybridFingerprintAudioError.sourceUnavailable
            case .discontinuousRange:
                throw HybridFingerprintAudioError.discontinuousRange
            case .incompleteRange:
                throw HybridFingerprintAudioError.incompleteRange
            case .sessionChanged:
                throw HybridFingerprintAudioError.sessionChanged
            }
        }
        guard !stopped else {
            throw HybridFingerprintAudioError.sessionStopped
        }

        return batch
    }

    /// Uses the existing PCM/file fingerprint entrypoints. Only a material
    /// acquisition failure activates the explicitly authorized extractor fallback.
    public func fingerprintArtifact(
        request fingerprintRequest: HybridFingerprintAudioRequest,
        label: String,
        onProgress: HybridFingerprintAudioProgressHandler? = nil
    ) async throws -> RepeatedSegmentFingerprintArtifact {
        guard !stopped else { throw HybridFingerprintAudioError.sessionStopped }
        guard fingerprintRequest.deadlineSeconds.isFinite, fingerprintRequest.deadlineSeconds > 0 else {
            throw HybridFingerprintAudioError.invalidDeadline
        }
        let deadline = ProcessInfo.processInfo.systemUptime + fingerprintRequest.deadlineSeconds
        _ = try HybridFingerprintAudioProviderResolver.resolve(
            admission: sourceAdmission, region: fingerprintRequest.region
        )
        let selectedTrack = engine.audioTracks.first { $0.id == engine.activeAudioTrackIndex }
        let selection = sourceAdmission.isConfirmedHLS ? try await nativeHLSAudioSelection() : nil
        let batch: HybridFingerprintAudioBatch
        do {
            try Task.checkCancellation()
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw HybridFingerprintAudioError.deadlineExceeded }
            batch = try await fingerprintAudio(
                request: HybridFingerprintAudioRequest(
                    sourceRange: fingerprintRequest.sourceRange,
                    deadlineSeconds: remaining, region: fingerprintRequest.region
                ),
                audioSelection: selection, onProgress: onProgress
            )
        } catch let error as HybridFingerprintAudioError where error.canUseIntroAudioExtraction {
            try Task.checkCancellation()
            guard !stopped else { throw HybridFingerprintAudioError.sessionStopped }
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw HybridFingerprintAudioError.deadlineExceeded
            }
            let extraction = HybridIntroAudioExtractionRequest(
                url: request.url, httpHeaders: request.httpHeaders,
                sourceRange: fingerprintRequest.sourceRange,
                outputURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aac"),
                audioSelection: selection, selectedTrack: selectedTrack
            )
            HybridDiagnosticEmitter.emit("SYNCNEXT_HYBRID_FINGERPRINT_FALLBACK event=started primaryError=\(error)")
            do {
                let artifact = try await Task.detached(priority: .utility) {
                    defer {
                        if FileManager.default.fileExists(atPath: extraction.outputURL.path) {
                            try? FileManager.default.removeItem(at: extraction.outputURL)
                        }
                    }
                    let audio = try await HybridIntroAudioExtractor.extract(request: extraction)
                    guard ProcessInfo.processInfo.systemUptime < deadline else {
                        throw HybridFingerprintAudioError.deadlineExceeded
                    }
                    let range = extraction.sourceRange
                    // Same leading/trailing coverage tolerances as the PCM provider.
                    guard audio.sourceStartSeconds <= range.lowerBound + 0.05,
                          audio.sourceStartSeconds + audio.sourceDuration >= range.upperBound - 0.25 else {
                        throw HybridFingerprintAudioError.incompleteRange
                    }
                    return try RepeatedSegmentFingerprint.compute(
                        audioFileURL: audio.url, label: label, sourceStartSeconds: audio.sourceStartSeconds
                    )
                }.value
                try Task.checkCancellation()
                guard !stopped else { throw HybridFingerprintAudioError.sessionStopped }
                HybridDiagnosticEmitter.emit("SYNCNEXT_HYBRID_FINGERPRINT_FALLBACK event=completed")
                return artifact
            } catch {
                HybridDiagnosticEmitter.emit("SYNCNEXT_HYBRID_FINGERPRINT_FALLBACK event=failed error=\(error)")
                throw error
            }
        }
        try Task.checkCancellation()
        guard !stopped else { throw HybridFingerprintAudioError.sessionStopped }
        guard ProcessInfo.processInfo.systemUptime < deadline else {
            throw HybridFingerprintAudioError.deadlineExceeded
        }
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_FINGERPRINT_PCM provider=\(batch.provider.rawValue) segments=\(batch.segmentCount) "
                + "preparationSeconds=\(batch.preparationSeconds) cacheWaitSeconds=\(batch.cacheWaitSeconds) decodeSeconds=\(batch.decodeSeconds)"
        )
        return try await Task.detached(priority: .utility) {
            try RepeatedSegmentFingerprint.compute(audioBatch: batch, label: label)
        }.value
    }

    public func selectSubtitleTrack(id: Int?) {
        guard !stopped else {
            return
        }
        if let id {
            guard engine.subtitleTracks.contains(
                where: { $0.id == id }
            ) else {
                return
            }
            engine.selectSubtitleTrack(index: id)
        } else {
            engine.clearSubtitle()
        }
    }

    public func stop() {
        guard !stopped else {
            return
        }
        stopped = true
        foregroundRecovery.stop()
        foregroundRecoveryTask?.cancel()
        foregroundRecoveryTask = nil
        proxyNavigationTasks.values.forEach { $0.cancel() }
        proxyNavigationTasks.removeAll()
        detach()
        engine.stop()
        manifestFallbackServer?.stop()
        manifestFallbackServer = nil
        proxyContext?.player.pause()
        proxyContext?.timeline.stop()
        eventContinuation.finish()
    }

    deinit {
        manifestFallbackServer?.stop()
        foregroundRecoveryTask?.cancel()
        proxyNavigationTasks.values.forEach { $0.cancel() }
        eventContinuation.finish()
        proxyRateObservation?.invalidate()
    }

    private func installObservers() {
        engine.$currentAVPlayer
            .sink { [weak self] player in
                Task { @MainActor in
                    self?.applyAetherPlayer(player)
                }
            }
            .store(in: &observations)

        engine.$playbackPhase
            .sink { [weak self] phase in
                Task { @MainActor in
                    guard let self else {
                        return
                    }
                    self.applyAetherMaterial()
                    if self.snapshot.route == .nativeAVPlayer {
                        self.publishSnapshot()
                    }
                }
            }
            .store(in: &observations)

        engine.$duration
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self,
                          self.snapshot.route == .nativeAVPlayer else {
                        return
                    }
                    self.publishSnapshot()
                }
            }
            .store(in: &observations)

        engine.clock.$currentTime
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self,
                          self.snapshot.route == .nativeAVPlayer else {
                        return
                    }
                    self.publishSnapshot()
                }
            }
            .store(in: &observations)

        engine.clock.$bufferedPosition
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.applyAetherMaterial()
                }
            }
            .store(in: &observations)

        engine.$audioTracks
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.refreshMenusAndSnapshot()
                }
            }
            .store(in: &observations)

        engine.$subtitleTracks
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.refreshMenusAndSnapshot()
                }
            }
            .store(in: &observations)

        engine.$activeAudioTrackIndex
            .sink { [weak self] selectedID in
                Task { @MainActor in
                    guard let self else {
                        return
                    }
                    let selectionChanged =
                        self.snapshot.selectedAudioTrackID != selectedID
                    if selectionChanged {
                        let previousRevision = self.audioSelectionRevision
                        self.audioSelectionRevision &+= 1
                        HybridDiagnosticEmitter.emit(
                            "SYNCNEXT_HYBRID_AUDIO_SELECTION "
                                + "session=\(self.diagnosticsID) "
                                + "event=revision-changed "
                                + "source=activeAudioTrackIndex "
                                + "oldRevision=\(previousRevision) "
                                + "newRevision=\(self.audioSelectionRevision) "
                                + "snapshotTrack=\(self.snapshot.selectedAudioTrackID.map(String.init) ?? "nil") "
                                + "engineTrack=\(selectedID.map(String.init) ?? "nil") "
                                + "time=\(String(format: "%.3f", self.engine.currentTime)) "
                                + "item=\(self.nativePlayerItemIdentity())"
                        )
                    }
                    self.refreshMenusAndSnapshot()
                }
            }
            .store(in: &observations)

        engine.$activeSubtitleTrackIndex
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.refreshMenusAndSnapshot()
                }
            }
            .store(in: &observations)

        if let proxyContext {
            proxyRateObservation = proxyContext.player.observe(
                \.rate,
                options: [.new]
            ) { [weak self] _, change in
                guard let rate = change.newValue else {
                    return
                }
                Task { @MainActor in
                    guard let self else {
                        return
                    }
                    self.proxyDiagnostics(
                        "rate-observed",
                        "rate=\(rate)",
                        "enginePhase=\(self.engine.playbackPhase)",
                        "engineTime=\(self.engine.currentTime)",
                        "proxyTime=\(proxyContext.player.currentTime().seconds)",
                        "requestedRate=\(self.requestedRate)"
                    )
                    guard self.snapshot.route == .avKitProxy else {
                        return
                    }
                    let clientIsWaiting =
                        proxyContext.player.timeControlStatus
                        == .waitingToPlayAtSpecifiedRate
                    let hasPendingNavigation =
                        !self.proxyNavigationTasks.isEmpty
                    guard HybridHLSProxyRateObservationPolicy.shouldAccept(
                        rate: rate,
                        clientIsWaiting: clientIsWaiting,
                        hasPendingNavigation: hasPendingNavigation
                    ) else {
                        self.proxyDiagnostics(
                            "rate-forward-ignored",
                            "reason="
                                + (hasPendingNavigation
                                    ? "seek-in-flight"
                                    : "waiting-to-play"),
                            "rate=\(rate)",
                            "serverRate="
                                + "\(proxyContext.timeline.state.rate)"
                        )
                        return
                    }
                    proxyContext.timeline.acceptClientRate(rate)
                }
            }
        }

        // Deliberately do not translate AVPlayerItem.timeJumpedNotification
        // into an Aether seek. Proxy initialization and programmatic seeks
        // emit that notification too. AVKit's navigation delegate above is
        // the user-intent boundary.
    }

    private func applyAetherPlayer(_ player: AVPlayer?) {
        guard !stopped else {
            return
        }
        let oldRoute = snapshot.route
        let newRoute: HybridPlaybackRoute
        if let player {
            let newIdentity = ObjectIdentifier(player)
            lastNativePlayerIdentity = newIdentity
            avPlayer = player
            newRoute = .nativeAVPlayer
        } else if let proxyContext {
            lastNativePlayerIdentity = nil
            avPlayer = proxyContext.player
            newRoute = .avKitProxy
        } else {
            // A native session owns no Proxy Server. A transient nil player
            // publication during teardown or item replacement must not invent
            // a proxy route that was never constructed.
            return
        }
        if newRoute != .avKitProxy {
            proxyNavigationTasks.values.forEach { $0.cancel() }
            proxyNavigationTasks.removeAll()
        }
        if attachedController?.player !== avPlayer {
            attachedController?.player = avPlayer
        }
        do {
            try updateSurfaceAttachment(for: newRoute)
        } catch {
            eventContinuation.yield(
                .snapshot(
                    HybridPlaybackSnapshot(
                        phase: .failed(error.localizedDescription),
                        route: newRoute,
                        currentTime: engine.currentTime,
                        duration:
                            HybridNativeSnapshotDurationPolicy.duration(
                                admission: sourceAdmission,
                                engineDuration: engine.duration
                            ),
                        rate: requestedRate,
                        selectedAudioTrackID:
                            engine.activeAudioTrackIndex,
                        selectedSubtitleTrackID:
                            engine.activeSubtitleTrackIndex,
                        audioTracks:
                            Self.mapTracks(engine.audioTracks, kind: .audio),
                        subtitleTracks:
                            Self.mapTracks(
                                engine.subtitleTracks,
                                kind: .subtitle
                            )
                    )
                )
            )
        }
        publishSnapshot()
        if oldRoute != newRoute {
            eventContinuation.yield(.playerBindingChanged(newRoute))
        }
    }

    private func updateSurfaceAttachment(
        for route: HybridPlaybackRoute
    ) throws {
        guard let controller = attachedController else {
            if route == .nativeAVPlayer {
                engine.unbind(view: surface)
            } else {
                engine.bind(view: surface)
            }
            return
        }
        switch route {
        case .nativeAVPlayer:
            surface.removeFromSuperview()
            engine.unbind(view: surface)
        case .avKitProxy:
            guard let overlay = controller.contentOverlayView else {
                throw HybridPlaybackError.avKitOverlayUnavailable
            }
            if surface.superview !== overlay {
                surface.removeFromSuperview()
                surface.translatesAutoresizingMaskIntoConstraints = false
                surface.isUserInteractionEnabled = false
                overlay.insertSubview(surface, at: 0)
                NSLayoutConstraint.activate([
                    surface.leadingAnchor.constraint(
                        equalTo: overlay.leadingAnchor
                    ),
                    surface.trailingAnchor.constraint(
                        equalTo: overlay.trailingAnchor
                    ),
                    surface.topAnchor.constraint(
                        equalTo: overlay.topAnchor
                    ),
                    surface.bottomAnchor.constraint(
                        equalTo: overlay.bottomAnchor
                    ),
                ])
            }
            engine.bind(view: surface)
        }
    }

    private func applyAetherMaterial() {
        guard snapshot.route == .avKitProxy else {
            return
        }
        let supplyPhase: HybridHLSProxySupplyPhase
        switch engine.playbackPhase {
        case .loading, .rebuffering, .stalled:
            // Buffer/readiness failures are valid Aether -> Server state.
            // They withhold HLS material and project waitingToPlay without
            // letting Aether replace the Server's rate, seek, or playhead.
            // A seek still has a separate Server-owned pending gate from the
            // request until the matching Aether response.
            supplyPhase = .waiting
        case .ended:
            supplyPhase = .ended
        case .error(let message):
            supplyPhase = .failed(message)
        case .idle, .playing, .paused, .seeking:
            // These Aether transport states cannot drive the authoritative
            // HLS timeline. They are consequences of Server commands.
            supplyPhase = .flowing
        }
        let effectiveBufferedThrough =
            HybridHLSProxyMaterialPolicy.bufferedThrough(
                bufferedPosition: engine.bufferedPosition,
                renderedSourceTime: engine.sourceTime
            )
        let material = HybridHLSProxyMaterial(
            phase: supplyPhase,
            bufferedThrough: effectiveBufferedThrough
        )
        proxyTimeline.update(material: material)
        let shouldLog: Bool
        if let previous = lastLoggedHLSMaterial {
            shouldLog = previous.phase != material.phase
                || abs(
                    previous.bufferedThrough
                        - material.bufferedThrough
                ) >= 1
        } else {
            shouldLog = true
        }
        guard shouldLog else {
            return
        }
        lastLoggedHLSMaterial = material
        proxyDiagnostics(
            "hls-material-updated",
            "enginePhase=\(engine.playbackPhase)",
            "supplyPhase=\(supplyPhase)",
            "bufferedPosition=\(engine.bufferedPosition)",
            "effectiveBufferedThrough=\(effectiveBufferedThrough)",
            "engineTime=\(engine.currentTime)",
            "engineSourceTime=\(engine.sourceTime)",
            "proxyTime=\(proxyPlayer.currentTime().seconds)"
        )
    }

    private func handleProxyServerEvent(
        _ event: HybridHLSTimelineEvent
    ) {
        guard !stopped,
              snapshot.route == .avKitProxy else {
            return
        }
        switch event {
        case .stateChanged:
            publishSnapshot()
        case .transportRateChanged(let rate, _):
            forwardRateToAether(
                rate,
                reason: "hls-server-rate-event"
            )
            publishSnapshot()
        case .seekRequested(let generation, let target):
            let context = pendingServerSeekContext
            pendingServerSeekContext = nil
            let oldTime = context?.oldTime
                ?? proxyTimeline.state.currentTime
            let origin = context?.origin ?? .programmatic
            let navigation = HybridProxyNavigation(
                generation: generation,
                oldTime: oldTime,
                targetTime: target,
                origin: origin
            )
            proxyDiagnostics(
                "server-seek-projected",
                "generation=\(generation)",
                "origin=\(origin)",
                "target=\(target)"
            )
            forwardProxySeekToAether(navigation)
            publishSnapshot()
        }
    }

    private func requestProxyAuthoritySeek(
        to seconds: Double,
        reason: String
    ) {
        let target = max(0, min(seconds, proxyDuration))
        let generation = proxyTimeline.state.seekGeneration
        proxyDiagnostics(
            "seek-dispatched",
            "reason=\(reason)",
            "generation=\(generation)",
            "requested=\(seconds)",
            "target=\(target)",
            "engineTime=\(engine.currentTime)",
            "proxyTime=\(proxyPlayer.currentTime().seconds)",
            "serverGeneration=\(proxyTimeline.state.seekGeneration)"
        )
        // Forward the same authoritative Server operation to the HLS client.
        // AVPlayer owns its own cancellation semantics; Hybrid adds none.
        proxyPlayer.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: CMTime(
                seconds:
                    HybridHLSProxyPlaylist.segmentDuration / 2,
                preferredTimescale: 600
            ),
            toleranceAfter: CMTime(
                seconds:
                    HybridHLSProxyPlaylist.segmentDuration / 2,
                preferredTimescale: 600
            )
        ) { [weak self] finished in
            Task { @MainActor in
                guard let self else {
                    return
                }
                if finished {
                    self.markAVKitProxyClientSeekCompleted(
                        generation: generation
                    )
                }
                self.proxyDiagnostics(
                    "seek-completed",
                    "generation=\(generation)",
                    "finished=\(finished)",
                    "target=\(target)",
                    "engineTime=\(self.engine.currentTime)",
                    "proxyTime=\(self.proxyPlayer.currentTime().seconds)"
                )
            }
        }
    }

    private func markAVKitProxyClientSeekCompleted(
        generation: UInt64
    ) {
        completedProxyClientSeekGenerations.insert(generation)
        if completedProxyClientSeekGenerations.count > 32,
           let oldest = completedProxyClientSeekGenerations.min() {
            completedProxyClientSeekGenerations.remove(oldest)
        }
    }

    private func forwardRateToAether(
        _ rate: Float,
        reason: String
    ) {
        proxyDiagnostics(
            "rate-forwarded-to-aether",
            "reason=\(reason)",
            "rate=\(rate)",
            "enginePhaseBefore=\(engine.playbackPhase)",
            "engineTime=\(engine.currentTime)",
            "proxyTime=\(proxyPlayer.currentTime().seconds)"
        )
        if rate == 0 {
            engine.pause()
        } else {
            requestedRate = rate
            engine.play()
            engine.setRate(rate)
        }
    }

    private func forwardProxySeekToAether(
        _ navigation: HybridProxyNavigation
    ) {
        proxyDiagnostics(
            "navigation-forwarded-to-aether",
            "generation=\(navigation.generation)",
            "origin=\(navigation.origin)",
            "target=\(navigation.targetTime)",
            "transport=seek-without-pause",
            "authoritativeRate=\(proxyTimeline.state.rate)"
        )
        proxyNavigationTasks[navigation.generation] = Task {
            @MainActor [weak self] in
            guard let self else {
                return
            }
            await self.runProxyNavigationSeek(navigation)
        }
    }

    private func runProxyNavigationSeek(
        _ navigation: HybridProxyNavigation
    ) async {
        proxyDiagnostics(
            "navigation-seek-dispatched",
            "generation=\(navigation.generation)",
            "origin=\(navigation.origin)",
            "target=\(navigation.targetTime)"
        )
        await engine.seek(to: navigation.targetTime)
        proxyNavigationTasks[navigation.generation] = nil
        guard !Task.isCancelled,
              !stopped,
              snapshot.route == .avKitProxy else {
            proxyDiagnostics(
                "navigation-worker-stopped",
                "generation=\(navigation.generation)",
                "cancelled=\(Task.isCancelled)",
                "stopped=\(stopped)",
                "route=\(snapshot.route)"
            )
            return
        }

        proxyDiagnostics(
            "navigation-aether-returned",
            "generation=\(navigation.generation)",
            "origin=\(navigation.origin)",
            "target=\(navigation.targetTime)",
            "engineTime=\(engine.currentTime)"
        )
        let acknowledged = proxyTimeline.acknowledgeSeekResponse(
            generation: navigation.generation
        )
        let authoritativeRate = proxyTimeline.state.rate
        proxyDiagnostics(
            "navigation-server-wait-ended",
            "generation=\(navigation.generation)",
            "acknowledged=\(acknowledged)",
            "authoritativeRate=\(authoritativeRate)",
            "proxyPhase=\(proxyTimeline.state.phase)",
            "proxyTime=\(proxyTimeline.state.currentTime)"
        )
        if acknowledged {
            // Aether is a controlled timeline. Only the current Server seek
            // response may restore transport, and the Server's current rate
            // decides whether this is Play or remains Pause. A stale seek
            // response must never restart playback behind a newer seek.
            forwardRateToAether(
                authoritativeRate,
                reason: "hls-server-seek-response"
            )
        }
        publishSnapshot()
    }

    /// Accepts the operation on the authoritative Server first, then forwards
    /// it unchanged to the HLS client. The Server event forwards it to Aether.
    private func commandProxyRate(
        _ rate: Float,
        reason: String
    ) {
        let previousRate = proxyPlayer.rate
        proxyTimeline.commandRate(rate)
        if rate == 0 {
            proxyPlayer.pause()
        } else {
            proxyPlayer.defaultRate = rate
            proxyPlayer.play()
        }
        proxyDiagnostics(
            "rate-commanded-by-proxy-authority",
            "reason=\(reason)",
            "from=\(previousRate)",
            "to=\(rate)",
            "enginePhase=\(engine.playbackPhase)",
            "engineTime=\(engine.currentTime)",
            "proxyTime=\(proxyPlayer.currentTime().seconds)",
            "serverGeneration=\(proxyTimeline.state.seekGeneration)"
        )
    }

    private func proxyDiagnostics(
        _ event: String,
        _ fields: String...
    ) {
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_PROXY_CONTROL "
                + "session=\(diagnosticsID) "
                + "event=\(event) "
                + fields.joined(separator: " ")
        )
    }

    private func foregroundResumeRate() -> Float? {
        switch snapshot.route {
        case .avKitProxy:
            let rate = proxyTimeline.state.rate
            return rate > 0 ? rate : nil
        case .nativeAVPlayer:
            switch engine.playbackPhase {
            case .loading, .playing, .seeking, .rebuffering, .stalled:
                return max(requestedRate, 1)
            case .idle, .paused, .ended, .error:
                return nil
            }
        }
    }

    private func recoverAfterForegroundTransition(
        _ recovery: HybridForegroundRecoveryCoordinator.Recovery
    ) async {
        do {
            try await engine.reloadAtCurrentPosition()
            try Task.checkCancellation()
            guard !stopped else {
                throw HybridPlaybackError.sessionStopped
            }
            if snapshot.route == .nativeAVPlayer,
               engine.currentAVPlayer == nil {
                throw HybridPlaybackError.foregroundRecoveryFailed(
                    "AetherEngine did not publish a native AVPlayer"
                )
            }
            applyAetherPlayer(engine.currentAVPlayer)
            applyAetherMaterial()
            restoreTransport(after: recovery)
            publishSnapshot()
            guard foregroundRecovery.complete(epoch: recovery.epoch) else {
                lifecycleDiagnostics(
                    "recovery-superseded",
                    "epoch=\(recovery.epoch)"
                )
                return
            }
            lifecycleDiagnostics(
                "recovery-completed",
                "epoch=\(recovery.epoch)",
                "route=\(snapshot.route)",
                "restoredRate=\(lifecycleRateField(recovery.resumeRate))",
                "enginePhase=\(engine.playbackPhase)"
            )
        } catch is CancellationError {
            lifecycleDiagnostics(
                "recovery-cancelled",
                "epoch=\(recovery.epoch)"
            )
        } catch {
            guard foregroundRecovery.fail(epoch: recovery.epoch) else {
                lifecycleDiagnostics(
                    "recovery-failure-superseded",
                    "epoch=\(recovery.epoch)",
                    "errorType=\(String(describing: type(of: error)))"
                )
                return
            }
            let failure: HybridPlaybackError
            if let hybridError = error as? HybridPlaybackError {
                failure = hybridError
            } else {
                failure = .foregroundRecoveryFailed(
                    String(describing: error)
                )
            }
            publishForegroundRecoveryFailure(failure)
            let nsError = error as NSError
            lifecycleDiagnostics(
                "recovery-failed",
                "epoch=\(recovery.epoch)",
                "errorType=\(String(describing: type(of: error)))",
                "domain=\(nsError.domain)",
                "code=\(nsError.code)"
            )
        }
        if case .recovering = foregroundRecovery.phase {
            return
        }
        foregroundRecoveryTask = nil
    }

    private func restoreTransport(
        after recovery: HybridForegroundRecoveryCoordinator.Recovery
    ) {
        let rate = recovery.resumeRate ?? 0
        if let resumeRate = recovery.resumeRate {
            requestedRate = resumeRate
        }
        switch snapshot.route {
        case .nativeAVPlayer:
            if rate == 0 {
                engine.pause()
            } else {
                engine.play()
                engine.setRate(rate)
            }
        case .avKitProxy:
            commandProxyRate(
                rate,
                reason: "foreground-recovery"
            )
        }
    }

    private func publishForegroundRecoveryFailure(
        _ error: HybridPlaybackError
    ) {
        let failed = HybridPlaybackSnapshot(
            phase: .failed(error.localizedDescription),
            route: snapshot.route,
            currentTime: snapshot.currentTime,
            duration: snapshot.duration,
            rate: 0,
            audioSelectionRevision: snapshot.audioSelectionRevision,
            selectedAudioTrackID: snapshot.selectedAudioTrackID,
            selectedSubtitleTrackID: snapshot.selectedSubtitleTrackID,
            audioTracks: snapshot.audioTracks,
            subtitleTracks: snapshot.subtitleTracks
        )
        snapshot = failed
        eventContinuation.yield(.snapshot(failed))
    }

    private func lifecycleDiagnostics(
        _ event: String,
        _ fields: String...
    ) {
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_LIFECYCLE "
                + "session=\(diagnosticsID) "
                + "event=\(event) "
                + fields.joined(separator: " ")
        )
    }

    private func lifecycleRateField(_ rate: Float?) -> String {
        guard let rate else {
            return "paused"
        }
        return String(rate)
    }

    private func refreshMenusAndSnapshot() {
        if let controller = attachedController {
            controller.transportBarCustomMenuItems =
                previousCustomMenuItems + makeTrackMenus()
        }
        publishSnapshot()
    }

    private func nativeHLSAudioSelection() async throws -> HybridRemoteHLSAudioSelection {
        if sourceAdmission.requiresAetherHLSVODRemux {
            guard let ordinal = engine.audioTracks.firstIndex(where: { $0.id == engine.activeAudioTrackIndex }) else {
                throw HybridFingerprintAudioError.audioTrackUnavailable
            }
            let track = engine.audioTracks[ordinal]
            return HybridRemoteHLSAudioSelection(
                displayName: track.name, language: track.language, optionOrdinal: ordinal
            )
        }
        guard let item = engine.currentAVPlayer?.currentItem else {
            throw HybridFingerprintAudioError.sourceUnavailable
        }
        let expectedItem = ObjectIdentifier(item)
        let group: AVMediaSelectionGroup?
        do {
            group = try await item.asset.loadMediaSelectionGroup(
                for: .audible
            )
        } catch {
            throw HybridFingerprintAudioError.sourceUnavailable
        }
        guard !stopped else {
            throw HybridFingerprintAudioError.sessionStopped
        }
        guard engine.currentAVPlayer?.currentItem.map(ObjectIdentifier.init)
                == expectedItem else {
            throw HybridFingerprintAudioError.sessionChanged
        }
        guard let group else {
            return HybridRemoteHLSAudioSelection(
                displayName: nil,
                language: nil,
                optionOrdinal: nil
            )
        }
        let selected = item.currentMediaSelection.selectedMediaOption(
            in: group
        )
        let ordinal = selected.flatMap { selected in
            group.options.firstIndex { $0 === selected }
        }
        let selectionSignature = nativeAudibleSelectionSignature(
            item: item,
            group: group
        )
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_AUDIO_SELECTION "
                + "session=\(diagnosticsID) "
                + "event=fingerprint-selection-bound "
                + "item=\(expectedItem) "
                + "selection=\(selectionSignature)"
        )
        return HybridRemoteHLSAudioSelection(
            displayName: selected?.displayName,
            language: selected?.extendedLanguageTag,
            optionOrdinal: ordinal
        )
    }

    private func nativePlayerItemIdentity() -> String {
        engine.currentAVPlayer?.currentItem
            .map { String(describing: ObjectIdentifier($0)) } ?? "nil"
    }

    private func nativeAudibleSelectionSignature(
        item: AVPlayerItem,
        group: AVMediaSelectionGroup?
    ) -> String {
        guard let group else {
            return "none"
        }
        guard let selected = item.currentMediaSelection.selectedMediaOption(
            in: group
        ) else {
            return "unselected"
        }
        let ordinal = group.options.firstIndex { $0 === selected }
        let displayName = selected.displayName
            .replacingOccurrences(of: " ", with: "_")
        let language = selected.extendedLanguageTag ?? "nil"
        return "ordinal:\(ordinal.map(String.init) ?? "nil"),name:\(displayName),language:\(language)"
    }

    private func makeTrackMenus() -> [UIMenuElement] {
        var menus: [UIMenuElement] = []
        if !engine.audioTracks.isEmpty {
            let actions = engine.audioTracks.map { track in
                UIAction(
                    title: track.name,
                    state: track.id == engine.activeAudioTrackIndex
                        ? .on
                        : .off
                ) { [weak self] _ in
                    Task { @MainActor in
                        self?.selectAudioTrack(id: track.id)
                    }
                }
            }
            menus.append(
                UIMenu(
                    title: "Audio",
                    identifier: UIMenu.Identifier(
                        "com.qoli.SyncnextHybrid.audio"
                    ),
                    options: .singleSelection,
                    children: actions
                )
            )
        }

        if !engine.subtitleTracks.isEmpty {
            var actions: [UIAction] = [
                UIAction(
                    title: "Off",
                    state: engine.activeSubtitleTrackIndex == nil
                        ? .on
                        : .off
                ) { [weak self] _ in
                    Task { @MainActor in
                        self?.selectSubtitleTrack(id: nil)
                    }
                },
            ]
            actions.append(
                contentsOf: engine.subtitleTracks.map { track in
                    UIAction(
                        title: track.name,
                        state: track.id
                            == engine.activeSubtitleTrackIndex
                            ? .on
                            : .off
                    ) { [weak self] _ in
                        Task { @MainActor in
                            self?.selectSubtitleTrack(id: track.id)
                        }
                    }
                }
            )
            menus.append(
                UIMenu(
                    title: "Subtitles",
                    identifier: UIMenu.Identifier(
                        "com.qoli.SyncnextHybrid.subtitles"
                    ),
                    options: .singleSelection,
                    children: actions
                )
            )
        }
        return menus
    }

    private func publishSnapshot() {
        guard !stopped else {
            return
        }
        let route: HybridPlaybackRoute
        if let proxyContext,
           avPlayer === proxyContext.player {
            route = .avKitProxy
        } else {
            route = .nativeAVPlayer
        }
        let updated = Self.makeSnapshot(
            engine: engine,
            route: route,
            proxyState: proxyContext?.timeline.state,
            sourceAdmission: sourceAdmission,
            nativeRate: requestedRate,
            audioSelectionRevision: audioSelectionRevision
        )
        guard updated != snapshot else {
            return
        }
        snapshot = updated
        eventContinuation.yield(.snapshot(updated))
    }

    private static func makeSnapshot(
        engine: AetherEngine,
        route: HybridPlaybackRoute,
        proxyState: HybridHLSTimelineState?,
        sourceAdmission: HybridRemoteSourceAdmission,
        nativeRate: Float,
        audioSelectionRevision: UInt64
    ) -> HybridPlaybackSnapshot {
        let phase: HybridPlaybackPhase
        let currentTime: Double
        let duration: Double
        let rate: Float
        switch route {
        case .nativeAVPlayer:
            phase = mapPhase(engine.playbackPhase)
            currentTime = engine.currentTime
            duration = HybridNativeSnapshotDurationPolicy.duration(
                admission: sourceAdmission,
                engineDuration: engine.duration
            )
            rate = nativeRate
        case .avKitProxy:
            guard let proxyState else {
                preconditionFailure(
                    "AVKit Proxy snapshot requires a Proxy Server state"
                )
            }
            phase = proxyState.phase
            currentTime = proxyState.currentTime
            duration = proxyState.duration
            rate = proxyState.rate
        }
        return HybridPlaybackSnapshot(
            phase: phase,
            route: route,
            currentTime: currentTime,
            duration: duration,
            rate: rate,
            audioSelectionRevision: audioSelectionRevision,
            selectedAudioTrackID: engine.activeAudioTrackIndex,
            selectedSubtitleTrackID: engine.activeSubtitleTrackIndex,
            audioTracks: mapTracks(engine.audioTracks, kind: .audio),
            subtitleTracks: mapTracks(
                engine.subtitleTracks,
                kind: .subtitle
            )
        )
    }

    private static func mapPhase(
        _ phase: PlaybackPhase
    ) -> HybridPlaybackPhase {
        switch phase {
        case .idle:
            .idle
        case .loading:
            .loading
        case .playing:
            .playing
        case .paused:
            .paused
        case .seeking:
            .seeking
        case .rebuffering:
            .rebuffering
        case .stalled:
            .stalled
        case .ended:
            .ended
        case .error(let message):
            .failed(message)
        }
    }

    private static func mapTracks(
        _ tracks: [TrackInfo],
        kind: HybridMediaTrack.Kind
    ) -> [HybridMediaTrack] {
        tracks.map {
            HybridMediaTrack(
                id: $0.id,
                kind: kind,
                name: $0.name,
                language: $0.language,
                codec: $0.codec,
                channelCount: $0.channels,
                isDefault: $0.isDefault,
                isForced: $0.isForced,
                isHearingImpaired: $0.isHearingImpaired,
                isCommentary: $0.isCommentary
            )
        }
    }

}
#endif
