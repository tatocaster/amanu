# Georgian (GigaAM) on Windows

Brings the engine from `2026-12-27-georgian-gigaam-engine-design.md` to the
Windows app. That document has the measurements and the reason for the cutting
rule; this one covers only what is different on Windows. Approved in
conversation on 2026-12-27.

## Intent

The MacBook and the Windows PC offer the same Georgian engines, so a meeting
recorded on either gives the same quality of transcript.

## Goals, non-goals, anti-goals

- Goal: `georgian-gigaam`, shown as "Georgian (GigaAM)", in the setup window,
  Settings and "Transcribe again", listed ahead of "Georgian (NeMo)".
- Goal: the same model file, cutting rule and retry as the Mac.
- Non-goal: the Mac's meeting search and cloud live transcription, live
  Georgian, and a new default for fresh installs, which stays Parakeet.
- Non-goal: removing the sideloaded `georgian-fc`.
- Anti-goal: a transcript that silently loses speech, and a change in what
  Parakeet, Whisper or Georgian (NeMo) produce that nobody looked at.

## Constraints

- Windows runs transcribe.cpp as a command line program, one launch per batch
  of files, where the Mac calls the library piece by piece. The pinned 0.1.3
  predates this model.
- The two patches in `windows/patches` are written against 0.1.3 and do not
  apply to 0.6.0.
- The live transcript has its own runtime (0.2.4) and is not touched.

## Approaches

1. **Move the one bundled runtime to 0.6.0 (picked).** One set of files to
   ship, the version the Mac uses. Every local engine changes runtime, so
   their output is compared before and after.
2. **A second runtime only for GigaAM.** Leaves the other engines alone, but
   adds a third native build to compile, sign and ship.
3. **Swap the model inside `georgian`.** Nothing left to compare against.

## Design

- **Runtime.** transcribe.cpp v0.6.0, commit
  `fcdf11ce393741db1bf7a84c9d3b6d74c6684866`. Both patches are redone for it.
- **Model.** Same file, revision, size and SHA-256 as the Mac.
- **Cutting.** At the quietest 200 ms between 8 and 15 seconds, reading the
  track from disk, so a long meeting is not held in memory.
- **Retry.** A piece of 3 s or longer that has sound (peak of 0.01 or more) and
  fewer than 6 letters a second is split at its quietest point between 30% and
  70%, and both halves are decoded. The halves win only if they have more
  letters. All pieces that need a retry go into one batch, then their halves,
  and so on, because every launch loads 828 MB.
- **Language.** Always `ka`, whatever the meeting language is set to.
- **Timestamps.** One segment per piece, as Windows already does for Georgian.
  The Mac times individual tokens, which the command line program does not
  print. Segments here are at most 15 seconds long.
- **Old configs.** `gigaam` still means the local fallback, not this engine.

## Verification

- Tests for the cutting, the retry, the silent piece and the batching, with a
  fake decoder and WAV files on disk.
- The old and new runtimes run on the same audio with Parakeet and both
  existing Georgian models, and the text compared.
- GigaAM run on Georgian speech through the app's own engine class.
- The setup window looked at in both languages with four cards.
- All Windows test projects, and `Build-Release.ps1` for 0.6.8.
