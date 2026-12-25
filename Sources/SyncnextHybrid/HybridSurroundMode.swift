import AetherEngine
import AVFoundation

/// Headphones use a *virtual* 5.1 bed, independent of the speaker route's channel capacity.
enum HybridSurroundMode: String {
    case off, speakers, headphones

    init(stereoSurround: Bool, headphoneSpatialAudio: Bool) {
        self = headphoneSpatialAudio ? .headphones : (stereoSurround ? .speakers : .off)
    }

    func apply(to shaping: inout AudioShaping) {
        shaping.stereoSurround = self != .off
        shaping.binaural = self == .headphones
    }
}

/// The two channels produced by the HRTF renderer are already ear signals.
/// Suppress a second spatialization on the real video item only, never on the AVKit proxy.
@MainActor
final class HybridBinauralItemPolicy {
    private weak var item: AVPlayerItem?
    private var original: AVAudioSpatializationFormats = []

    func update(_ renderedItem: AVPlayerItem?) {
        guard item !== renderedItem else { return }
        if let item, item.allowedAudioSpatializationFormats.isEmpty {
            item.allowedAudioSpatializationFormats = original
        }
        item = renderedItem
        if let item {
            original = item.allowedAudioSpatializationFormats
            item.allowedAudioSpatializationFormats = []
        }
    }
}
