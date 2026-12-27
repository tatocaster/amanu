import Foundation

/// Georgian local transcription with GigaAM Multilingual v2, on the same
/// transcribe.cpp runtime and token grouping as `GeorgianEngine`.
///
/// It cuts audio differently. This model sometimes returns nothing at all for a
/// window full of speech, while the same audio cut somewhere else transcribes
/// fine. So pieces are cut at pauses, and a piece that contains sound but
/// yields too little text is split and decoded again.
actor GeorgianGigaAMEngine: TranscriptionEngine {
    private static let minimumCutSamples = 8 * 16_000
    private static let maximumPieceSamples = 15 * 16_000
    private static let readBatchSamples = 60 * 16_000
    /// Below this a piece is taken as it is, because shorter halves give the
    /// model too little to work with.
    private static let minimumSplitSamples = 3 * 16_000
    /// Speech that transcribed properly has more letters than this.
    private static let minimumLettersPerSecond = 6.0

    nonisolated let name = "georgian-gigaam"
    nonisolated let model: String
    nonisolated let input: TranscriptionInput = .perTrack

    private let modelStore: GeorgianModelStore
    private let runtime: any GeorgianRuntime
    private let languagePolicy: TranscriptionLanguagePolicy
    private let progress: @Sendable (GeorgianEngine.Progress) -> Void

    init(
        modelStore: GeorgianModelStore = .gigaAM(),
        runtime: any GeorgianRuntime = GeorgianCPPRuntime(language: "ka"),
        progress: @escaping @Sendable (GeorgianEngine.Progress) -> Void = { _ in }
    ) {
        self.modelStore = modelStore
        self.runtime = runtime
        languagePolicy = Config.transcriptionLanguagePolicy(for: "georgian-gigaam")
        self.progress = progress
        model = modelStore.manifest.id
    }

    func prepare() async throws {
        try languagePolicy.validate(engine: name, model: model)
        let modelURL = try await modelStore.download { [progress] update in
            progress(.downloading(update))
        }
        try await runtime.prepare(model: modelURL)
    }

    func transcribe(_ audio: URL) async throws -> [TranscriptSegment] {
        let reader: WhisperPCMReader
        do {
            reader = try WhisperPCMReader(audio: audio, maximumSamples: Self.readBatchSamples)
        } catch {
            throw GeorgianEngine.EngineError.unreadableAudio(audio, error)
        }

        var result: [TranscriptSegment] = []
        var buffer: [Float] = []
        // Where the next piece starts in the buffer, and in the whole track.
        var cursor = 0
        var processed = 0
        var reachedEnd = false
        while true {
            try Task.checkCancellation()
            while !reachedEnd, buffer.count - cursor <= Self.maximumPieceSamples {
                do {
                    guard let batch = try reader.nextChunk() else {
                        reachedEnd = true
                        break
                    }
                    // Dropping used samples once per batch, not once per piece,
                    // keeps a long track from being copied over and over.
                    buffer.removeFirst(cursor)
                    cursor = 0
                    buffer.append(contentsOf: batch)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw GeorgianEngine.EngineError.unreadableAudio(audio, error)
                }
            }
            guard cursor < buffer.count else { break }

            let end = buffer.count - cursor > Self.maximumPieceSamples
                ? PauseCutter.quietestPoint(
                    in: buffer[(cursor + Self.minimumCutSamples)..<(cursor + Self.maximumPieceSamples)])
                : buffer.count
            let piece = Array(buffer[cursor..<end])
            // A tail shorter than one STFT window would be rejected as too short.
            if piece.count >= GeorgianEngine.minimumSamples {
                result += try await decode(piece, startingAt: processed)
            }
            cursor = end
            processed += piece.count
            let total = max(reader.estimatedSampleCount, processed)
            progress(.transcribing(min(1, Double(processed) / Double(total))))
        }
        progress(.transcribing(1))
        return result
    }

    func release() async { await runtime.release() }

    /// Decodes one piece, and decodes it again in two halves when it holds
    /// sound but came back nearly blank. Segment times are on the track's
    /// timeline.
    private func decode(_ piece: [Float], startingAt offset: Int) async throws -> [TranscriptSegment] {
        try Task.checkCancellation()
        let pieceStart = Double(offset) / 16_000
        let first: [TranscriptSegment] = try await runtime.transcribe(samples: piece).compactMap {
            let text = $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return .init(start: pieceStart + $0.start, end: pieceStart + $0.end, text: text)
        }

        let seconds = Double(piece.count) / 16_000
        // A silent piece is not retried, so a muted microphone stays cheap.
        guard piece.count >= Self.minimumSplitSamples,
              Double(Self.letterCount(first)) / seconds < Self.minimumLettersPerSecond,
              piece.contains(where: { abs($0) >= AudioLevel.speechThreshold })
        else { return first }

        let cut = PauseCutter.quietestPoint(in: piece[(piece.count * 3 / 10)..<(piece.count * 7 / 10)])
        var halves = try await decode(Array(piece[..<cut]), startingAt: offset)
        halves += try await decode(Array(piece[cut...]), startingAt: offset + cut)
        return Self.letterCount(halves) > Self.letterCount(first) ? halves : first
    }

    private static func letterCount(_ segments: [TranscriptSegment]) -> Int {
        segments.reduce(0) { total, segment in
            total + segment.text.count { $0.isLetter || $0.isNumber }
        }
    }
}
