import Foundation
import Testing
@testable import amanu

struct GeorgianGigaAMEngineTests {
    @Test("The engine is named apart from the NeMo one and records its own model")
    func identity() throws {
        let engine = GeorgianGigaAMEngine(
            modelStore: try fixtureStore(), runtime: ScriptedRuntime { _, _ in [] })

        #expect(engine.name == "georgian-gigaam")
        #expect(engine.model == GeorgianModelStore.gigaAMManifest.id)
        #expect(engine.input.metadataName == "per-track")
    }

    @Test("Long audio is cut in its pauses and every sample is decoded once")
    func cutsAtPauses() async throws {
        let audio = try makeAudio(seconds: 40) { frame in
            (192_000..<196_800).contains(frame) || (400_000..<404_800).contains(frame) ? 0 : 0.2
        }
        let runtime = ScriptedRuntime { _, samples in Self.dense(samples) }

        let segments = try await run(audio, runtime)

        let counts = await runtime.counts
        #expect(counts.count == 3)
        #expect(counts.reduce(0, +) == 640_000)
        let firstCut = counts[0]
        let secondCut = counts[0] + counts[1]
        #expect(firstCut >= 192_000 && firstCut <= 196_800)
        #expect(secondCut >= 400_000 && secondCut <= 404_800)
        #expect(segments.map(\.start) == [0, Double(firstCut) / 16_000, Double(secondCut) / 16_000])
        #expect(segments.last?.end == 40)
    }

    @Test("A track longer than one read batch is still decoded once from end to end")
    func decodesAcrossReadBatches() async throws {
        let audio = try makeAudio(seconds: 150) { _ in 0.2 }
        let runtime = ScriptedRuntime { _, samples in Self.dense(samples) }

        let segments = try await run(audio, runtime)

        let counts = await runtime.counts
        #expect(counts.reduce(0, +) == 2_400_000)
        #expect(counts.allSatisfy { $0 <= 240_000 })
        for (segment, next) in zip(segments, segments.dropFirst()) {
            #expect(abs(segment.end - next.start) < 0.000_1)
        }
        #expect(segments.last?.end == 150)
    }

    @Test("Audio of 15 seconds or less is one piece", arguments: [3.0, 15.0])
    func shortAudioIsOnePiece(seconds: Double) async throws {
        let audio = try makeAudio(seconds: seconds) { _ in 0.2 }
        let runtime = ScriptedRuntime { _, samples in Self.dense(samples) }

        _ = try await run(audio, runtime)

        #expect(await runtime.counts == [Int(seconds * 16_000)])
    }

    @Test("A loud piece that comes back blank is split and both halves are kept")
    func blankPieceIsSplit() async throws {
        let audio = try makeAudio(seconds: 14) { frame in
            (112_000..<116_800).contains(frame) ? 0 : 0.2
        }
        let runtime = ScriptedRuntime { call, samples in
            switch call {
            case 0: return []
            case 1: return Self.dense(samples, "ა")
            default: return Self.dense(samples, "ბ")
            }
        }

        let segments = try await run(audio, runtime)

        let counts = await runtime.counts
        try #require(counts.count == 3)
        #expect(counts[0] == 224_000)
        #expect(counts[1] + counts[2] == 224_000)
        #expect(counts[1] >= 112_000 && counts[1] <= 116_800)
        #expect(segments.map { String($0.text.prefix(1)) } == ["ა", "ბ"])
        #expect(segments.map(\.start) == [0, Double(counts[1]) / 16_000])
        #expect(segments.map(\.end) == [Double(counts[1]) / 16_000, 14])
    }

    @Test("Blank halves are split again, but nothing under 3 seconds is split")
    func splittingStopsAtThreeSeconds() async throws {
        let audio = try makeAudio(seconds: 14) { _ in 0.2 }
        let runtime = ScriptedRuntime { _, _ in [] }

        let segments = try await run(audio, runtime)

        #expect(segments.isEmpty)
        // Replay the decode order as a tree: a piece of 3 s or more has its
        // two halves decoded next, a shorter one has none.
        let counts = await runtime.counts
        var index = 0
        func walk() {
            guard index < counts.count else {
                Issue.record("a piece of 3 s or more was not split")
                return
            }
            let count = counts[index]
            index += 1
            guard count >= 48_000 else { return }
            let left = index < counts.count ? counts[index] : 0
            walk()
            let right = index < counts.count ? counts[index] : 0
            walk()
            #expect(left + right == count)
        }
        walk()
        #expect(index == counts.count)
        #expect(counts.count > 3)
    }

    @Test("Halves with no more letters than the whole leave the whole piece's text")
    func worseHalvesAreDropped() async throws {
        // The pause in the middle leaves two halves too short to split again.
        let audio = try makeAudio(seconds: 5) { frame in
            (38_400..<41_600).contains(frame) ? 0 : 0.2
        }
        let runtime = ScriptedRuntime { call, _ in
            call == 0
                ? [.init(start: 1, end: 2, text: " აბგდ ")]
                : [.init(start: 0, end: 1, text: "აბ.")]
        }

        let segments = try await run(audio, runtime)

        #expect(segments.map(\.text) == ["აბგდ"])
        #expect(segments.map(\.start) == [1])
        #expect(await runtime.counts.count == 3)
    }

    @Test("A silent track costs one decode per piece and gives no text")
    func silentTrackIsNotRetried() async throws {
        let audio = try makeAudio(seconds: 40) { _ in 0 }
        let runtime = ScriptedRuntime { _, _ in [] }

        let segments = try await run(audio, runtime)

        #expect(segments.isEmpty)
        // Silence cuts at the first window, 8.1 s in, until 15 s or less is left.
        #expect(await runtime.counts == [129_600, 129_600, 129_600, 129_600, 121_600])
    }

    @Test("A piece with 6 letters a second is not retried")
    func densePieceIsFinal() async throws {
        let audio = try makeAudio(seconds: 5) { _ in 0.2 }
        let runtime = ScriptedRuntime { _, _ in
            [.init(start: 0, end: 5, text: String(repeating: "ა", count: 30))]
        }

        _ = try await run(audio, runtime)

        #expect(await runtime.counts == [80_000])
    }

    @Test("A runtime failure passes through")
    func runtimeFailurePassesThrough() async throws {
        let audio = try makeAudio(seconds: 1) { _ in 0.2 }
        let runtime = ScriptedRuntime { _, _ in throw FixtureError() }

        await #expect(throws: FixtureError.self) {
            _ = try await run(audio, runtime)
        }
    }

    @Test("An unreadable file is reported as unreadable audio")
    func unreadableAudio() async throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("amanu-gigaam-missing-\(UUID().uuidString).caf")
        let runtime = ScriptedRuntime { _, _ in [] }

        do {
            _ = try await run(missing, runtime)
            Issue.record("a missing file must not transcribe")
        } catch GeorgianEngine.EngineError.unreadableAudio {
        }
    }

    @Test("Cancelling mid-track stops before the next piece")
    func cancellationStopsBetweenPieces() async throws {
        let audio = try makeAudio(seconds: 40) { _ in 0.2 }
        // The runtime cancels the task it is running in, so the cancellation
        // always arrives in the middle of the first decode.
        let runtime = ScriptedRuntime { _, samples in
            withUnsafeCurrentTask { $0?.cancel() }
            return Self.dense(samples)
        }

        await #expect(throws: CancellationError.self) {
            try await Task { _ = try await run(audio, runtime) }.value
        }
        #expect(await runtime.counts.count == 1)
    }

    @Test("Cancelling stops before a retry")
    func cancellationStopsBetweenRetries() async throws {
        let audio = try makeAudio(seconds: 14) { _ in 0.2 }
        let runtime = ScriptedRuntime { _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return []
        }

        await #expect(throws: CancellationError.self) {
            try await Task { _ = try await run(audio, runtime) }.value
        }
        #expect(await runtime.counts.count == 1)
    }

    /// One segment over the whole piece, with enough letters that the engine
    /// does not ask again.
    private static func dense(_ samples: [Float], _ letter: String = "ა") -> [TranscriptSegment] {
        let seconds = Double(samples.count) / 16_000
        return [.init(
            start: 0, end: seconds,
            text: String(repeating: letter, count: Int(seconds * 6) + 1))]
    }

    private func run(_ audio: URL, _ runtime: ScriptedRuntime) async throws -> [TranscriptSegment] {
        let engine = GeorgianGigaAMEngine(modelStore: try fixtureStore(), runtime: runtime)
        return try await engine.transcribe(audio)
    }

    private func fixtureStore() throws -> GeorgianModelStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("amanu-gigaam-engine-\(UUID().uuidString)")
        return GeorgianModelStore(
            directory: directory, manifest: GeorgianModelStore.gigaAMManifest
        ) { _, _, _ in Issue.record("transcribing must not download") }
    }

    private func makeAudio(seconds: Double, sample: (Int) -> Float) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("amanu-gigaam-audio-\(UUID().uuidString).caf")
        try TestAudio.write(to: url, seconds: seconds, sampleRate: 16_000) { _, frame in sample(frame) }
        return url
    }
}

private struct FixtureError: Error {}

private actor ScriptedRuntime: GeorgianRuntime {
    private let answer: @Sendable (Int, [Float]) throws -> [TranscriptSegment]
    private(set) var counts: [Int] = []

    init(_ answer: @escaping @Sendable (Int, [Float]) throws -> [TranscriptSegment]) {
        self.answer = answer
    }

    func prepare(model: URL) async throws {}
    func capabilities() async -> GeorgianCapabilities { .longForm }
    func transcribe(samples: [Float]) async throws -> [TranscriptSegment] {
        counts.append(samples.count)
        return try answer(counts.count - 1, samples)
    }
    func release() async {}
}
