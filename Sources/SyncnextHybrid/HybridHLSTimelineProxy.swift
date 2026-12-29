import Foundation

enum HybridHLSProxySupplyPhase: Equatable {
    case flowing
    case waiting
    case ended
    case failed(String)
}

struct HybridHLSProxyMaterial: Equatable {
    let phase: HybridHLSProxySupplyPhase
    let bufferedThrough: Double
    var renderedPlaybackTime: Double?
}

enum HybridHLSProxyMaterialPolicy {
    static func bufferedThrough(
        bufferedPosition: Double,
        renderedPlaybackTime: Double
    ) -> Double {
        guard bufferedPosition.isFinite,
              renderedPlaybackTime.isFinite else {
            return 0
        }
        // Both bounds are on the Proxy's playback axis. Raw source PTS can
        // have an offset, such as the 600-second start of a Blu-ray stream.
        return max(bufferedPosition, renderedPlaybackTime)
    }
}

enum HybridHLSProxyPlaylist {
    static let segmentDuration: Double = 1

    static func make(duration: Double) throws -> String {
        guard duration.isFinite, duration > 0 else {
            throw HybridPlaybackError.proxyDurationUnavailable
        }
        let segmentCount = Int(ceil(duration / segmentDuration))
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:3",
            "#EXT-X-TARGETDURATION:1",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-INDEPENDENT-SEGMENTS",
        ]
        lines.reserveCapacity(7 + segmentCount * 2)
        for index in 0..<segmentCount {
            let start = Double(index) * segmentDuration
            let remaining = duration - start
            lines.append(
                String(
                    format: "#EXTINF:%.6f,",
                    min(segmentDuration, remaining)
                )
            )
            lines.append("segment-\(index).ts")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Pure release policy for Aether material entering the authoritative HLS
/// timeline. Real material at the playhead admits the bounded carrier lead.
enum HybridHLSProxyReleasePolicy {
    static func canRelease(
        segmentStart: Double,
        authoritativePlayhead: Double,
        bufferedThrough: Double,
        renderedPlaybackTime: Double? = nil,
        duration: Double,
        lead: Double
    ) -> Bool {
        // The Server advances between renderer samples. Requiring a short
        // decoder buffer to overtake that moving clock can starve AVPlayer.
        // Bound the carrier lead by BOTH clocks when the sample is older.
        var supplyPosition = authoritativePlayhead
        if bufferedThrough <= authoritativePlayhead,
           let renderedPlaybackTime, renderedPlaybackTime.isFinite,
           renderedPlaybackTime >= 0 {
            supplyPosition = min(supplyPosition, renderedPlaybackTime)
        }
        let requiredMaterial = min(segmentStart, supplyPosition)
        return (requiredMaterial < bufferedThrough
            && segmentStart < supplyPosition + lead)
            || segmentStart >= duration - 0.001
    }
}

enum HybridHLSProxyRateObservationPolicy {
    static func shouldAccept(
        rate: Float,
        clientIsWaiting: Bool,
        hasPendingNavigation: Bool,
        hasPendingClientSeek: Bool = false
    ) -> Bool {
        guard !hasPendingClientSeek else { return false }
        guard rate == 0 else {
            return true
        }
        return !clientIsWaiting && !hasPendingNavigation
    }
}

struct HybridHLSTimelineState: Equatable {
    let phase: HybridPlaybackPhase
    let currentTime: Double
    let duration: Double
    let rate: Float
    let seekGeneration: UInt64
    let resolvedSegmentIndices: [Int]
    let awaitingResumedLanding: Bool
}

/// A sample is eligible only while the client and the presentation timebase
/// are both running. It never substitutes AVPlayer's time for the Server's.
struct HybridProxyRunningClocks {
    let client: Double
    let presentation: Double

    // A new HLS seek itself costs about a quarter second of preroll on
    // Apple TV. Always align the Server, but keep a closer client running.
    var requiresClientSeek: Bool { abs(presentation - client) >= 0.25 }
}

enum HybridHLSTimelineEvent: Equatable {
    case stateChanged(HybridHLSTimelineState)
    case transportRateChanged(
        Float,
        origin: HybridHLSTransportInputOrigin
    )
    case seekRequested(generation: UInt64, target: Double)
}

enum HybridHLSTransportInputOrigin: Equatable {
    case command
    case clientObservation
}

/// The HLS Proxy Server clock. AVPlayer is a client and may submit control
/// input, but its currentTime/timeControlStatus never replace this state.
struct HybridHLSTimelineAuthority {
    private let duration: Double
    private(set) var currentTime: Double
    private(set) var rate: Float = 0
    private(set) var seekGeneration: UInt64 = 0
    private var resolvedSegmentIndices: [Int] = []
    private var pendingSeekGeneration: UInt64?
    private var seekResponseGeneration: UInt64?
    private var clientLandingGeneration: UInt64?
    private struct ResumedLanding {
        let selected: Double
        let rendered: Double
        var previous: HybridProxyRunningClocks?
    }
    private var resumedLanding: ResumedLanding?
    private var materialPhase: HybridHLSProxySupplyPhase = .flowing
    private var ready = false
    private var lastUptime: TimeInterval

    init(
        duration: Double,
        initialPosition: Double,
        uptime: TimeInterval
    ) {
        self.duration = duration
        currentTime = min(duration, max(0, initialPosition))
        lastUptime = uptime
    }

    mutating func markReady(uptime: TimeInterval) {
        advance(to: uptime)
        ready = true
    }

    mutating func setRate(
        _ newRate: Float,
        uptime: TimeInterval
    ) {
        advance(to: uptime)
        rate = max(0, newRate)
        if rate == 0 { resumedLanding?.previous = nil }
    }

    mutating func seek(
        to seconds: Double,
        resumeRate: Float? = nil,
        uptime: TimeInterval
    ) -> UInt64 {
        advance(to: uptime)
        seekGeneration &+= 1
        pendingSeekGeneration = seekGeneration
        seekResponseGeneration = nil
        clientLandingGeneration = nil
        resumedLanding = nil
        resolvedSegmentIndices.removeAll(keepingCapacity: true)
        currentTime = min(duration, max(0, seconds))
        if let resumeRate {
            rate = resumeRate
        }
        if materialPhase == .ended {
            materialPhase = .flowing
        }
        lastUptime = uptime
        return seekGeneration
    }

    @discardableResult
    mutating func acknowledgeSeekResponse(
        generation: UInt64,
        renderedTime: Double? = nil,
        origin: HybridProxyNavigation.Origin = .programmatic,
        uptime: TimeInterval
    ) -> Bool {
        guard pendingSeekGeneration == generation, seekResponseGeneration == nil else { return false }
        if let renderedTime {
            guard renderedTime.isFinite, (0...duration).contains(renderedTime) else { return false }
            switch origin {
            case .avKit:
                // The native seek already targets the selection. Keep its
                // segment window and any early cache evidence valid.
                if renderedTime != currentTime {
                    resumedLanding = ResumedLanding(selected: currentTime, rendered: renderedTime)
                }
            case .programmatic:
                // The client has not received a destination yet.
                currentTime = renderedTime
                clientLandingGeneration = nil
            }
        }
        advance(to: uptime)
        seekResponseGeneration = generation
        if clientLandingGeneration == generation {
            pendingSeekGeneration = nil
        }
        return true
    }

    /// Commit the live position once, after both sides have resumed. Using
    /// the original keyframe here would undo time already played. No new
    /// generation, rate change or renderer navigation is involved.
    mutating func alignAfterResume(
        generation: UInt64, clocks: HybridProxyRunningClocks?, uptime: TimeInterval
    ) -> Bool {
        guard generation == seekGeneration, let landing = resumedLanding else { return false }
        advance(to: uptime)
        guard phase == .playing, let clocks,
              clocks.client.isFinite, clocks.presentation.isFinite,
              clocks.client >= landing.selected, clocks.client < duration,
              clocks.presentation >= landing.rendered, clocks.presentation < duration else {
            resumedLanding?.previous = nil
            return false
        }
        resumedLanding?.previous = clocks
        guard let previous = landing.previous,
              clocks.client > previous.client,
              clocks.presentation > previous.presentation else { return false }
        currentTime = clocks.presentation
        resumedLanding = nil
        return true
    }

    /// AVPlayer can finish a seek using carrier data it already holds. This
    /// is landing evidence for the Server, not a replacement playback clock.
    @discardableResult
    mutating func recordClientSeekLanding(
        generation: UInt64,
        position: Double,
        loadedRanges: [Range<Double>],
        uptime: TimeInterval
    ) -> Bool {
        advance(to: uptime)
        guard pendingSeekGeneration == generation,
              position.isFinite,
              abs(position - currentTime)
                <= HybridHLSProxyPlaylist.segmentDuration,
              loadedRanges.contains(where: { $0.contains(position) }) else {
            return false
        }
        clientLandingGeneration = generation
        if seekResponseGeneration == generation {
            pendingSeekGeneration = nil
        }
        return true
    }

    @discardableResult
    mutating func completeSeek(
        generation: UInt64,
        uptime: TimeInterval
    ) -> Bool {
        guard generation == seekGeneration else { return false }
        currentTime = duration
        rate = 0
        pendingSeekGeneration = nil
        resumedLanding = nil
        materialPhase = .ended
        lastUptime = uptime
        return true
    }

    mutating func recordResolvedSegment(
        _ index: Int,
        requestGeneration: UInt64,
        uptime: TimeInterval
    ) -> Bool {
        advance(to: uptime)
        guard requestGeneration == seekGeneration else {
            return false
        }
        if pendingSeekGeneration != nil {
            guard seekResponseGeneration == requestGeneration else { return false }
            let segmentStart = Double(index)
                * HybridHLSProxyPlaylist.segmentDuration
            guard abs(segmentStart - currentTime)
                    <= HybridHLSProxyPlaylist.segmentDuration else {
                return false
            }
        }
        pendingSeekGeneration = nil
        resolvedSegmentIndices.removeAll { $0 == index }
        resolvedSegmentIndices.append(index)
        if resolvedSegmentIndices.count > 16 {
            resolvedSegmentIndices.removeFirst(
                resolvedSegmentIndices.count - 16
            )
        }
        return true
    }

    mutating func update(
        material: HybridHLSProxyMaterial,
        uptime: TimeInterval
    ) {
        advance(to: uptime)
        materialPhase = material.phase
        if phase != .playing { resumedLanding?.previous = nil }
        switch materialPhase {
        case .ended, .failed:
            resumedLanding = nil
            if case .failed = materialPhase, pendingSeekGeneration != nil {
                pendingSeekGeneration = nil
                rate = 0
            }
        case .flowing, .waiting:
            break
        }
    }

    mutating func snapshot(
        uptime: TimeInterval
    ) -> HybridHLSTimelineState {
        advance(to: uptime)
        return HybridHLSTimelineState(
            phase: phase,
            currentTime: currentTime,
            duration: duration,
            rate: rate,
            seekGeneration: seekGeneration,
            resolvedSegmentIndices: resolvedSegmentIndices,
            awaitingResumedLanding: resumedLanding != nil
        )
    }

    private var phase: HybridPlaybackPhase {
        guard ready else {
            return .loading
        }
        if case .failed(let message) = materialPhase {
            return .failed(message)
        }
        if pendingSeekGeneration != nil {
            return rate == 0 ? .paused : .waitingToPlay
        }
        switch materialPhase {
        case .failed:
            preconditionFailure("handled above")
        case .ended:
            return .ended
        case .waiting:
            return rate == 0 ? .paused : .waitingToPlay
        case .flowing:
            return rate == 0 ? .paused : .playing
        }
    }

    private mutating func advance(to uptime: TimeInterval) {
        defer { lastUptime = uptime }
        guard uptime >= lastUptime,
              phase == .playing else {
            return
        }
        currentTime = min(
            duration,
            currentTime + (uptime - lastUptime) * Double(rate)
        )
        if currentTime >= duration {
            materialPhase = .ended
            rate = 0
            resumedLanding = nil
        }
    }
}

/// Produces a continuous MPEG-TS epoch from the tiny bundled fixture.
///
/// HLS seeks are resolved against media timestamps, not only EXTINF values.
/// Re-serving byte-identical one-second segments leaves every segment around
/// PTS 1.4s, so AVPlayer cannot land on a distant playlist position. Shift
/// timestamp-bearing fields and continuity counters by the requested segment
/// index while keeping the encoded H.264/AAC payload untouched.
enum HybridMPEGTSProxySegment {
    private static let packetSize = 188
    private static let timestampModulo: UInt64 = 1 << 33
    private static let ticksPerSegment: UInt64 = 90_000

    static func shifted(_ source: Data, segmentIndex: Int) -> Data? {
        guard segmentIndex >= 0,
              !source.isEmpty,
              source.count.isMultiple(of: packetSize) else {
            return nil
        }
        var bytes = Array(source)
        var payloadPacketCounts = [UInt16: Int]()
        for packetStart in stride(
            from: 0,
            to: bytes.count,
            by: packetSize
        ) {
            guard bytes[packetStart] == 0x47 else {
                return nil
            }
            let control = (bytes[packetStart + 3] >> 4) & 0x03
            guard control != 0 else {
                return nil
            }
            if control == 1 || control == 3 {
                let pid = packetPID(bytes, at: packetStart)
                payloadPacketCounts[pid, default: 0] += 1
            }
        }

        let timestampOffset = (
            UInt64(segmentIndex) * ticksPerSegment
        ) % timestampModulo
        for packetStart in stride(
            from: 0,
            to: bytes.count,
            by: packetSize
        ) {
            let control = (bytes[packetStart + 3] >> 4) & 0x03
            let hasAdaptation = control == 2 || control == 3
            let hasPayload = control == 1 || control == 3
            let pid = packetPID(bytes, at: packetStart)
            if hasPayload, let count = payloadPacketCounts[pid] {
                let original = Int(bytes[packetStart + 3] & 0x0f)
                let shifted = (
                    original + segmentIndex * count
                ) & 0x0f
                bytes[packetStart + 3] =
                    (bytes[packetStart + 3] & 0xf0) | UInt8(shifted)
            }

            var payloadStart = packetStart + 4
            if hasAdaptation {
                let adaptationLength = Int(bytes[packetStart + 4])
                guard packetStart + 5 + adaptationLength
                        <= packetStart + packetSize else {
                    return nil
                }
                if adaptationLength >= 7,
                   bytes[packetStart + 5] & 0x10 != 0 {
                    shiftPCR(
                        &bytes,
                        at: packetStart + 6,
                        by: timestampOffset
                    )
                }
                payloadStart = packetStart + 5 + adaptationLength
            }
            guard hasPayload,
                  bytes[packetStart + 1] & 0x40 != 0,
                  payloadStart + 14 <= packetStart + packetSize,
                  bytes[payloadStart] == 0,
                  bytes[payloadStart + 1] == 0,
                  bytes[payloadStart + 2] == 1 else {
                continue
            }
            let timestampFlags = (bytes[payloadStart + 7] >> 6) & 0x03
            if timestampFlags == 2 || timestampFlags == 3 {
                shiftPESStamp(
                    &bytes,
                    at: payloadStart + 9,
                    by: timestampOffset
                )
            }
            if timestampFlags == 3 {
                shiftPESStamp(
                    &bytes,
                    at: payloadStart + 14,
                    by: timestampOffset
                )
            }
        }
        return Data(bytes)
    }

    private static func packetPID(
        _ bytes: [UInt8],
        at packetStart: Int
    ) -> UInt16 {
        (UInt16(bytes[packetStart + 1] & 0x1f) << 8)
            | UInt16(bytes[packetStart + 2])
    }

    private static func shiftPCR(
        _ bytes: inout [UInt8],
        at offset: Int,
        by timestampOffset: UInt64
    ) {
        let base =
            (UInt64(bytes[offset]) << 25)
            | (UInt64(bytes[offset + 1]) << 17)
            | (UInt64(bytes[offset + 2]) << 9)
            | (UInt64(bytes[offset + 3]) << 1)
            | UInt64(bytes[offset + 4] >> 7)
        let shifted = (base + timestampOffset) % timestampModulo
        bytes[offset] = UInt8(truncatingIfNeeded: shifted >> 25)
        bytes[offset + 1] = UInt8(truncatingIfNeeded: shifted >> 17)
        bytes[offset + 2] = UInt8(truncatingIfNeeded: shifted >> 9)
        bytes[offset + 3] = UInt8(truncatingIfNeeded: shifted >> 1)
        bytes[offset + 4] =
            UInt8(truncatingIfNeeded: (shifted & 1) << 7)
            | (bytes[offset + 4] & 0x7f)
    }

    private static func shiftPESStamp(
        _ bytes: inout [UInt8],
        at offset: Int,
        by timestampOffset: UInt64
    ) {
        let value =
            (UInt64((bytes[offset] >> 1) & 0x07) << 30)
            | (UInt64(bytes[offset + 1]) << 22)
            | (UInt64((bytes[offset + 2] >> 1) & 0x7f) << 15)
            | (UInt64(bytes[offset + 3]) << 7)
            | UInt64((bytes[offset + 4] >> 1) & 0x7f)
        let shifted = (value + timestampOffset) % timestampModulo
        let prefix = bytes[offset] & 0xf0
        bytes[offset] = prefix
            | UInt8(truncatingIfNeeded: ((shifted >> 30) & 0x07) << 1)
            | 1
        bytes[offset + 1] = UInt8(truncatingIfNeeded: shifted >> 22)
        bytes[offset + 2] =
            UInt8(truncatingIfNeeded: ((shifted >> 15) & 0x7f) << 1)
            | 1
        bytes[offset + 3] = UInt8(truncatingIfNeeded: shifted >> 7)
        bytes[offset + 4] =
            UInt8(truncatingIfNeeded: (shifted & 0x7f) << 1)
            | 1
    }
}

#if os(tvOS)
import AVFoundation
import CryptoKit
import Darwin

@MainActor
final class HybridHLSTimelineProxy {
    let player: AVPlayer

    private let server: HybridHLSProxyServer
    private var stateTimer: Timer?
    private var eventHandler: (@MainActor (HybridHLSTimelineEvent) -> Void)?
    private var lastEmittedState: HybridHLSTimelineState?
    private var seekFailed = false

    init(
        duration: Double,
        initialPosition: Double,
        initialBufferedThrough: Double
    ) async throws {
        guard let segmentURL = Bundle.module.url(
            forResource: "black-proxy",
            withExtension: "ts"
        ), let segmentData = try? Data(contentsOf: segmentURL) else {
            throw HybridPlaybackError.proxyAssetUnavailable
        }
        let digest = SHA256.hash(data: segmentData)
            .map { String(format: "%02x", $0) }
            .joined()
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_PROXY_ASSET "
                + "name=black-proxy.ts sha256=\(digest)"
        )
        guard HybridMPEGTSProxySegment.shifted(
            segmentData,
            segmentIndex: 0
        ) != nil else {
            throw HybridPlaybackError.proxyAssetInvalid
        }

        let playlist = try HybridHLSProxyPlaylist.make(
            duration: duration
        )
        let server = HybridHLSProxyServer(
            playlist: Data(playlist.utf8),
            segment: segmentData,
            duration: duration,
            initialPlayhead: initialPosition,
            initialBufferedThrough: max(
                initialBufferedThrough,
                // AVPlayer inspects more than one MPEG-TS epoch before it
                // declares an HLS item ready. This bounded bootstrap is
                // Proxy metadata, not an Aether buffer claim; subsequent
                // segment release is governed by Aether material.
                initialPosition + 3
            )
        )
        do {
            try server.start()
        } catch {
            throw HybridPlaybackError.proxyServerUnavailable(
                String(describing: error)
            )
        }
        self.server = server

        let asset = AVURLAsset(url: server.playlistURL)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 3
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = true
        self.player = player

        let deadline = ProcessInfo.processInfo.systemUptime + 8
        while item.status == .unknown,
              ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        guard item.status == .readyToPlay else {
            HybridDiagnosticEmitter.emit(
                "SYNCNEXT_HYBRID_PROXY_HLS_START_FAILED "
                    + "status=\(item.status.rawValue) "
                    + "error=\(String(describing: item.error))"
            )
            server.stop()
            throw HybridPlaybackError.proxyAssetInvalid
        }
        server.markTimelineReady()

        let videoTracks = item.tracks.filter {
            $0.assetTrack?.mediaType == .video
        }
        guard !videoTracks.isEmpty else {
            server.stop()
            throw HybridPlaybackError.proxyAssetInvalid
        }
        for track in videoTracks {
            track.isEnabled = false
        }
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_PROXY_HLS "
                + "url=\(server.playlistURL.absoluteString) "
                + "duration=\(duration) "
                + "segments=\(Int(ceil(duration)))"
        )
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_PROXY_VIDEO_TRACK "
                + "count=\(videoTracks.count) "
                + "enabled=\(videoTracks.contains { $0.isEnabled })"
        )

        stateTimer = Timer.scheduledTimer(
            withTimeInterval: 0.25,
            repeats: true
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.emitStateIfChanged()
            }
        }
    }

    func update(material: HybridHLSProxyMaterial) {
        // A pause notification after an unsuccessful seek carries no
        // evidence that the renderer reached the requested position.
        guard !seekFailed else { return }
        server.update(material: material)
        emitStateIfChanged()
    }

    func failSeek(generation: UInt64, message: String) {
        guard generation == state.seekGeneration else { return }
        seekFailed = true
        server.update(material: HybridHLSProxyMaterial(phase: .failed(message), bufferedThrough: 0))
        emitStateIfChanged()
    }

    func setEventHandler(
        _ handler: @escaping @MainActor (
            HybridHLSTimelineEvent
        ) -> Void
    ) {
        eventHandler = handler
        emitStateIfChanged(force: true)
    }

    var state: HybridHLSTimelineState {
        server.timelineState()
    }

    func commandRate(_ rate: Float) {
        setRate(rate, origin: .command)
    }

    func acceptClientRate(_ rate: Float) {
        setRate(rate, origin: .clientObservation)
    }

    private func setRate(
        _ rate: Float,
        origin: HybridHLSTransportInputOrigin
    ) {
        let previousRate = server.timelineState().rate
        server.setTimelineRate(rate)
        guard abs(previousRate - rate) > 0.0001 else {
            return
        }
        eventHandler?(.transportRateChanged(rate, origin: origin))
        emitStateIfChanged()
    }

    /// Reserves the HLS demand window. For an ordinary position the renderer
    /// can refine it once, before the client receives its destination.
    @discardableResult
    func prepareSeek(
        to seconds: Double,
        resumeRate: Float? = nil,
        emitsSeekRequest: Bool = true
    ) -> UInt64 {
        let target = min(state.duration, max(0, seconds))
        let generation = server.seekTimeline(to: target, resumeRate: resumeRate)
        seekFailed = false
        server.updatePlayhead(target)
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_PROXY_DEMAND "
                + "event=seek-prepared generation=\(generation) "
                + "target=\(target)"
        )
        if emitsSeekRequest {
            eventHandler?(
                .seekRequested(generation: generation, target: target)
            )
        }
        emitStateIfChanged()
        return generation
    }

    /// Allows destination material to leave the Server only when Aether
    /// answers the same operation. The authoritative clock stays waiting
    /// until the Server has HTTP or verified cached-client landing evidence.
    @discardableResult
    func acknowledgeSeekResponse(
        generation: UInt64, renderedTime: Double?, origin: HybridProxyNavigation.Origin
    ) -> Bool {
        let acknowledged = server.acknowledgeSeekResponse(
            generation: generation, renderedTime: renderedTime, origin: origin
        )
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_PROXY_DEMAND "
                + "event=seek-response generation=\(generation) "
                + "acknowledged=\(acknowledged)"
        )
        emitStateIfChanged()
        return acknowledged
    }

    func alignAfterResume(generation: UInt64, clocks: HybridProxyRunningClocks?) -> Bool {
        // Called on a state tick. Do not reenter the state handler.
        server.alignAfterResume(generation: generation, clocks: clocks)
    }

    @discardableResult
    func recordClientSeekLanding(generation: UInt64) -> Bool {
        let position = player.currentTime().seconds
        let ranges = player.currentItem?.loadedTimeRanges.compactMap {
            value -> Range<Double>? in
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = CMTimeRangeGetEnd(range).seconds
            guard start.isFinite, end.isFinite, start < end else { return nil }
            return start..<end
        } ?? []
        let accepted = server.recordClientSeekLanding(
            generation: generation,
            position: position,
            loadedRanges: ranges
        )
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_PROXY_DEMAND "
                + "event=client-landing generation=\(generation) "
                + "accepted=\(accepted) position=\(position) "
                + "loadedRanges=\(ranges)"
        )
        emitStateIfChanged()
        return accepted
    }

    @discardableResult
    func completeSeek(generation: UInt64) -> Bool {
        let completed = server.completeSeek(generation: generation)
        emitStateIfChanged()
        return completed
    }

    private func emitStateIfChanged(force: Bool = false) {
        let state = server.timelineState()
        server.updatePlayhead(state.currentTime)
        guard force || state != lastEmittedState else {
            return
        }
        lastEmittedState = state
        eventHandler?(.stateChanged(state))
    }

    func stop() {
        stateTimer?.invalidate()
        stateTimer = nil
        server.stop()
    }

    deinit {
        server.stop()
    }
}

private final class HybridHLSProxySupply: @unchecked Sendable {
    enum Result {
        case data(Data)
        case failed(String)
        case stopped
    }

    private let condition = NSCondition()
    private let segment: Data
    private let duration: Double
    private let lead: Double = 3
    private var playhead: Double
    private var bufferedThrough: Double
    private var renderedPlaybackTime: Double?
    private var phase: HybridHLSProxySupplyPhase = .flowing
    private var pendingSeekGeneration: UInt64?
    private var stopped = false

    init(
        segment: Data,
        duration: Double,
        initialPlayhead: Double,
        initialBufferedThrough: Double
    ) {
        self.segment = segment
        self.duration = duration
        playhead = max(0, initialPlayhead)
        bufferedThrough = max(0, initialBufferedThrough)
    }

    func update(material: HybridHLSProxyMaterial) {
        condition.lock()
        phase = material.phase
        // The failed ticket will not acknowledge. Wake blocked GETs so they
        // can return the error instead of waiting for a different navigation.
        if case .failed = phase { pendingSeekGeneration = nil }
        bufferedThrough = max(0, material.bufferedThrough)
        renderedPlaybackTime = material.renderedPlaybackTime
        condition.broadcast()
        condition.unlock()
    }

    func updatePlayhead(_ value: Double) {
        guard value.isFinite else {
            return
        }
        condition.lock()
        playhead = max(0, value)
        condition.broadcast()
        condition.unlock()
    }

    func beginSeek(generation: UInt64) {
        condition.lock()
        pendingSeekGeneration = generation
        renderedPlaybackTime = nil
        condition.broadcast()
        condition.unlock()
    }

    func acknowledgeSeekResponse(generation: UInt64, renderedTime: Double?) -> Bool {
        condition.lock()
        guard pendingSeekGeneration == generation else {
            condition.unlock()
            return false
        }
        if let renderedTime { playhead = renderedTime }
        pendingSeekGeneration = nil
        condition.broadcast()
        condition.unlock()
        return true
    }

    func stop() {
        condition.lock()
        stopped = true
        condition.broadcast()
        condition.unlock()
    }

    func waitForSegment(
        at index: Int,
        requestGeneration: UInt64
    ) -> Result {
        let segmentStart = Double(index)
            * HybridHLSProxyPlaylist.segmentDuration
        var lastWaitReason: String?
        condition.lock()
        defer { condition.unlock() }
        while true {
            if stopped {
                return .stopped
            }
            if pendingSeekGeneration != nil {
                emitWaitStateIfChanged(
                    &lastWaitReason,
                    reason: "seek-response-pending",
                    index: index,
                    requestGeneration: requestGeneration,
                    segmentStart: segmentStart
                )
                condition.wait()
                continue
            }
            switch phase {
            case .failed(let message):
                return .failed(message)
            case .ended:
                return segmentResult(at: index)
            case .flowing:
                if HybridHLSProxyReleasePolicy.canRelease(
                    segmentStart: segmentStart,
                    authoritativePlayhead: playhead,
                    bufferedThrough: bufferedThrough,
                    renderedPlaybackTime: renderedPlaybackTime,
                    duration: duration,
                    lead: lead
                ) {
                    return segmentResult(at: index)
                }
                emitWaitStateIfChanged(
                    &lastWaitReason,
                    reason: "buffer-frontier-insufficient",
                    index: index,
                    requestGeneration: requestGeneration,
                    segmentStart: segmentStart
                )
            case .waiting:
                emitWaitStateIfChanged(
                    &lastWaitReason,
                    reason: "aether-material-waiting",
                    index: index,
                    requestGeneration: requestGeneration,
                    segmentStart: segmentStart
                )
            }
            condition.wait()
        }
    }

    private func emitWaitStateIfChanged(
        _ previousReason: inout String?,
        reason: String,
        index: Int,
        requestGeneration: UInt64,
        segmentStart: Double
    ) {
        guard previousReason != reason else {
            return
        }
        previousReason = reason
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_PROXY_HLS_SUPPLY "
                + "event=blocked reason=\(reason) "
                + "segment=\(index) "
                + "generation=\(requestGeneration) "
                + "segmentStart=\(segmentStart) "
                + "playhead=\(playhead) "
                + "bufferedThrough=\(bufferedThrough) "
                + "renderedPlaybackTime=\(String(describing: renderedPlaybackTime)) "
                + "phase=\(phase) "
                + "pendingSeekGeneration="
                + "\(String(describing: pendingSeekGeneration))"
        )
    }

    private func segmentResult(at index: Int) -> Result {
        guard let shifted = HybridMPEGTSProxySegment.shifted(
            segment,
            segmentIndex: index
        ) else {
            return .failed("invalid MPEG-TS proxy fixture")
        }
        return .data(shifted)
    }
}

private final class HybridHLSTimelineAuthorityStore:
    @unchecked Sendable
{
    private let lock = NSLock()
    private var authority: HybridHLSTimelineAuthority

    init(duration: Double, initialPosition: Double) {
        authority = HybridHLSTimelineAuthority(
            duration: duration,
            initialPosition: initialPosition,
            uptime: ProcessInfo.processInfo.systemUptime
        )
    }

    func markReady() {
        lock.lock()
        authority.markReady(
            uptime: ProcessInfo.processInfo.systemUptime
        )
        lock.unlock()
    }

    func setRate(_ rate: Float) {
        lock.lock()
        authority.setRate(
            rate,
            uptime: ProcessInfo.processInfo.systemUptime
        )
        lock.unlock()
    }

    func seek(to seconds: Double, resumeRate: Float?) -> UInt64 {
        lock.lock()
        let generation = authority.seek(
            to: seconds,
            resumeRate: resumeRate,
            uptime: ProcessInfo.processInfo.systemUptime
        )
        lock.unlock()
        return generation
    }

    func completeSeek(generation: UInt64) -> Bool {
        lock.lock()
        let completed = authority.completeSeek(
            generation: generation,
            uptime: ProcessInfo.processInfo.systemUptime
        )
        lock.unlock()
        return completed
    }

    func acknowledgeSeekResponse(
        generation: UInt64, renderedTime: Double?, origin: HybridProxyNavigation.Origin
    ) -> Bool {
        lock.lock()
        let accepted = authority.acknowledgeSeekResponse(
            generation: generation,
            renderedTime: renderedTime,
            origin: origin,
            uptime: ProcessInfo.processInfo.systemUptime
        )
        lock.unlock()
        return accepted
    }

    func alignAfterResume(generation: UInt64, clocks: HybridProxyRunningClocks?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return authority.alignAfterResume(
            generation: generation, clocks: clocks, uptime: ProcessInfo.processInfo.systemUptime
        )
    }

    func recordClientSeekLanding(
        generation: UInt64,
        position: Double,
        loadedRanges: [Range<Double>]
    ) -> Bool {
        lock.lock()
        let accepted = authority.recordClientSeekLanding(
            generation: generation,
            position: position,
            loadedRanges: loadedRanges,
            uptime: ProcessInfo.processInfo.systemUptime
        )
        lock.unlock()
        return accepted
    }

    func update(material: HybridHLSProxyMaterial) {
        lock.lock()
        authority.update(
            material: material,
            uptime: ProcessInfo.processInfo.systemUptime
        )
        lock.unlock()
    }

    func recordResolvedSegment(
        _ index: Int,
        requestGeneration: UInt64
    ) -> Bool {
        lock.lock()
        let accepted = authority.recordResolvedSegment(
            index,
            requestGeneration: requestGeneration,
            uptime: ProcessInfo.processInfo.systemUptime
        )
        lock.unlock()
        return accepted
    }

    func snapshot() -> HybridHLSTimelineState {
        lock.lock()
        let state = authority.snapshot(
            uptime: ProcessInfo.processInfo.systemUptime
        )
        lock.unlock()
        return state
    }
}

private final class HybridHLSProxyServer: @unchecked Sendable {
    private let playlist: Data
    private let supply: HybridHLSProxySupply
    private let authority: HybridHLSTimelineAuthorityStore
    private let segmentCount: Int
    private let stateLock = NSLock()
    private let acceptQueue = DispatchQueue(
        label: "com.qoli.syncnexthybrid.hls-proxy.accept",
        qos: .userInitiated
    )
    private let workQueue = DispatchQueue(
        label: "com.qoli.syncnexthybrid.hls-proxy.work",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private var listenFD: Int32 = -1
    private var clientFDs = Set<Int32>()
    private var port: UInt16 = 0
    private var stopping = false

    var playlistURL: URL {
        URL(string: "http://127.0.0.1:\(port)/timeline.m3u8")!
    }

    init(
        playlist: Data,
        segment: Data,
        duration: Double,
        initialPlayhead: Double,
        initialBufferedThrough: Double
    ) {
        self.playlist = playlist
        segmentCount = Int(ceil(duration))
        supply = HybridHLSProxySupply(
            segment: segment,
            duration: duration,
            initialPlayhead: initialPlayhead,
            initialBufferedThrough: initialBufferedThrough
        )
        authority = HybridHLSTimelineAuthorityStore(
            duration: duration,
            initialPosition: initialPlayhead
        )
    }

    func start() throws {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else {
            throw HybridHLSProxyServerError.socket(errno)
        }
        var enabled: Int32 = 1
        _ = setsockopt(
            fd,
            SOL_SOCKET,
            SO_REUSEADDR,
            &enabled,
            socklen_t(MemoryLayout<Int32>.size)
        )
        _ = setsockopt(
            fd,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &enabled,
            socklen_t(MemoryLayout<Int32>.size)
        )
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let didBind = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(
                to: sockaddr.self,
                capacity: 1
            ) {
                Darwin.bind(
                    fd,
                    $0,
                    socklen_t(MemoryLayout<sockaddr_in>.size)
                )
            }
        }
        guard didBind == 0 else {
            let code = errno
            close(fd)
            throw HybridHLSProxyServerError.bind(code)
        }
        guard listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            throw HybridHLSProxyServerError.listen(code)
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let didResolve = withUnsafeMutablePointer(to: &actual) {
            pointer in
            pointer.withMemoryRebound(
                to: sockaddr.self,
                capacity: 1
            ) {
                getsockname(fd, $0, &length)
            }
        }
        guard didResolve == 0 else {
            let code = errno
            close(fd)
            throw HybridHLSProxyServerError.getsockname(code)
        }
        stateLock.lock()
        listenFD = fd
        port = UInt16(bigEndian: actual.sin_port)
        stopping = false
        stateLock.unlock()
        acceptQueue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    func update(material: HybridHLSProxyMaterial) {
        supply.update(material: material)
        authority.update(material: material)
    }

    func markTimelineReady() {
        authority.markReady()
    }

    func setTimelineRate(_ rate: Float) {
        authority.setRate(rate)
    }

    func seekTimeline(to seconds: Double, resumeRate: Float?) -> UInt64 {
        let generation = authority.seek(to: seconds, resumeRate: resumeRate)
        supply.beginSeek(generation: generation)
        return generation
    }

    func acknowledgeSeekResponse(
        generation: UInt64, renderedTime: Double?, origin: HybridProxyNavigation.Origin
    ) -> Bool {
        // Commit the clock first. Releasing the condition wakes segment
        // workers immediately, and they must see the same landed playhead.
        guard authority.acknowledgeSeekResponse(
            generation: generation, renderedTime: renderedTime, origin: origin
        ) else {
            return false
        }
        return supply.acknowledgeSeekResponse(
            generation: generation, renderedTime: origin == .programmatic ? renderedTime : nil
        )
    }

    func alignAfterResume(generation: UInt64, clocks: HybridProxyRunningClocks?) -> Bool {
        guard authority.alignAfterResume(generation: generation, clocks: clocks),
              let clocks else { return false }
        supply.updatePlayhead(clocks.presentation)
        return true
    }

    func recordClientSeekLanding(
        generation: UInt64,
        position: Double,
        loadedRanges: [Range<Double>]
    ) -> Bool {
        authority.recordClientSeekLanding(
            generation: generation,
            position: position,
            loadedRanges: loadedRanges
        )
    }

    func completeSeek(generation: UInt64) -> Bool {
        guard authority.completeSeek(generation: generation) else {
            return false
        }
        supply.update(
            material: HybridHLSProxyMaterial(
                phase: .ended,
                bufferedThrough: authority.snapshot().duration
            )
        )
        return true
    }

    func timelineState() -> HybridHLSTimelineState {
        authority.snapshot()
    }

    func recordResolvedSegment(
        _ index: Int,
        requestGeneration: UInt64
    ) -> Bool {
        authority.recordResolvedSegment(
            index,
            requestGeneration: requestGeneration
        )
    }

    func updatePlayhead(_ value: Double) {
        supply.updatePlayhead(value)
    }

    func stop() {
        stateLock.lock()
        guard !stopping else {
            stateLock.unlock()
            return
        }
        stopping = true
        let listener = listenFD
        listenFD = -1
        let clients = clientFDs
        clientFDs.removeAll()
        stateLock.unlock()
        supply.stop()
        if listener >= 0 {
            shutdown(listener, SHUT_RDWR)
            close(listener)
        }
        for client in clients {
            shutdown(client, SHUT_RDWR)
        }
    }

    private func acceptLoop() {
        while true {
            stateLock.lock()
            let listener = listenFD
            let shouldStop = stopping
            stateLock.unlock()
            guard !shouldStop, listener >= 0 else {
                return
            }
            let client = accept(listener, nil, nil)
            guard client >= 0 else {
                if errno == EBADF || errno == EINVAL {
                    return
                }
                continue
            }
            var enabled: Int32 = 1
            _ = setsockopt(
                client,
                SOL_SOCKET,
                SO_NOSIGPIPE,
                &enabled,
                socklen_t(MemoryLayout<Int32>.size)
            )
            stateLock.lock()
            clientFDs.insert(client)
            stateLock.unlock()
            workQueue.async { [weak self] in
                self?.handle(client)
            }
        }
    }

    private func handle(_ client: Int32) {
        defer {
            stateLock.lock()
            clientFDs.remove(client)
            stateLock.unlock()
            close(client)
        }
        guard let target = readTarget(client) else {
            return
        }
        if target == "/timeline.m3u8" {
            sendResponse(
                client,
                status: "200 OK",
                contentType: "application/vnd.apple.mpegurl",
                body: playlist
            )
            return
        }
        guard let index = Self.segmentIndex(from: target),
              index >= 0, index < segmentCount else {
            sendResponse(
                client,
                status: "404 Not Found",
                contentType: "text/plain",
                body: Data("not found".utf8)
            )
            return
        }
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_PROXY_HLS_REQUEST "
                + "event=received segment=\(index)"
        )
        let requestGeneration = authority.snapshot().seekGeneration
        let waitStarted = ProcessInfo.processInfo.systemUptime
        let result = supply.waitForSegment(
            at: index,
            requestGeneration: requestGeneration
        )
        let waited = ProcessInfo.processInfo.systemUptime - waitStarted
        let outcome: String
        switch result {
        case .data:
            outcome = "released"
        case .failed:
            outcome = "failed"
        case .stopped:
            outcome = "stopped"
        }
        let isAuthoritativeResolution: Bool
        if case .data = result {
            isAuthoritativeResolution = recordResolvedSegment(
                index,
                requestGeneration: requestGeneration
            )
        } else {
            isAuthoritativeResolution = false
        }
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_PROXY_HLS_REQUEST "
                + "event=resolved segment=\(index) "
                + "generation=\(requestGeneration) "
                + "authoritative=\(isAuthoritativeResolution) "
                + "outcome=\(outcome) "
                + "waited=\(String(format: "%.3f", waited))"
        )
        switch result {
        case .data(let data):
            sendResponse(
                client,
                status: "200 OK",
                contentType: "video/mp2t",
                body: data
            )
        case .failed(let message):
            sendResponse(
                client,
                status: "500 Internal Server Error",
                contentType: "text/plain",
                body: Data(message.utf8)
            )
        case .stopped:
            return
        }
    }

    private func readTarget(_ client: Int32) -> String? {
        var bytes = [UInt8](repeating: 0, count: 8192)
        let count = recv(client, &bytes, bytes.count, 0)
        guard count > 0,
              let request = String(
                bytes: bytes.prefix(count),
                encoding: .utf8
              ),
              let line = request.components(
                separatedBy: "\r\n"
              ).first else {
            return nil
        }
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else {
            return nil
        }
        return String(parts[1]).split(separator: "?").first.map(String.init)
    }

    private func sendResponse(
        _ client: Int32,
        status: String,
        contentType: String,
        body: Data
    ) {
        let header = Data(
            (
                "HTTP/1.1 \(status)\r\n"
                    + "Content-Type: \(contentType)\r\n"
                    + "Content-Length: \(body.count)\r\n"
                    + "Cache-Control: no-store\r\n"
                    + "Connection: close\r\n\r\n"
            ).utf8
        )
        guard sendAll(header, to: client) else {
            return
        }
        _ = sendAll(body, to: client)
    }

    private func sendAll(_ data: Data, to client: Int32) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else {
                return true
            }
            var sent = 0
            while sent < raw.count {
                let count = Darwin.send(
                    client,
                    base.advanced(by: sent),
                    raw.count - sent,
                    0
                )
                if count > 0 {
                    sent += count
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    private static func segmentIndex(from path: String) -> Int? {
        guard path.hasPrefix("/segment-"), path.hasSuffix(".ts") else {
            return nil
        }
        return Int(path.dropFirst(9).dropLast(3))
    }
}

private enum HybridHLSProxyServerError: Error {
    case socket(Int32)
    case bind(Int32)
    case listen(Int32)
    case getsockname(Int32)
}
#endif
