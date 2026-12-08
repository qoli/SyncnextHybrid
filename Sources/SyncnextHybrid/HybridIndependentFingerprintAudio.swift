import AetherEngine
import AVFAudio
import Foundation
import AetherLibavcodec

enum HybridIndependentFingerprintAudioSource: Sendable {
    case remoteHLS(HybridRemoteHLSAudioRequest)
    case demuxer(
        url: URL,
        httpHeaders: [String: String],
        selectedTrack: TrackInfo?
    )

    var provider: HybridFingerprintAudioProvider {
        switch self {
        case .remoteHLS:
            .independentRemoteHLS
        case .demuxer:
            .independentDemuxer
        }
    }
}

enum HybridIndependentFingerprintAudio {
    static func decode(
        source: HybridIndependentFingerprintAudioSource,
        range: Range<Double>,
        hlsSession: URLSession? = nil,
        stereo: Bool = false,
        deadlineSeconds: Double = HybridFingerprintAudioRequest
            .defaultDeadlineSeconds,
        onProgress: HybridFingerprintAudioProgressHandler? = nil
    ) async throws -> HybridFingerprintAudioBatch {
        let input = HybridAudioSourceCancellation()
        return try await withTaskCancellationHandler {
            defer { input.close() }
            do {
                try Task.checkCancellation()
                let batch = try await decode(
                    source: source, range: range, hlsSession: hlsSession, stereo: stereo,
                    deadlineSeconds: deadlineSeconds, onProgress: onProgress, input: input
                )
                try Task.checkCancellation()
                return batch
            } catch {
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            input.cancel()
        }
    }

    private static func decode(
        source: HybridIndependentFingerprintAudioSource,
        range: Range<Double>,
        hlsSession: URLSession?,
        stereo: Bool,
        deadlineSeconds: Double,
        onProgress: HybridFingerprintAudioProgressHandler?,
        input: HybridAudioSourceCancellation
    ) async throws -> HybridFingerprintAudioBatch {
        let duration = range.upperBound - range.lowerBound
        guard range.lowerBound.isFinite,
              range.upperBound.isFinite,
              range.lowerBound >= 0,
              duration > 0,
              duration <= HybridFingerprintAudioRequest.maximumDurationSeconds else {
            throw HybridFingerprintAudioError.invalidRange
        }
        guard deadlineSeconds.isFinite, deadlineSeconds > 0 else {
            throw HybridFingerprintAudioError.invalidDeadline
        }

        let preparationStartedAt = ProcessInfo.processInfo.systemUptime
        let deadline = preparationStartedAt + deadlineSeconds
        func checkDeadline() throws {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw HybridFingerprintAudioError.deadlineExceeded
            }
        }
        let demuxer = input.demuxer
        var preparedHLSCursor: HybridHLSPreparedAudioCursor?

        let selected: TrackInfo
        do {
            switch source {
            case .remoteHLS(let request):
                let prepared: HybridHLSPreparedAudioCursor
                if let hlsSession {
                    prepared = try await HybridHLSVODAudioSource.prepare(
                        request: request,
                        range: range,
                        scope: .boundedRange,
                        session: hlsSession
                    )
                } else {
                    prepared = try await HybridHLSVODAudioSource.prepare(
                        request: request,
                        range: range,
                        scope: .boundedRange
                    )
                }
                preparedHLSCursor = prepared
                input.register(reader: prepared.reader)
                try Task.checkCancellation()
                try demuxer.openIndependent(
                    reader: prepared.reader,
                    formatHint: prepared.formatHint
                )
                selected = try HybridHLSVODAudioSource.resolveSelectedTrack(
                    from: demuxer.audioTrackInfos(),
                    prepared: prepared
                )
            case .demuxer(let url, let httpHeaders, let expectedTrack):
                try demuxer.openIndependent(
                    url: url,
                    extraHeaders: httpHeaders
                )
                selected = try resolveSelectedTrack(
                    from: demuxer.audioTrackInfos(),
                    expected: expectedTrack
                )
            }
            input.didOpen()
            try Task.checkCancellation()
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as HybridAudioAnalysisError {
            throw mapAnalysisError(error)
        } catch let error as HybridFingerprintAudioError {
            throw error
        } catch {
            throw HybridFingerprintAudioError.sourceUnavailable
        }
        let preparationSeconds =
            ProcessInfo.processInfo.systemUptime - preparationStartedAt
        try checkDeadline()
        if let onProgress {
            await onProgress(
                HybridFingerprintAudioProgress(
                    provider: source.provider,
                    phase: .preparing,
                    sourceTime: range.lowerBound,
                    sourceRange: range,
                    fraction: 0,
                    elapsedSeconds: preparationSeconds
                )
            )
        }

        let timelineOrigin = demuxer.formatStartTimeSeconds
        let timelineOffset = preparedHLSCursor?.timelineOffset ?? 0
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_FINGERPRINT_TIMELINE "
                + "provider=\(source.provider.rawValue) "
                + "formatStart=\(String(format: "%.6f", timelineOrigin)) "
                + "timelineOffset=\(String(format: "%.6f", timelineOffset)) "
                + "selectedTrack=\(selected.id) "
                + "segments=\(preparedHLSCursor?.segmentCount ?? 0)"
        )
        if range.lowerBound > 0,
           preparedHLSCursor == nil,
           !demuxer.seek(to: range.lowerBound + timelineOrigin) {
            throw HybridFingerprintAudioError.sourceUnavailable
        }
        demuxer.discardAllStreamsExcept([Int32(selected.id)])

        let decoder = HybridFFmpegAudioDecoder(stereo: stereo)
        let outputRate = stereo ? 44100.0 : HybridAudioAnalysisFormat.sampleRate
        defer { decoder.close() }
        do {
            try decoder.open(
                demuxer: demuxer,
                streamIndex: Int32(selected.id)
            )
        } catch {
            throw HybridFingerprintAudioError.sourceUnavailable
        }

        let decodeStartedAt = ProcessInfo.processInfo.systemUptime
        var packetReadSeconds = 0.0
        var decoderSeconds = 0.0
        var packetPayloadBytes: Int64 = 0
        var buffers: [HybridFingerprintAudioBuffer] = []
        var continuity = HybridAudioContinuityTracker(
            requestedStartPosition: Int64(
                (
                    range.lowerBound
                        * outputRate
                ).rounded()
            )
        )
        var reachedRangeEnd = false
        var lastReportedFraction = -1.0
        var didEmitFirstDecodedChunk = false

        func append(_ chunks: [HybridDecodedAudioChunk]) async throws {
            for chunk in chunks {
                if !didEmitFirstDecodedChunk {
                    didEmitFirstDecodedChunk = true
                    HybridDiagnosticEmitter.emit(
                        "SYNCNEXT_HYBRID_FINGERPRINT_FIRST_CHUNK "
                            + "provider=\(source.provider.rawValue) "
                            + "pts=\(String(format: "%.6f", chunk.ptsSeconds)) "
                            + "frames=\(chunk.buffer.frameLength)"
                    )
                }
                let result = clip(
                    chunk,
                    to: range,
                    timelineOrigin: timelineOrigin,
                    timelineOffset: timelineOffset
                )
                switch result {
                case .skip:
                    continue
                case .finish:
                    reachedRangeEnd = true
                    return
                case .emit(let buffer, let sourcePosition):
                    let discontinuity = continuity.consume(
                        sourcePosition: sourcePosition,
                        frameLength: buffer.frameLength
                    )
                    buffers.append(
                        HybridFingerprintAudioBuffer(
                            buffer: buffer,
                            sourceTime:
                                Double(sourcePosition)
                                / outputRate,
                            discontinuity: discontinuity
                        )
                    )
                    guard let onProgress else { continue }
                    let sourceTime = Double(sourcePosition)
                        / outputRate
                    let bufferEnd = sourceTime
                        + Double(buffer.frameLength)
                        / buffer.format.sampleRate
                    let fraction = min(
                        max((bufferEnd - range.lowerBound) / duration, 0),
                        1
                    )
                    guard fraction >= 1
                            || fraction - lastReportedFraction >= 0.025 else {
                        continue
                    }
                    lastReportedFraction = fraction
                    await onProgress(
                        HybridFingerprintAudioProgress(
                            provider: source.provider,
                            phase: .decoding,
                            sourceTime: min(bufferEnd, range.upperBound),
                            sourceRange: range,
                            fraction: fraction,
                            elapsedSeconds:
                                ProcessInfo.processInfo.systemUptime
                                - preparationStartedAt
                        )
                    )
                }
            }
        }

        do {
            while !reachedRangeEnd {
                try Task.checkCancellation()
                try checkDeadline()
                let readStartedAt = ProcessInfo.processInfo.systemUptime
                let nextPacket = try demuxer.readPacket()
                packetReadSeconds += ProcessInfo.processInfo.systemUptime - readStartedAt
                guard let packet = nextPacket else {
                    break
                }
                var packetToFree: UnsafeMutablePointer<AVPacket>? = packet
                defer { av_packet_free(&packetToFree) }
                packetPayloadBytes += Int64(packet.pointee.size)
                guard packet.pointee.stream_index == selected.id else {
                    continue
                }
                let codecStartedAt = ProcessInfo.processInfo.systemUptime
                let chunks = try decoder.decode(packet: packet)
                decoderSeconds += ProcessInfo.processInfo.systemUptime - codecStartedAt
                try await append(chunks)
            }
            if !reachedRangeEnd {
                let codecStartedAt = ProcessInfo.processInfo.systemUptime
                let chunks = try decoder.drain()
                decoderSeconds += ProcessInfo.processInfo.systemUptime - codecStartedAt
                try await append(chunks)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as HybridFingerprintAudioError {
            throw error
        } catch {
            throw HybridFingerprintAudioError.sourceUnavailable
        }

        try validateCoverage(buffers, range: range)
        let loopSeconds = ProcessInfo.processInfo.systemUptime - decodeStartedAt
        HybridDiagnosticEmitter.emit(
            "SYNCNEXT_HYBRID_FINGERPRINT_DEMUX provider=\(source.provider.rawValue) "
                + "rangeStart=\(range.lowerBound) rangeEnd=\(range.upperBound) "
                + "packetPayloadBytes=\(packetPayloadBytes) packetReadSeconds=\(packetReadSeconds) "
                + "decoderSeconds=\(decoderSeconds) loopSeconds=\(loopSeconds)"
        )
        return HybridFingerprintAudioBatch(
            buffers: buffers,
            sourceRange: range,
            provider: source.provider,
            segmentCount: preparedHLSCursor?.segmentCount ?? 0,
            preparationSeconds: preparationSeconds,
            cacheWaitSeconds: 0,
            decodeSeconds: loopSeconds
        )
    }

    private static func resolveSelectedTrack(
        from tracks: [TrackInfo],
        expected: TrackInfo?
    ) throws -> TrackInfo {
        if let expected {
            guard let actual = tracks.first(where: { $0.id == expected.id }),
                  actual.codec == expected.codec,
                  actual.language == expected.language,
                  actual.channels == expected.channels else {
                throw HybridFingerprintAudioError.audioTrackUnavailable
            }
            return actual
        }
        if tracks.count == 1 {
            return tracks[0]
        }
        let defaults = tracks.filter(\.isDefault)
        guard defaults.count == 1 else {
            throw HybridFingerprintAudioError.audioTrackUnavailable
        }
        return defaults[0]
    }

    private enum ClipResult {
        case skip
        case finish
        case emit(AVAudioPCMBuffer, Int64)
    }

    private static func clip(
        _ chunk: HybridDecodedAudioChunk,
        to range: Range<Double>,
        timelineOrigin: Double,
        timelineOffset: Double
    ) -> ClipResult {
        let frameCount = Int(chunk.buffer.frameLength)
        guard frameCount > 0 else {
            return .skip
        }
        let sampleRate = chunk.buffer.format.sampleRate
        let chunkStart =
            chunk.ptsSeconds - timelineOrigin + timelineOffset
        let chunkEnd = chunkStart + Double(frameCount) / sampleRate
        if chunkEnd <= range.lowerBound {
            return .skip
        }
        if chunkStart >= range.upperBound {
            return .finish
        }
        let startFrame = max(
            0,
            Int(ceil((range.lowerBound - chunkStart) * sampleRate))
        )
        let endFrame = min(
            frameCount,
            Int(floor((range.upperBound - chunkStart) * sampleRate))
        )
        guard endFrame > startFrame,
              let pcm = AVAudioPCMBuffer(
                pcmFormat: chunk.buffer.format,
                frameCapacity: AVAudioFrameCount(endFrame - startFrame)
              ),
              let input = chunk.buffer.floatChannelData?[0],
              let output = pcm.floatChannelData?[0] else {
            return .skip
        }
        pcm.frameLength = AVAudioFrameCount(endFrame - startFrame)
        output.update(
            from: input.advanced(by: startFrame * Int(pcm.format.channelCount)),
            count: (endFrame - startFrame) * Int(pcm.format.channelCount)
        )
        let sourcePosition =
            Int64((chunkStart * sampleRate).rounded()) + Int64(startFrame)
        return .emit(pcm, sourcePosition)
    }

    private static func validateCoverage(
        _ buffers: [HybridFingerprintAudioBuffer],
        range: Range<Double>
    ) throws {
        guard let first = buffers.first,
              let last = buffers.last else {
            throw HybridFingerprintAudioError.incompleteRange
        }
        let lastEnd = last.sourceTime
            + Double(last.buffer.frameLength) / last.buffer.format.sampleRate
        let coversStart =
            first.sourceTime <= range.lowerBound + HybridFingerprintAudioCoverage.leadingTolerance
        let trailingShortfall = max(0, range.upperBound - lastEnd)
        let coversEnd = trailingShortfall <= HybridFingerprintAudioCoverage.trailingTolerance
        guard coversStart, coversEnd else {
            let requestedStart = String(
                format: "%.6f",
                range.lowerBound
            )
            let requestedEnd = String(
                format: "%.6f",
                range.upperBound
            )
            let actualStart = String(
                format: "%.6f",
                first.sourceTime
            )
            let actualEnd = String(format: "%.6f", lastEnd)
            HybridDiagnosticEmitter.emit(
                "SYNCNEXT_HYBRID_FINGERPRINT_COVERAGE "
                    + "result=incomplete "
                    + "requestedStart=\(requestedStart) "
                    + "requestedEnd=\(requestedEnd) "
                    + "actualStart=\(actualStart) "
                    + "actualEnd=\(actualEnd) "
                    + "buffers=\(buffers.count)"
            )
            throw HybridFingerprintAudioError.incompleteRange
        }
        if trailingShortfall > HybridFingerprintAudioCoverage.leadingTolerance {
            let requestedEnd = String(format: "%.6f", range.upperBound)
            let actualEnd = String(format: "%.6f", lastEnd)
            let acceptedShortfall = String(
                format: "%.6f",
                trailingShortfall
            )
            let acceptedTolerance = String(
                format: "%.6f",
                HybridFingerprintAudioCoverage.trailingTolerance
            )
            HybridDiagnosticEmitter.emit(
                "SYNCNEXT_HYBRID_FINGERPRINT_COVERAGE "
                    + "result=trailing-shortfall-accepted "
                    + "requestedEnd=\(requestedEnd) "
                    + "actualEnd=\(actualEnd) "
                    + "shortfall=\(acceptedShortfall) "
                    + "tolerance=\(acceptedTolerance) "
                    + "buffers=\(buffers.count)"
            )
        }
        if let index = buffers.indices.dropFirst().first(where: { buffers[$0].discontinuity }) {
            let previous = buffers[index - 1]
            let sampleRate = previous.buffer.format.sampleRate
            let expected = Int64((previous.sourceTime * sampleRate).rounded()) + Int64(previous.buffer.frameLength)
            let actual = Int64((buffers[index].sourceTime * sampleRate).rounded())
            HybridDiagnosticEmitter.emit(
                "SYNCNEXT_HYBRID_FINGERPRINT_COVERAGE result=discontinuous "
                    + "sampleRate=\(sampleRate) expectedSample=\(expected) actualSample=\(actual) deltaSamples=\(actual - expected)"
            )
            throw HybridFingerprintAudioError.discontinuousRange
        }
    }

    private static func mapAnalysisError(
        _ error: HybridAudioAnalysisError
    ) -> HybridFingerprintAudioError {
        switch error {
        case .invalidRange:
            .invalidRange
        case .liveOrDVRUnsupported:
            .liveOrDVRUnsupported
        case .selectedAudioTrackUnavailable,
             .sourceTrackChanged:
            .audioTrackUnavailable
        case .cancelled:
            .sessionChanged
        default:
            .sourceUnavailable
        }
    }
}
