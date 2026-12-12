import Combine

@MainActor
enum HybridAudioSelectionObservation {
    static func observe(
        _ selection: Published<Int?>.Publisher,
        onChange: @escaping @MainActor (Int?) -> Void,
        refresh: @escaping @MainActor () -> Void
    ) -> AnyCancellable {
        // The initial value seeds deduplication. Track-list and clock updates
        // can refresh a snapshot independently of this selection stream.
        selection
            .removeDuplicates()
            .dropFirst()
            .sink { selectedID in
                // Aether publishes on MainActor in willSet. Invalidate old work
                // immediately, then read the committed engine state for the UI.
                onChange(selectedID)
                Task { @MainActor in refresh() }
            }
    }
}
