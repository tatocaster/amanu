import AVFoundation
import Foundation
import Testing
@testable import amanu

struct GeorgianEngineTests {
    @Test("Long recordings are kept inside the 20-second chunks the engine decodes")
    func longAudioIsChunkedAndOffset() async throws {
        let audio = try makeAudio(seconds: 45)
        let store = try fixtureStore()
        let runtime = RecordingGeorgianRuntime()
        let engine = GeorgianEngine(
            modelStore: store,
            runtime: runtime,
            chunkDuration: 20)

        try await engine.prepare()
        let segments = try await engine.transcribe(audio)

        #expect(engine.name == "georgian")
        #expect(engine.model == "georgian-nemo-q8_0")
        #expect(engine.input.metadataName == "per-track")
        #expect(await runtime.sampleCounts == [320_000, 320_000, 80_000])
        #expect(segments.map(\.start) == [0, 20, 40])
        #expect(segments.map(\.end) == [20, 40, 45])
        #expect(segments.map(\.text) == ["фрагмент", "фрагмент", "фрагмент"])
    }

    @Test("The default stays at 20-second chunks even when the runtime offers long form")
    func defaultChunkingIgnoresLongForm() async throws {
        let audio = try makeAudio(seconds: 45)
        let store = try fixtureStore()
        let runtime = RecordingGeorgianRuntime(caps: .longForm)
        let engine = GeorgianEngine(modelStore: store, runtime: runtime)

        try await engine.prepare()
        _ = try await engine.transcribe(audio)

        #expect(await runtime.sampleCounts == [320_000, 320_000, 80_000])
    }

    @Test("Opting out of chunking hands a long-form runtime the whole recording")
    func longFormPassesWholeTrack() async throws {
        let audio = try makeAudio(seconds: 45)
        let store = try fixtureStore()
        let runtime = RecordingGeorgianRuntime(caps: .longForm)
        let engine = GeorgianEngine(modelStore: store, runtime: runtime, chunkDuration: nil)

        try await engine.prepare()
        let segments = try await engine.transcribe(audio)

        #expect(await runtime.sampleCounts == [720_000])
        #expect(segments.map(\.start) == [0])
        #expect(segments.map(\.end) == [45])
    }

    @Test("Without a chunk duration a bounded runtime is chunked at its own limit")
    func boundedRuntimeChunksAtItsLimit() async throws {
        let audio = try makeAudio(seconds: 45)
        let store = try fixtureStore()
        let runtime = RecordingGeorgianRuntime(caps: .chunked(maxAudioSeconds: 20))
        let engine = GeorgianEngine(modelStore: store, runtime: runtime, chunkDuration: nil)

        try await engine.prepare()
        let segments = try await engine.transcribe(audio)

        #expect(await runtime.sampleCounts == [320_000, 320_000, 80_000])
        #expect(segments.map(\.start) == [0, 20, 40])
        #expect(segments.map(\.end) == [20, 40, 45])
    }

    @Test("Sub-20 ms trailing chunks are skipped instead of failing the track")
    func shortTrailingChunkIsSkipped() async throws {
        // 20 seconds + 203 samples (12.7 ms): transcribe.cpp 0.6.0 rejects the
        // tail as too short, which used to fail the whole track.
        let audio = try makeAudio(samples: 320_203)
        let store = try fixtureStore()
        let runtime = RecordingGeorgianRuntime()
        let engine = GeorgianEngine(modelStore: store, runtime: runtime)

        try await engine.prepare()
        let segments = try await engine.transcribe(audio)

        #expect(await runtime.sampleCounts == [320_000])
        #expect(segments.count == 1)
    }

    @Test("Audio shorter than 20 ms returns no segments without calling the runtime")
    func sub20msTrackReturnsEmpty() async throws {
        let audio = try makeAudio(samples: 203)
        let store = try fixtureStore()
        let runtime = RecordingGeorgianRuntime()
        let engine = GeorgianEngine(modelStore: store, runtime: runtime)

        try await engine.prepare()
        let segments = try await engine.transcribe(audio)

        #expect(await runtime.sampleCounts.isEmpty)
        #expect(segments.isEmpty)
    }

    @Test("SentencePiece token timings group into timed segments on punctuation and silence gaps")
    func tokenTimingsGroupIntoSegments() {
        let tokens: [GeorgianToken] = [
            .init(start: 0.20, end: 0.24, text: "▁გა"),
            .init(start: 0.24, end: 0.36, text: "მარჯობა"),
            .init(start: 0.36, end: 0.40, text: "!"),
            .init(start: 0.60, end: 0.72, text: "▁როგორ"),
            .init(start: 0.80, end: 0.96, text: "▁ხარ"),
            // A 2.5 s pause without terminal punctuation still starts a new segment.
            .init(start: 3.46, end: 3.60, text: "▁კარ"),
            .init(start: 3.60, end: 3.80, text: "გად"),
            // A standalone SentencePiece space token still separates the next word.
            .init(start: 3.82, end: 3.84, text: "▁"),
            .init(start: 3.84, end: 3.96, text: "მუშაობს"),
            .init(start: 3.96, end: 4.00, text: "."),
        ]

        let segments = GeorgianEngine.segments(from: tokens)

        #expect(segments.map(\.text) == ["გამარჯობა!", "როგორ ხარ", "კარგად მუშაობს."])
        #expect(segments.map(\.start) == [0.20, 0.60, 3.46])
        #expect(segments.map(\.end) == [0.40, 0.96, 4.00])
    }

    @Test("Delayed punctuation after a long pause does not merge separate turns or stretch end times")
    func delayedPunctuationPreservesPause() {
        let delayedComma = GeorgianEngine.segments(from: [
            .init(start: 0.00, end: 0.04, text: "▁კი"),
            .init(start: 49.00, end: 49.04, text: ","),
            .init(start: 49.04, end: 49.08, text: "▁არა"),
        ])
        #expect(delayedComma.map(\.text) == ["კი,", "არა"])
        #expect(delayedComma.first?.end == 0.04)
        #expect(delayedComma.last?.start == 49.04)

        let delayedPeriod = GeorgianEngine.segments(from: [
            .init(start: 0.00, end: 0.04, text: "▁კი"),
            .init(start: 49.00, end: 49.04, text: "."),
            .init(start: 49.04, end: 49.08, text: "▁არა"),
        ])
        #expect(delayedPeriod.map(\.text) == ["კი.", "არა"])
        #expect(delayedPeriod.first?.end == 0.04)
        #expect(delayedPeriod.last?.start == 49.04)

        let nearbyComma = GeorgianEngine.segments(from: [
            .init(start: 0.00, end: 0.04, text: "▁კი"),
            .init(start: 0.04, end: 0.08, text: ","),
            .init(start: 0.12, end: 0.20, text: "▁არა"),
        ])
        #expect(nearbyComma.map(\.text) == ["კი, არა"])
        #expect(nearbyComma.first?.start == 0.00)
        #expect(nearbyComma.first?.end == 0.20)
    }

    @Test("Georgian runtime failures remain retryable")
    func runtimeFailureIsRetryable() async throws {
        let engine = GeorgianEngine(
            modelStore: try fixtureStore(),
            runtime: FailingGeorgianRuntime())
        try await engine.prepare()

        await #expect(throws: GeorgianRuntimeFixtureError.self) {
            try await engine.transcribe(try makeAudio(seconds: 0.1))
        }
    }

    private func fixtureStore() throws -> GeorgianModelStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("amanu-georgian-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let payload = Data("model".utf8)
        let manifest = GeorgianModelStore.Manifest(
            id: "georgian-nemo-q8_0",
            fileName: "model.gguf",
            revision: "fixture",
            downloadURL: URL(string: "https://example.test/model.gguf")!,
            expectedBytes: Int64(payload.count),
            sha256: "9372c470eeadd5ecd9c3c74c2b3cb633f8e2f2fad799250a0f70d652b6b825e4")
        try payload.write(to: directory.appendingPathComponent(manifest.fileName))
        return GeorgianModelStore(directory: directory, manifest: manifest) { _, _, _ in
            Issue.record("an installed verified Georgian model must not download")
        }
    }

    private func makeAudio(seconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("amanu-georgian-audio-\(UUID().uuidString).caf")
        try TestAudio.write(to: url, seconds: seconds, sampleRate: 16_000) { _, _ in 0.2 }
        return url
    }

    private func makeAudio(samples: Int) throws -> URL {
        try makeAudio(seconds: Double(samples) / 16_000)
    }
}

private struct GeorgianRuntimeFixtureError: Error {}

private actor RecordingGeorgianRuntime: GeorgianRuntime {
    let caps: GeorgianCapabilities
    private(set) var sampleCounts: [Int] = []

    init(caps: GeorgianCapabilities = .longForm) {
        self.caps = caps
    }

    func prepare(model: URL) async throws {}
    func capabilities() async -> GeorgianCapabilities { caps }
    func transcribe(samples: [Float]) async throws -> [TranscriptSegment] {
        sampleCounts.append(samples.count)
        return [.init(start: 0, end: Double(samples.count) / 16_000, text: "фрагмент")]
    }
    func release() async {}
}

private actor FailingGeorgianRuntime: GeorgianRuntime {
    func prepare(model: URL) async throws {}
    func capabilities() async -> GeorgianCapabilities { .longForm }
    func transcribe(samples: [Float]) async throws -> [TranscriptSegment] {
        throw GeorgianRuntimeFixtureError()
    }
    func release() async {}
}
