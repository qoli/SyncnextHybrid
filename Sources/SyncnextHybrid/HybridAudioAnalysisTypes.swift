import AVFAudio
import Foundation

public enum HybridAudioAnalysisError: Error, Sendable, Equatable, LocalizedError {
    case invalidRange
    case rangeOutsideSource
    case noActivePlayback
    case audioSelectionChanged
    case liveOrDVRUnsupported
    case sourceNotSeekable
    case selectedAudioTrackUnavailable
    case sourceTrackChanged
    case independentReaderUnavailable
    case streamAlreadyActive
    case concurrentConsumer
    case cancelled
    case demuxFailed(String)
    case decoderFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRange:
            "Audio-analysis range must be finite, non-negative, and non-empty"
        case .rangeOutsideSource:
            "Audio-analysis range is outside the admitted VOD timeline"
        case .noActivePlayback:
            "No active playback session is available for audio analysis"
        case .audioSelectionChanged:
            "The requested audio selection is no longer authoritative"
        case .liveOrDVRUnsupported:
            "Live and DVR audio analysis are not supported in SyncnextHybrid V1"
        case .sourceNotSeekable:
            "The source cannot provide an independent seekable cursor"
        case .selectedAudioTrackUnavailable:
            "The selected AetherEngine audio track is unavailable"
        case .sourceTrackChanged:
            "The selected FFmpeg audio-track contract changed"
        case .independentReaderUnavailable:
            "The source cannot create an independent reader"
        case .streamAlreadyActive:
            "This playback session already has an active audio-analysis stream"
        case .concurrentConsumer:
            "HybridAudioAnalysisStream supports exactly one consumer"
        case .cancelled:
            "Audio analysis was cancelled"
        case .demuxFailed(let message):
            "Audio-analysis demux failed: \(message)"
        case .decoderFailed(let message):
            "Audio-analysis decode failed: \(message)"
        }
    }
}

public enum HybridAudioAnalysisFormat {
    public static let sampleRate: Double = 48_000

    public static var pcm: AVAudioFormat {
        AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        )!
    }
}
