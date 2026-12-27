# Georgian GigaAM Engine Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add GigaAM Multilingual v2 as a second Georgian engine on macOS and
make it the default Georgian engine.

**Architecture:** A new actor, `GeorgianGigaAMEngine`, uses the existing
`GeorgianRuntime` protocol and the existing token grouping. It differs from
`GeorgianEngine` in how it cuts audio: at pauses, with a retry for pieces that
come back blank. `GeorgianEngine` itself does not change behaviour. The wiring
follows every place that already names `georgian`.

**Tech Stack:** Swift 6 / SwiftPM, swift-testing, AppKit, CTranscribe 0.6.0.

**Spec:** `docs/specs/2026-12-27-georgian-gigaam-engine-design.md`

## Global Constraints

- Engine id `georgian-gigaam`. Display name `Georgian (GigaAM)`. The engine
  `georgian` keeps its id and is displayed as `Georgian (NeMo)` everywhere.
- In every list and row of cards GigaAM comes directly before NeMo.
- Manifest, verbatim:
  - id `gigaam-multilingual-v2-e2e-rnnt-q8_0`
  - fileName `gigaam-multilingual-v2-e2e-rnnt-Q8_0.gguf`
  - revision `900498822f139362454a97a487a9e9778ca57b01`
  - downloadURL `https://huggingface.co/handy-computer/gigaam-multilingual-v2-e2e-rnnt-gguf/resolve/900498822f139362454a97a487a9e9778ca57b01/gigaam-multilingual-v2-e2e-rnnt-Q8_0.gguf?download=true`
  - expectedBytes `827_548_800`
  - sha256 `7918692c4479aef98a73df426df7d0487919676880f5ce667d8c484413cfaf03`
- Model directory: `~/Library/Application Support/amanu/models/georgian-gigaam`.
- Language hint passed to the runtime: `ka`. The NeMo engine keeps `nil`.
- Card detail: `Best on Georgian, Georgian only · about 830 MB` /
  `Лучшая для грузинского, только грузинский · около 830 МБ`.
- `Package.swift`, live transcription, `windows/`, past release notes and the
  factory defaults are not touched. A saved `gigaam` still resolves as today.
- Comments explain why, in full sentences. No em dashes in new text.
- Test command: `swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`

## Review Focus

1. **A blank piece in the middle of a meeting** must be retried, never dropped.
2. **A silent microphone track** must cost one decode per piece and give no text.
3. **A sparse piece whose halves are no better** must keep the first result and
   must not loop or duplicate text.
4. **Cancelling mid-track** must stop between pieces and between retries.
5. **Deleting one Georgian model** must not switch off the other engine.

Items 1 to 4 are tested in Task 1, item 5 in Task 2.

---

### Task 1: The engine

**Files:**
- Create: `Sources/amanu/Transcription/PauseCutter.swift`
- Create: `Sources/amanu/Transcription/GeorgianGigaAMEngine.swift`
- Modify: `Sources/amanu/Transcription/GeorgianEngine.swift` (runtime only)
- Modify: `Sources/amanu/Transcription/GeorgianModelStore.swift`
- Test: `Tests/amanuTests/Transcription/PauseCutterTests.swift`
- Test: `Tests/amanuTests/Transcription/GeorgianGigaAMEngineTests.swift`
- Test: `Tests/amanuTests/Transcription/GeorgianModelStoreTests.swift`
- Test: `Tests/amanuTests/Transcription/GeorgianRealModelTests.swift`

**Interfaces:**
- Consumes: `GeorgianRuntime`, `GeorgianEngine.segments(from:)`,
  `GeorgianEngine.EngineError`, `GeorgianEngine.Progress`,
  `GeorgianEngine.minimumSamples`, `WhisperPCMReader`,
  `AudioLevel.speechThreshold`.
- Produces:
  - `GeorgianModelStore.gigaAMManifest: Manifest`
  - `GeorgianModelStore.gigaAMAdvertisedDownloadBytes: Int64`
  - `static func GeorgianModelStore.gigaAM() -> GeorgianModelStore`
  - `actor GeorgianGigaAMEngine: TranscriptionEngine` with
    `init(modelStore: GeorgianModelStore = .gigaAM(), runtime: any GeorgianRuntime = GeorgianCPPRuntime(language: "ka"), progress: @escaping @Sendable (GeorgianEngine.Progress) -> Void = { _ in })`
  - `enum PauseCutter { static func quietestPoint(in samples: ArraySlice<Float>) -> Int }`,
    which returns an index in the slice's own index space.

- [ ] **Step 1: Write failing tests for `PauseCutter`**
  - 10 s of a 0.2 amplitude tone with a 300 ms gap of zeros starting at 6.0 s:
    the result is within 6.0 to 6.3 s.
  - The same through a slice that starts at a non-zero index: the index is
    absolute, not relative to the slice.
  - A slice shorter than 200 ms returns its midpoint.
- [ ] **Step 2: Implement `PauseCutter.quietestPoint`.** Lowest sum of squares
  over a 3,200-sample window, moved 800 samples at a time, reading every 4th
  sample. Returns the centre of that window; the first one wins a tie.
- [ ] **Step 3: Write failing manifest tests.** Every manifest value above, and
  `GeorgianModelStore.gigaAM().directory.path` ends in
  `amanu/models/georgian-gigaam`. The default store's tests stay as they are.
- [ ] **Step 4: Implement the manifest and the `gigaAM()` factory.**
- [ ] **Step 5: Write failing engine tests** with a scripted fake runtime that
  records sample counts and answers from a closure:
  - `name == "georgian-gigaam"`, `model` is the manifest id, input per track.
  - 40 s of tone with 300 ms gaps at 12 s and 25 s: the pieces are cut inside
    those gaps, every sample is decoded exactly once, and segment times are
    offset by each piece's start.
  - Audio of 15 s or less is one piece.
  - A 14 s loud piece answered with no text is split, and the text of both
    halves is returned in order with the right offsets.
  - Halves that are also blank are split again, and never below 3 s.
  - Halves with no more letters than the whole: the whole piece's segments are
    returned once.
  - 40 s of zeros: exactly one decode per piece and no segments.
  - A piece at 6 or more letters per second is not retried.
  - A failing runtime's error passes through. An unreadable file throws
    `GeorgianEngine.EngineError.unreadableAudio`.
  - Cancelling the task while the runtime is decoding throws
    `CancellationError` and no further piece is decoded.
- [ ] **Step 6: Implement.** Make `GeorgianCPPRuntime` internal with
  `init(language: String? = nil)`, used for `params.language` and kept alive for
  the call. In the engine, read through `WhisperPCMReader` into a buffer that
  never holds more than one batch plus one piece. While over 15 s is buffered,
  cut at `quietestPoint` between 8 s and 15 s; at the end of the file decode
  what is left. The decode-and-retry rule is recursive:

```swift
// pieces under 3 s, silent pieces and dense enough pieces are final
let first = try await runtime.transcribe(samples: piece)
guard seconds >= 3, peak >= AudioLevel.speechThreshold,
      letters(first) / seconds < 6 else { return first }
// split between 30% and 70% of the piece, decode both halves the same way,
// keep the halves only if together they have more letters than `first`
```

  Letters are `isLetter || isNumber` characters. Check for cancellation before
  every decode. Skip pieces under `GeorgianEngine.minimumSamples`. Report
  progress the way `GeorgianEngine.transcribeChunked` does.
- [ ] **Step 7: Extend the opt-in real-model test.** `AMANU_GEORGIAN_GIGAAM_GGUF`
  and `AMANU_GEORGIAN_AUDIO` enable a second test that runs the new engine,
  expects Georgian script, and writes the text to
  `AMANU_GEORGIAN_OUTPUT` when that is set.
- [ ] **Step 8: Run** the test command with
  `--filter 'PauseCutter|Georgian'`. Expected: all pass.
- [ ] **Step 9: Commit.**

### Task 2: Wire it in

**Files:**
- Modify: `Config.swift`, `Platform.swift`, `Doctor.swift`,
  `Settings/SettingsSchema.swift`, `Setup/SetupProgress.swift`,
  `Sessions/TranscriptVersions.swift`, `Analytics/AnalyticsCatalogue.swift`,
  `Transcription/EngineResolver.swift`, `Transcription/ModelStorage.swift`,
  `Transcription/TranscriptionLanguagePolicy.swift`, `UI/RecordingsWindow.swift`,
  `UI/SettingsWindow.swift`, `UI/SetupForm.swift` (all under `Sources/amanu`)
- Modify: `README.md`, `PRIVACY.md`, `docs/analytics.md`, `docs/old-macs.md`
- Test: the existing suites that name `georgian`

**Interfaces:**
- Consumes: everything Task 1 produces.
- Produces: `ModelStorage.Model.Kind.georgianGigaAM`,
  `ModelStorage.georgianGigaAMModel()`, and the `ModelStorage` init parameter
  `georgianGigaAM: GeorgianModelStore = .gigaAM()`, before `georgian`.

- [ ] **Step 1: Extend the tests first**, wherever `georgian` is asserted:
  - Menu ids: `["parakeet", "whisper", "georgian-gigaam", "georgian", "assemblyai", "openai", "elevenlabs"]`.
  - `RecordingsEngineName`: `Georgian (GigaAM)`, `Georgian (NeMo)`, and
    `gigaam` still `GigaAM`.
  - `EngineResolver.localEngine(named: "georgian-gigaam")` is a
    `GeorgianGigaAMEngine`, and the resolver matrix treats it as local.
  - It is supported on Intel, it is in the settings choices, and a fixed
    language other than `ka` is refused.
  - `EngineVocabularyTests` builds the new engine. Analytics model word:
    `georgian-gigaam`.
  - Storage lists both models with their names. Deleting `georgian` while
    `georgian-gigaam` is chosen returns no updates, and the reverse.
  - The setup window has four cards in the order parakeet, whisper,
    georgian-gigaam, georgian. The new one shows its detail text and has a
    download button.
  - A saved `gigaam` does not resolve to `georgian-gigaam`.
- [ ] **Step 2: Implement** by following each existing `georgian` case. The setup
  form gets its own store and download task, cancelled in `stop()` and counted
  in `localModelDownloading`. The language note "recognises Georgian only"
  covers both engines. Health check size label: `~830 MB`.
- [ ] **Step 3: Docs.** README, PRIVACY, `docs/analytics.md` and
  `docs/old-macs.md` name both engines, the size, the MIT licence, the source
  `handy-computer/gigaam-multilingual-v2-e2e-rnnt-gguf`, and the cutting and
  retry rule in one sentence. Fix the leftover `gigaam` in the README's list of
  engine values. The Windows statements stay true: Windows has no such engine.
- [ ] **Step 4: Run the full suite.** Expected: no failure that the baseline run
  did not have.
- [ ] **Step 5: Commit.**

### Task 3: Prove it (main session)

- [ ] Run the real-model test on the four spoken Georgian recordings and the
  joined clips, and score the output against the trial's numbers.
- [ ] Render the setup window in both languages and appearances. If four cards
  do not fit in one row, use two rows of two.
- [ ] `make app ARCHS=arm64`.
- [ ] Put the already downloaded, checksum-verified model in its folder, then
  set `engine` and `local_engine` to `georgian-gigaam` in this Mac's config and
  run `amanu doctor`.
