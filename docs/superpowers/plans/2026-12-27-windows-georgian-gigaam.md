# Georgian (GigaAM) on Windows Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The Windows app offers `georgian-gigaam` with the Mac's model, cutting and retry.

**Architecture:** The bundled transcribe.cpp moves from 0.1.3 to 0.6.0 for every local engine. A pure `PauseCutter` in `Amanu.Core` finds cut points; `PauseCutTranscriber` in `Amanu.App` cuts a WAV into pieces, decodes them through a delegate and retries near-blank ones level by level. `LocalTranscriptionEngine` supplies the delegate.

**Tech Stack:** C#/.NET 10, WPF, NAudio, xUnit, PowerShell 7, CMake/MSVC.

**Spec:** `docs/specs/2026-12-27-windows-georgian-gigaam-design.md`

## Global Constraints

- Engine id `georgian-gigaam`, shown as `Georgian (GigaAM)`; `georgian` is shown as `Georgian (NeMo)`, id unchanged.
- Order everywhere: `parakeet`, `whisper`, `georgian-gigaam`, `georgian`. Default stays `parakeet`.
- Model: `gigaam-multilingual-v2-e2e-rnnt-Q8_0.gguf`, revision `900498822f139362454a97a487a9e9778ca57b01`, 827548800 bytes, SHA-256 `7918692c4479aef98a73df426df7d0487919676880f5ce667d8c484413cfaf03`.
- 16 kHz: window 3200 samples, step 800, every 4th sample; cut 8 to 15 s; retry under 6 letters/s, from 3 s, peak at least 0.01; under 320 samples is skipped.
- Shown text is in English and Russian. No em dash in new English text.
- The running copy in `windows/artifacts/local` and its config are not touched.

## Review Focus

1. A decoder answer missing for one piece: the transcription fails, it is not read as a blank piece.
2. A tail under 20 ms: skipped, because the runtime rejects it and would fail the track.
3. An empty or silent track: no text, one decode at most per piece.
4. A noisy track with no speech: retries stop at 3 seconds.
5. A config that says `gigaam`: stays local and does not become `georgian-gigaam`.

---

### Task 1: transcribe.cpp 0.6.0

**Files:** Modify `windows/scripts/Build-LocalRuntime.ps1`, `windows/patches/transcribe-cli-init-backends.patch`, `windows/patches/transcribe-cli-unicode-paths.patch`.

**Interfaces:** Produces `local-runtime/transcribe-cli.exe` with the same flags the app passes today.

- [ ] Redo both patches against tag `v0.6.0`. The batch list is now opened in `examples/cli/asr.cpp`, `main` is still in `main.cpp`, the WAV open in `examples/common/wav.cpp`.
- [ ] Pin `v0.6.0` and `fcdf11ce393741db1bf7a84c9d3b6d74c6684866`; copy the licences of miniz and Silero VAD, which 0.6.0 links in, beside the existing two.
- [ ] Run `Build-LocalRuntime.ps1 -PublishDirectory <scratch>`. Expected: `Native CPU dispatch and ordinary CLI initialization verified.` and `Native Unicode runtime ... verified (6 cases).`
- [ ] Run Parakeet, `georgian` and `georgian-fc` on the same WAV with both runtimes and compare text and timings.
- [ ] Commit.

### Task 2: Engine id, model and names

**Files:** Modify `AppSettings.cs`, `SettingsSchema.cs`, `LocalModels.cs`, `ProcessingPolicy.cs`, `AnalyticsPolicy.cs` in `Amanu.Core`; `ProcessingCoordinator.cs`, `AmanuRuntime.cs` in `Amanu.App`. Test: `ProcessingContractTests.cs`, `SetupChoiceTests.cs`, `AppSettingsStoreTests.cs`, `AnalyticsPolicyTests.cs`.

**Interfaces:** Produces `TranscriptionSettings.LocalEngines == ["parakeet", "whisper", "georgian-gigaam", "georgian"]` and `ModelCatalog.Models["georgian-gigaam"]`.

- [ ] Failing tests: the list and its order; catalogue file name, size, hash and pinned revision; both display names; `Plan("georgian-gigaam", …)` is local with a key present and unusable without the model; `SetupChoice.Read` selects its card; a saved `georgian-gigaam` loads unchanged; `gigaam` still becomes the fallback.
- [ ] Implement, run `Amanu.Core.Tests`, commit with Task 3.

### Task 3: Cutting and retry

**Files:** Create `windows/src/Amanu.Core/Processing/PauseCutter.cs`, `windows/src/Amanu.App/PauseCutTranscriber.cs`. Modify `TranscriptionServices.cs`. Test: `Amanu.Core.Tests/PauseCutterTests.cs`, `Amanu.Live.Tests/PauseCutTranscriberTests.cs`.

**Interfaces:**
- `public static int PauseCutter.QuietestPoint(ReadOnlySpan<float> samples)`: offset in the span of the centre of the quietest window, first wins a tie, the midpoint when shorter than a window.
- `internal static Task<IReadOnlyList<TranscriptSegment>> PauseCutTranscriber.TranscribeAsync(string wave, string directory, Func<IReadOnlyList<string>, CancellationToken, Task<IReadOnlyList<string>>> decode, CancellationToken cancellationToken)`: segments on the track's timeline with no speaker. `decode` gets paths and answers one text per path, in order.

- [ ] Failing tests, mirroring `GeorgianGigaAMEngineTests.swift`: cuts in pauses and covers every sample once; 3 s and 15 s are one piece; a blank loud piece is split and both halves kept; nothing under 3 s is split; halves with no more letters are dropped; a silent track is decoded once per piece; 6 letters a second is final; all retries of one level arrive in one `decode` call; a tail under 320 samples is skipped; an empty track never calls `decode`; a decoder failure passes through; cancelling stops before the retry.
- [ ] Implement. In `LocalTranscriptionEngine`, `georgian-gigaam` runs `--batch … --batch-jsonl --language ka` through the existing backend choice, and throws the existing "answered for N of M pieces" failure when a piece has no answer.
- [ ] Run `Amanu.Core.Tests` and `Amanu.Live.Tests`, commit.

### Task 4: Screens and documents

**Files:** Modify `SetupForm.cs`, `Ui.cs`, `README.md`, `PRIVACY.md`, `windows/README.md`, `windows/RELEASE_NOTES.md` if it lists engines.

**Interfaces:** `Ui.Cards(int columns, params RadioButton[] cards)` beside the existing one-row overload.

- [ ] Fourth card: `Georgian (GigaAM)`, "Best Georgian accuracy · about 830 MB" / «Точнее всего для грузинского · около 830 МБ», ahead of NeMo. Two rows of two.
- [ ] Render the setup window in English and Russian and look at both.
- [ ] Update the documents, commit.

### Task 5: Prove it and ship

- [ ] Run GigaAM on Georgian speech through `LocalTranscriptionEngine` with the new runtime. Expected: Georgian text, no blank stretch where there is speech.
- [ ] `Build-Release.ps1 -Version 0.6.8`. Expected: installer, portable ZIP and `SHA256SUMS` in `windows/artifacts/release`.
- [ ] One review of the whole branch by a fresh reviewer; fix what is right.
- [ ] Push `georgian-engine`.
