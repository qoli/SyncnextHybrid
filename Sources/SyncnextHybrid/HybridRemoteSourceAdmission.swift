import AetherEngine
import CryptoKit
import Foundation

/// Content-backed route admission owned by SyncnextHybrid.
///
/// URL suffix and response MIME are never sufficient HLS evidence. A valid
/// media playlist, or a valid master whose selected variant resolves to one,
/// admits Aether's native remote-HLS path. Every inconclusive result preserves
/// the caller-approved fallback to AetherEngine's normal source decision.
enum HybridRemoteSourceAdmission: Equatable {
    enum AetherDefaultReason: Equatable {
        case nonHTTPSource
        case confirmedNonHLS
        case confirmedFiniteEBML
        case requestFailed
        case invalidHTTPResponse
        case httpStatus(Int)
        case responseTooLarge
        case invalidPlaylist
        case variantUnavailable
    }

    case hlsVOD
    case hlsVODRepairedManifest(HybridHLSManifestRepair)
    /// A single-variant finite HLS VOD whose master advertises only PQ video
    /// and owns no rendition, key, steering, or timeline contract. AVPlayer
    /// rejects the master on an SDR display route, while the validated media
    /// playlist remains a truthful PQ source and is directly playable.
    case hlsVODPQOnlyMaster(
        mediaPlaylistURL: URL,
        duration: Double
    )
    /// Finite MPEG-TS HLS whose PMT contains positive HEVC evidence.
    /// AetherEngine owns the seekable TS -> fMP4 path.
    case hlsVODHEVCMPEGTS(
        duration: Double,
        evidence: MPEGTransportStreamCodecProbe.HEVCEvidence
    )
    case hlsLive
    case aetherDefault(AetherDefaultReason)

    var isConfirmedHLS: Bool {
        switch self {
        case .hlsVOD, .hlsVODRepairedManifest, .hlsVODPQOnlyMaster,
             .hlsVODHEVCMPEGTS, .hlsLive:
            true
        case .aetherDefault:
            false
        }
    }

    var isLiveHLS: Bool {
        self == .hlsLive
    }

    var requiresAetherHLSVODRemux: Bool {
        if case .hlsVODHEVCMPEGTS = self {
            return true
        }
        return false
    }

    var avKitProxyDuration: Double? {
        guard case .hlsVODHEVCMPEGTS(let duration, _) = self else {
            return nil
        }
        return duration
    }

    var nativeSnapshotDuration: Double? {
        guard case .hlsVODPQOnlyMaster(_, let duration) = self else {
            return nil
        }
        return duration
    }

    var diagnosticFields: String {
        switch self {
        case .hlsVOD:
            return "result=hls-vod"
        case .hlsVODRepairedManifest(let repair):
            return "result=hls-vod-manifest-fallback reason=target-duration-too-small"
                + " originalTargetDuration=\(repair.originalTargetDuration)"
                + " correctedTargetDuration=\(repair.correctedTargetDuration)"
                + " maximumSegmentDuration=\(repair.maximumSegmentDuration)"
        case .hlsVODPQOnlyMaster(_, let duration):
            return "result=hls-vod-pq-only-master duration="
                + String(
                    format: "%.3f",
                    locale: Locale(identifier: "en_US_POSIX"),
                    duration
                )
                + " source=resolved-media-playlist"
        case .hlsVODHEVCMPEGTS(let duration, let evidence):
            return "result=hls-vod-hevc-mpegts duration="
                + String(
                    format: "%.3f",
                    locale: Locale(identifier: "en_US_POSIX"),
                    duration
                )
                + " evidence=\(evidence.diagnosticValue)"
        case .hlsLive:
            return "result=hls-live"
        case .aetherDefault(let reason):
            return "result=aether-default "
                + reason.diagnosticFields
        }
    }

    static func classify(
        url: URL,
        httpHeaders: [String: String],
        session: URLSession = makeSession()
    ) async throws -> Self {
        guard url.scheme == "http" || url.scheme == "https" else {
            return .aetherDefault(.nonHTTPSource)
        }

        let rootCandidate: PlaylistCandidate
        do {
            guard let candidate = try await fetchSourceCandidate(
                url: url,
                httpHeaders: httpHeaders,
                session: session
            ) else {
                return .aetherDefault(.confirmedNonHLS)
            }
            switch candidate {
            case .finiteEBML:
                return .aetherDefault(.confirmedFiniteEBML)
            case .playlist(let playlist):
                rootCandidate = playlist
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AdmissionProbeError {
            return .aetherDefault(error.reason)
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            return .aetherDefault(.requestFailed)
        }

        let root: HLSPlaylistDocument
        do {
            root = try HLSPlaylistDocument.parse(rootCandidate.text)
        } catch {
            return .aetherDefault(.invalidPlaylist)
        }

        switch root {
        case .media(let media):
            guard !media.segments.isEmpty else {
                return .aetherDefault(.invalidPlaylist)
            }
            let mediaAdmission = await classifyMedia(
                media,
                responseURL: rootCandidate.responseURL,
                httpHeaders: httpHeaders,
                session: session
            )
            try Task.checkCancellation()
            // Repair only a direct finite native-HLS media playlist. A master
            // must retain its variant and rendition graph, and HEVC remux keeps
            // its existing source contract.
            if case .hlsVOD = mediaAdmission,
               let repair = try HybridHLSManifestRepair.make(
                   text: rootCandidate.text,
                   media: media,
                   responseURL: rootCandidate.responseURL
               ) {
                return .hlsVODRepairedManifest(repair)
            }
            return mediaAdmission

        case .master(let master):
            guard let variant = master.variants.max(
                by: { lhs, rhs in
                    if lhs.bandwidth == rhs.bandwidth {
                        return lhs.uri > rhs.uri
                    }
                    return lhs.bandwidth < rhs.bandwidth
                }
            ), let variantURL = URL(
                string: variant.uri,
                relativeTo: rootCandidate.responseURL
            )?.absoluteURL else {
                return .aetherDefault(.variantUnavailable)
            }

            let variantCandidate: PlaylistCandidate
            do {
                guard case .playlist(let candidate)? = try await fetchSourceCandidate(
                    url: variantURL,
                    httpHeaders: httpHeaders,
                    session: session
                ) else {
                    return .aetherDefault(.variantUnavailable)
                }
                variantCandidate = candidate
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled {
                    throw CancellationError()
                }
                return .aetherDefault(.variantUnavailable)
            }

            do {
                guard case .media(let media) =
                    try HLSPlaylistDocument.parse(
                        variantCandidate.text
                    ),
                    !media.segments.isEmpty else {
                    return .aetherDefault(.variantUnavailable)
                }
                let mediaAdmission = await classifyMedia(
                    media,
                    responseURL: variantCandidate.responseURL,
                    httpHeaders: httpHeaders,
                    session: session
                )
                if case .hlsVOD = mediaAdmission,
                   master.singlePQVideoVariant?.uri == variant.uri {
                    let duration = media.segments.reduce(0) {
                        $0 + $1.duration
                    }
                    guard duration.isFinite, duration > 0 else {
                        return .aetherDefault(.invalidPlaylist)
                    }
                    return .hlsVODPQOnlyMaster(
                        mediaPlaylistURL: variantCandidate.responseURL,
                        duration: duration
                    )
                }
                return mediaAdmission
            } catch {
                return .aetherDefault(.variantUnavailable)
            }
        }
    }

    private static let maximumPlaylistBytes = 2 * 1024 * 1024
    private static let maximumLeadingWhitespaceBytes = 1024
    private static let codecProbeBytes = 512 * 1024

    private static func classifyMedia(
        _ media: HLSMediaDocument,
        responseURL: URL,
        httpHeaders: [String: String],
        session: URLSession
    ) async -> Self {
        guard media.hasEndList else {
            return .hlsLive
        }
        let duration = media.segments.reduce(0) {
            $0 + $1.duration
        }
        guard duration.isFinite, duration > 0 else {
            return .aetherDefault(.invalidPlaylist)
        }
        guard media.segments.first?.map == nil,
              let uri = media.segments.first?.resource.uri,
              let segmentURL = URL(
                  string: uri,
                  relativeTo: responseURL
              )?.absoluteURL else {
            return .hlsVOD
        }

        var request = URLRequest(url: segmentURL)
        for (name, value) in httpHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.setValue(
            "bytes=0-\(codecProbeBytes - 1)",
            forHTTPHeaderField: "Range"
        )
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                return .hlsVOD
            }
            guard case .hevcInMPEGTS(let evidence) =
                MPEGTransportStreamCodecProbe.classify(data) else {
                return .hlsVOD
            }
            return .hlsVODHEVCMPEGTS(
                duration: duration,
                evidence: evidence
            )
        } catch {
            return .hlsVOD
        }
    }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        configuration.requestCachePolicy =
            .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        return URLSession(
            configuration: configuration,
            delegate: HybridNetworkDiagnostics.sessionDelegate,
            delegateQueue: nil
        )
    }

    private static func fetchSourceCandidate(
        url: URL,
        httpHeaders: [String: String],
        session: URLSession
    ) async throws -> SourceCandidate? {
        var request = URLRequest(url: url)
        for (name, value) in httpHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.setValue(
            "bytes=0-\(maximumPlaylistBytes)",
            forHTTPHeaderField: "Range"
        )

        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            #if DEBUG
            let failure = error as NSError
            HybridDiagnosticEmitter.emit(
                "SYNCNEXT_HYBRID_ADMISSION_FAILURE stage=headers domain=\(failure.domain)"
                    + " code=\(failure.code) sourceID=\(HybridPlaybackPlan.sourceID(url))"
            )
            #endif
            throw AdmissionProbeError(reason: .requestFailed)
        }
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else {
            throw AdmissionProbeError(reason: .invalidHTTPResponse)
        }
        guard (200...299).contains(http.statusCode) else {
            throw AdmissionProbeError(
                reason: .httpStatus(http.statusCode)
            )
        }

        var data = Data()
        var prefixState = SourcePrefixState.incomplete
        do {
            for try await byte in bytes {
                guard data.count < maximumPlaylistBytes else {
                    throw AdmissionProbeError(
                        reason: .responseTooLarge
                    )
                }
                data.append(byte)
                if prefixState == .incomplete {
                    prefixState = sourcePrefixState(data)
                    if prefixState == .ebml {
                        guard hasFiniteFileLength(http) else { return nil }
                        return .finiteEBML
                    }
                    if prefixState == .notHLS {
                        return nil
                    }
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AdmissionProbeError {
            throw error
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            #if DEBUG
            let failure = error as NSError
            HybridDiagnosticEmitter.emit(
                "SYNCNEXT_HYBRID_ADMISSION_FAILURE stage=body domain=\(failure.domain)"
                    + " code=\(failure.code) sourceID=\(HybridPlaybackPlan.sourceID(url))"
            )
            #endif
            throw AdmissionProbeError(reason: .requestFailed)
        }

        guard prefixState == .hls,
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return .playlist(PlaylistCandidate(
            text: text,
            responseURL: http.url ?? url
        ))
    }

    private enum SourcePrefixState {
        case incomplete
        case hls
        case ebml
        case notHLS
    }

    private static func sourcePrefixState(
        _ data: Data
    ) -> SourcePrefixState {
        let bytes = [UInt8](data)
        var index = 0

        // Reuse the existing admission response. A suffix or MIME cannot
        // identify a file behind a cloud-drive proxy, and an EBML stream
        // without a finite HTTP length must keep the ordinary engine budget.
        if bytes.first == 0x1A {
            let signature: [UInt8] = [0x1A, 0x45, 0xDF, 0xA3]
            let compared = min(bytes.count, signature.count)
            guard bytes.prefix(compared) == signature.prefix(compared) else {
                return .notHLS
            }
            return compared == signature.count ? .ebml : .incomplete
        }

        if bytes.first == 0xEF {
            guard bytes.count >= 3 else {
                return .incomplete
            }
            guard bytes[1] == 0xBB, bytes[2] == 0xBF else {
                return .notHLS
            }
            index = 3
        }

        while index < bytes.count,
              bytes[index] == 0x20
                || bytes[index] == 0x09
                || bytes[index] == 0x0A
                || bytes[index] == 0x0D {
            index += 1
            if index > maximumLeadingWhitespaceBytes {
                return .notHLS
            }
        }

        let tag = Array("#EXTM3U".utf8)
        let available = bytes.count - index
        guard available > 0 else {
            return .incomplete
        }
        let compared = min(available, tag.count)
        guard Array(bytes[index..<(index + compared)])
                == Array(tag.prefix(compared)) else {
            return .notHLS
        }
        return available >= tag.count ? .hls : .incomplete
    }

    private struct PlaylistCandidate {
        let text: String
        let responseURL: URL
    }

    private enum SourceCandidate {
        case playlist(PlaylistCandidate)
        case finiteEBML
    }

    private static func hasFiniteFileLength(_ response: HTTPURLResponse) -> Bool {
        if response.statusCode == 200 {
            return response.expectedContentLength > 0
        }
        guard response.statusCode == 206,
              let value = response.value(forHTTPHeaderField: "Content-Range") else {
            return false
        }
        let parts = value.split(separator: " ")
        guard parts.count == 2, parts[0].lowercased() == "bytes" else {
            return false
        }
        let bounds = parts[1].split(separator: "/")
        guard bounds.count == 2, let total = Int64(bounds[1]), total > 0 else {
            return false
        }
        let range = bounds[0].split(separator: "-")
        return range.count == 2 && Int64(range[0]) == 0
            && Int64(range[1]).map { $0 >= 0 && $0 < total } == true
    }
}

private extension HybridRemoteSourceAdmission.AetherDefaultReason {
    var diagnosticFields: String {
        switch self {
        case .nonHTTPSource:
            return "reason=non-http-source"
        case .confirmedNonHLS:
            return "reason=confirmed-non-hls"
        case .confirmedFiniteEBML:
            return "reason=confirmed-finite-ebml"
        case .requestFailed:
            return "reason=request-failed"
        case .invalidHTTPResponse:
            return "reason=invalid-http-response"
        case .httpStatus(let status):
            return "reason=http-status status=\(status)"
        case .responseTooLarge:
            return "reason=response-too-large"
        case .invalidPlaylist:
            return "reason=invalid-playlist"
        case .variantUnavailable:
            return "reason=variant-unavailable"
        }
    }
}

enum HybridProxyDurationPolicy {
    static func duration(
        admission: HybridRemoteSourceAdmission,
        engineDuration: Double
    ) throws -> Double {
        guard admission.requiresAetherHLSVODRemux else {
            return engineDuration
        }
        guard let duration = admission.avKitProxyDuration,
              duration.isFinite,
              duration > 0 else {
            throw HybridPlaybackError.proxyDurationUnavailable
        }
        return duration
    }
}

enum HybridNativeSnapshotDurationPolicy {
    static func duration(
        admission: HybridRemoteSourceAdmission,
        engineDuration: Double
    ) -> Double {
        guard let duration = admission.nativeSnapshotDuration,
              duration.isFinite,
              duration > 0 else {
            return engineDuration
        }
        return duration
    }
}

private struct AdmissionProbeError: Error {
    let reason: HybridRemoteSourceAdmission.AetherDefaultReason
}

struct HybridPlaybackPlan {
    enum SourceResolution: Equatable {
        case original
        case resolvedPQMediaPlaylist
        case repairedVODManifest
    }

    let url: URL
    let options: LoadOptions
    let sourceResolution: SourceResolution
    let manifestRepair: HybridHLSManifestRepair?

    static func make(
        request: HybridPlaybackRequest,
        externalSubtitles: [ExternalSubtitleTrack],
        admission: HybridRemoteSourceAdmission
    ) -> Self {
        let url: URL
        let sourceResolution: SourceResolution
        if case .hlsVODPQOnlyMaster(let mediaPlaylistURL, _) = admission {
            url = mediaPlaylistURL
            sourceResolution = .resolvedPQMediaPlaylist
        } else {
            url = request.url
            sourceResolution = .original
        }
        var options = LoadOptions(
            httpHeaders: request.httpHeaders,
            isLive: admission.isLiveHLS,
            nativeRemoteHLS:
                admission.isConfirmedHLS
                    && !admission.requiresAetherHLSVODRemux,
            heldSourceConnection: request.heldSourceConnection,
            preferredAudioLanguages: request.preferredAudioLanguages,
            preferredSubtitleLanguages:
                request.preferredSubtitleLanguages,
            externalSubtitles: externalSubtitles,
            autoplay: false
        )
        options.objectAudioRendering = request.objectAudioRendering
        if !options.isLive {
            HybridSurroundMode(stereoSurround: request.stereoSurround, headphoneSpatialAudio: request.headphoneSpatialAudio)
                .apply(to: &options.audioShaping)
        }
        options.preferDualLayerDolbyVision = request.preferDualLayerDolbyVision
        options.progressiveSegmentDelivery = !options.isLive && !options.nativeRemoteHLS
        #if DEBUG
        request.vodNetworkTestVariant?.configure(&options, isLive: admission.isLiveHLS)
        if !admission.isConfirmedHLS, !options.isLive,
           let probeBytes = request.startupProbeBytes {
            options.probesize = probeBytes
        }
        #endif
        return Self(
            url: url,
            options: options,
            sourceResolution: sourceResolution,
            manifestRepair: {
                if case .hlsVODRepairedManifest(let repair) = admission {
                    return repair
                }
                return nil
            }()
        )
    }

    func prepareManifestFallback() async throws -> (
        plan: Self, server: HybridHLSManifestServer?
    ) {
        try Task.checkCancellation()
        guard let manifestRepair else { return (self, nil) }
        let started = try await HybridHLSManifestServer.start(repair: manifestRepair)
        do {
            try Task.checkCancellation()
        } catch {
            started.server.stop()
            throw error
        }
        return (
            Self(
                url: started.url,
                options: options,
                sourceResolution: .repairedVODManifest,
                manifestRepair: nil
            ),
            started.server
        )
    }

    var diagnosticFields: String {
        "sourceResolution="
            + {
                switch sourceResolution {
                case .original:
                    "original"
                case .resolvedPQMediaPlaylist:
                    "resolved-pq-media-playlist"
                case .repairedVODManifest:
                    "repaired-vod-manifest"
                }
            }()
            + " effectiveSourceID=" + Self.sourceID(url)
    }

    static func sourceID(_ url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

/// Bounded PMT inspection for HEVC MPEG-TS HLS admission. The interface keeps
/// uncertain, non-HEVC, and positively identified HEVC carriage distinct.
enum MPEGTransportStreamCodecProbe {
    private static let packetSize = 188

    enum HEVCEvidence: Equatable {
        case standardStreamType(UInt8)
        case registrationDescriptor(streamType: UInt8)
        case hevcVideoDescriptor(streamType: UInt8)

        var diagnosticValue: String {
            switch self {
            case .standardStreamType(let value):
                "stream-type-\(hex(value))"
            case .registrationDescriptor(let streamType):
                "registration-HEVC-stream-type-\(hex(streamType))"
            case .hevcVideoDescriptor(let streamType):
                "hevc-descriptor-stream-type-\(hex(streamType))"
            }
        }

        private func hex(_ value: UInt8) -> String {
            String(format: "%02X", value)
        }
    }

    enum Verdict: Equatable {
        case hevcInMPEGTS(HEVCEvidence)
        case otherCarriage
        case inconclusive
    }

    static func classify(_ data: Data) -> Verdict {
        let bytes = [UInt8](data)
        guard let syncOffset = (0..<min(packetSize, bytes.count)).first(
            where: { offset in
                offset + packetSize * 2 < bytes.count
                    && bytes[offset] == 0x47
                    && bytes[offset + packetSize] == 0x47
                    && bytes[offset + packetSize * 2] == 0x47
            }
        ) else { return .inconclusive }

        var packetStart = syncOffset
        var sawPMT = false
        while packetStart + packetSize <= bytes.count {
            switch programMapVerdict(bytes, packetStart: packetStart) {
            case .hevcInMPEGTS(let evidence):
                return .hevcInMPEGTS(evidence)
            case .otherCarriage:
                sawPMT = true
            case .inconclusive:
                break
            }
            packetStart += packetSize
        }
        return sawPMT ? .otherCarriage : .inconclusive
    }

    private static func programMapVerdict(
        _ bytes: [UInt8],
        packetStart: Int
    ) -> Verdict {
        guard bytes[packetStart] == 0x47,
              bytes[packetStart + 1] & 0x40 != 0 else {
            return .inconclusive
        }
        let packetEnd = packetStart + packetSize
        guard var payload = payloadStart(
            bytes,
            packetStart: packetStart
        ) else { return .inconclusive }
        guard payload < packetEnd else { return .inconclusive }
        payload += 1 + Int(bytes[payload])
        guard payload + 3 <= packetEnd,
              bytes[payload] == 0x02 else {
            return .inconclusive
        }

        let sectionLength =
            (Int(bytes[payload + 1] & 0x0F) << 8)
                | Int(bytes[payload + 2])
        guard sectionLength >= 13 else { return .inconclusive }
        let expectedCount = 3 + sectionLength
        var section = Array(
            bytes[payload..<min(packetEnd, payload + expectedCount)]
        )
        let pid = packetPID(bytes, packetStart: packetStart)
        var continuation = packetStart + packetSize
        while section.count < expectedCount,
              continuation + packetSize <= bytes.count {
            guard bytes[continuation] == 0x47 else { return .inconclusive }
            defer { continuation += packetSize }
            guard packetPID(bytes, packetStart: continuation) == pid,
                  let continuationPayload = payloadStart(
                      bytes,
                      packetStart: continuation
                  ) else { continue }
            let continuationEnd = continuation + packetSize
            if bytes[continuation + 1] & 0x40 != 0 {
                guard continuationPayload < continuationEnd else {
                    return .inconclusive
                }
                let pointer = Int(bytes[continuationPayload])
                let previousSectionEnd = min(
                    continuationEnd,
                    continuationPayload + 1 + pointer
                )
                section.append(
                    contentsOf: bytes[
                        (continuationPayload + 1)..<previousSectionEnd
                    ]
                )
                break
            }
            section.append(
                contentsOf: bytes[continuationPayload..<continuationEnd]
            )
        }
        guard section.count >= expectedCount else { return .inconclusive }
        return classifyProgramMapSection(Array(section.prefix(expectedCount)))
    }

    private static func classifyProgramMapSection(
        _ section: [UInt8]
    ) -> Verdict {
        let sectionEnd = section.count - 4
        let programInfoLength =
            (Int(section[10] & 0x0F) << 8)
                | Int(section[11])
        var stream = 12 + programInfoLength
        guard stream <= sectionEnd else { return .inconclusive }

        var malformedDescriptor = false
        while stream < sectionEnd {
            guard stream + 5 <= sectionEnd else { return .inconclusive }
            let streamType = section[stream]
            if isStandardHEVCStreamType(streamType) {
                return .hevcInMPEGTS(.standardStreamType(streamType))
            }
            let infoLength =
                (Int(section[stream + 3] & 0x0F) << 8)
                    | Int(section[stream + 4])
            let descriptorStart = stream + 5
            let entryEnd = descriptorStart + infoLength
            guard entryEnd <= sectionEnd else { return .inconclusive }
            switch descriptorEvidence(
                section,
                streamType: streamType,
                start: descriptorStart,
                end: entryEnd
            ) {
            case .hevcInMPEGTS(let evidence):
                return .hevcInMPEGTS(evidence)
            case .inconclusive:
                malformedDescriptor = true
            case .otherCarriage:
                break
            }
            stream = entryEnd
        }
        return malformedDescriptor ? .inconclusive : .otherCarriage
    }

    private static func packetPID(
        _ bytes: [UInt8],
        packetStart: Int
    ) -> Int {
        (Int(bytes[packetStart + 1] & 0x1F) << 8)
            | Int(bytes[packetStart + 2])
    }

    private static func payloadStart(
        _ bytes: [UInt8],
        packetStart: Int
    ) -> Int? {
        let packetEnd = packetStart + packetSize
        let adaptationControl = (bytes[packetStart + 3] >> 4) & 0x03
        switch adaptationControl {
        case 1:
            return packetStart + 4
        case 3:
            let lengthOffset = packetStart + 4
            guard lengthOffset < packetEnd else { return nil }
            let start = lengthOffset + 1 + Int(bytes[lengthOffset])
            return start <= packetEnd ? start : nil
        default:
            return nil
        }
    }

    private static func isStandardHEVCStreamType(_ value: UInt8) -> Bool {
        switch value {
        case 0x24, 0x25, 0x28, 0x29, 0x2A, 0x2B, 0x31:
            true
        default:
            false
        }
    }

    private static func descriptorEvidence(
        _ bytes: [UInt8],
        streamType: UInt8,
        start: Int,
        end: Int
    ) -> Verdict {
        var descriptor = start
        while descriptor < end {
            guard descriptor + 2 <= end else { return .inconclusive }
            let tag = bytes[descriptor]
            let length = Int(bytes[descriptor + 1])
            let payload = descriptor + 2
            let descriptorEnd = payload + length
            guard descriptorEnd <= end else { return .inconclusive }

            if tag == 0x05, length >= 4,
               bytes[payload..<(payload + 4)].elementsEqual([0x48, 0x45, 0x56, 0x43]) {
                return .hevcInMPEGTS(
                    .registrationDescriptor(streamType: streamType)
                )
            }
            if tag == 0x38, length >= 13 {
                return .hevcInMPEGTS(
                    .hevcVideoDescriptor(streamType: streamType)
                )
            }
            descriptor = descriptorEnd
        }
        return .otherCarriage
    }
}
