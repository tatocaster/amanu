# A second Georgian engine on macOS: GigaAM Multilingual v2

## Intent

Get more accurate transcripts of Georgian meetings. A second Georgian engine
is added and becomes the default one. The current engine (Georgian NeMo) stays,
so both can be run on the same recording and compared.

TinyASR was the first idea. It scores about the same as the current model on
published tests and needs a second runtime built from Rust. GigaAM Multilingual
v2 scores about twice as well and runs on transcribe.cpp 0.6.0, which this
branch already pins.

## Goals, non-goals, anti-goals

- Goal: a local engine `georgian-gigaam`, shown as "Georgian (GigaAM)", usable
  from "Transcribe again", the Settings engine choices and the setup window.
- Goal: the two Georgian engines are easy to tell apart. The current one is
  shown as "Georgian (NeMo)" everywhere, with its id `georgian` unchanged.
- Goal: GigaAM is the default Georgian engine. It is listed ahead of NeMo
  everywhere, and the owner's Mac is switched to it once the new build is in
  place. Not before: an older build reads an unknown engine id as `auto`, which
  may upload to a cloud service.
- Non-goal: the factory default of a fresh install, which stays Parakeet.
- Non-goal: Windows, live transcription, TinyASR, using the model's other 20
  languages.
- Anti-goal: a transcript that silently loses speech. See "The blank window
  problem".

## What was measured

Run on 2026-12-27 on an M4 Max with the pinned 0.6.0 framework and Q8_0 file.
WER is the share of words wrong, lower is better.

| Test | Georgian NeMo, 20 s pieces | GigaAM, 20 s pieces | GigaAM, whole track | GigaAM, cut at pauses with retry |
|---|---|---|---|---|
| 100 FLEURS clips, one at a time | 14.5% | n/a | 6.1% | n/a |
| 4 YouTube recordings, 14 min | 18.3% | 21.5% | 10.9% | 11.6% |
| The 100 clips joined, 19 min | 18.5% | 46.6% | 66.6% | 7.3% |

The joined clips are an artificial worst case: a new voice and room every ten
seconds. The YouTube references are human subtitles, which are not verbatim.
Two of the four recordings were not used while choosing the cutting rule.
Speed with the cutting rule is roughly 65 to 95 times faster than real time.
Not tested: people interrupting each other, and actual meeting recordings.

## The blank window problem

GigaAM sometimes returns nothing at all for a window full of speech. One
20-second piece gave 0 tokens, the same audio cut to 19 s gave 145 and at 22 s
gave 160. A fresh session gives the same result, and other affected audio
behaves the same on CPU and Metal, so it is neither leftover state nor a GPU
fault. The current engine's fixed 20-second pieces lose 12% of the words this
way, and the runtime's own long-form mode loses 64% on the joined clips.

So this engine cuts its own pieces:

- Cut at the quietest 200 ms between 8 and 15 seconds into each piece.
- If a piece that contains sound yields under 6 letters per second (4 tokens
  per second in the trial), split it at its quietest middle point and decode
  both halves, down to 3 seconds. Keep whichever result has more text.
- A silent piece, one whose peak is under `AudioLevel.speechThreshold`, is not
  retried, so a mostly muted microphone track stays fast.

## Approaches

1. **A full local engine beside the current one (picked).** Shows up
   everywhere an engine can be picked, can be the default, and has a download
   button with progress. Costs a fourth card in the setup window.
2. **Only in "Transcribe again".** Less UI, as Windows does for `georgian-fc`.
   It needs a special case, starts an 828 MB download with no button for it,
   and has to be redone if the model wins.
3. **Swap the model inside the current engine.** Smallest change, but there is
   nothing left to compare against.

## Design

- **Model.** `handy-computer/gigaam-multilingual-v2-e2e-rnnt-gguf` at revision
  `900498822f139362454a97a487a9e9778ca57b01`, file
  `gigaam-multilingual-v2-e2e-rnnt-Q8_0.gguf`, 827,548,800 bytes, SHA-256
  `7918692c4479aef98a73df426df7d0487919676880f5ce667d8c484413cfaf03`. MIT
  licence. Stored in `models/georgian-gigaam` through `VerifiedModelStore`.
- **Engine.** Shares the existing Georgian runtime, token grouping and
  cancellation. What differs is the name, the manifest, the cutting rule and
  the language hint, which is `ka`. The NeMo engine's behaviour does not change.
- **Timestamps.** The runtime returns tokens only for this model, and the
  existing token grouping already turns those into timed segments.
- **Comparing.** Right-click a recording, Transcribe again, Georgian (GigaAM).
  The earlier transcript is kept and both are in the version list.
- **Language setting.** A fixed language other than Georgian is refused, as the
  current Georgian engine does.
- **Old configs.** A saved `gigaam` still falls back to the local engine. It
  does not map to this one.
- **Also touched.** Config, engine resolver, platform support, settings
  choices, model storage and deletion, health check, engine names, the tested
  analytics lists, README, PRIVACY and `docs/old-macs.md`, in English and
  Russian where the text is shown.

## Verification

- Tests for the cutting rule, the retry, the silent-piece exception and the
  unchanged NeMo path, using a fake runtime.
- The full `swift test` suite, and `make app ARCHS=arm64`.
- The opt-in real-model test, extended to this model. It includes the blank
  window case: audio that yields nothing in one piece must yield text.
- Setup window rendered in both languages and appearances, to check that four
  cards fit. If they do not, use two rows of two.
- By hand: transcribe one Georgian meeting again with both engines.

## Constraints

- The local `.build` folder still holds transcribe.cpp 0.2.0, which cannot open
  this file. The next build has to fetch the pinned 0.6.0.

## Left to the builder

- How the shared engine code is split, and the exact wording on the card.
