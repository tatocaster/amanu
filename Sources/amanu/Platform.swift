/// What this slice of the binary can do.
///
/// amanu ships as one universal binary, so the same release runs on Apple
/// Silicon and on Intel Macs. FluidAudio's Core ML pipelines (Parakeet,
/// Nemotron live transcription, and local VBx diarization) require Apple
/// Silicon and reject x86_64 outright. Whisper (`whisper.cpp`) and Georgian
/// (`transcribe.cpp`) ship universal CPU/Metal frameworks and run on both
/// Apple Silicon and Intel Macs.
enum Platform {
    /// True on Apple Silicon (arm64), false on Intel (x86_64). Gates Core ML /
    /// FluidAudio features: Parakeet, Nemotron live transcription, and local
    /// VBx speaker diarization.
    static let supportsAppleSiliconModels: Bool = {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }()

    /// Compatibility alias for Apple Silicon Core ML capabilities.
    static var supportsLocalModels: Bool { supportsAppleSiliconModels }

    /// Whether at least one local transcription engine (Whisper or Georgian) can
    /// run on this architecture.
    static let supportsAnyLocalEngine = true

    /// Whether a specific local transcription engine can run on this slice.
    static func supportsLocalEngine(
        _ engine: String,
        appleSilicon: Bool = supportsAppleSiliconModels
    ) -> Bool {
        switch engine {
        case "whisper", "georgian-gigaam", "georgian": return true
        case "parakeet": return appleSilicon
        default: return false
        }
    }

    /// The engine for many languages that this architecture can run: what a
    /// synced config asking for an Apple-Silicon-only engine gets on an Intel
    /// Mac, and what a retired Russian choice becomes.
    static func multilingualLocalEngine(
        appleSilicon: Bool = supportsAppleSiliconModels
    ) -> String {
        appleSilicon ? "parakeet" : "whisper"
    }

    /// Resolve a configured local engine to one this architecture can run.
    static func resolvedLocalEngine(
        _ configured: String,
        appleSilicon: Bool = supportsAppleSiliconModels
    ) -> String {
        supportsLocalEngine(configured, appleSilicon: appleSilicon)
            ? configured
            : multilingualLocalEngine(appleSilicon: appleSilicon)
    }
}
