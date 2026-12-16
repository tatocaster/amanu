# A second Georgian model on Windows, sideloaded for A/B testing

## Intent

Hear whether `lukab/ka-fastconformer` transcribes Georgian meetings better than
the current `georgian` model (EchoesML/Georgian-NeMo). The test is to run both
on the same recording from "Transcribe again" and compare the transcripts.

## Goals, non-goals, anti-goals

- Goal: a second Georgian engine, `georgian-fc`, shown as
  "Georgian (ka-fastconformer)" in the "Transcribe again" menu of the Windows
  app, usable whenever its GGUF file is in the models folder.
- Goal: the existing `georgian` engine is untouched, so the two can be compared.
- Non-goal: downloading the model from the app, publishing the GGUF, the setup
  window, the default engine in Settings, the `auto` fallback, macOS.
- Anti-goal: a test-only engine that can be picked as the default and then
  fails on a machine without the file. It stays out of every list a setting
  is chosen from.

## Constraints

- The Windows app runs local models only as GGUF through the bundled
  transcribe.cpp CLI. The model ships as one `ka-fastconformer.nemo` (459 MB).
  The two existing exports are ONNX and do not load.
- The model is CC-BY-4.0. The converted file stays on this machine.
- The model card documents no timestamps and an offline decoder, the same as
  the current Georgian model.

## Approaches

1. **Compare from the CLI, no app change.** Cheapest, but the comparison lives
   outside the app and outside the recordings window. Not picked: the user
   wants to switch engines inside the app.
2. **Upload the GGUF and pin it like the other models.** No special cases, and
   shippable if the model wins. Not picked: it publishes a file for what is
   still a test.
3. **Local file only (picked).** The GGUF is dropped into the models folder and
   the engine is offered only where a recording is transcribed again. Costs
   one "sideloaded" case in the code. Picked by the user because nothing is
   published before the model has proved itself.

## Design

**Conversion, done once by hand before any app change.** Convert
`ka-fastconformer.nemo` to `ka-fastconformer-Q8_0.gguf` with transcribe.cpp's
`convert-parakeet.py`, at the transcribe.cpp version the app bundles. The
current Georgian GGUF was made with a custom `georgian-nemo` variant profile;
both models are fine-tunes of `nvidia/stt_ka_fastconformer_hybrid_large_pc`
with the same 1,024-token tokenizer, so the same profile is expected to apply.
This is unproven. Check it by running the bundled `transcribe-cli.exe` on a
Georgian clip and reading the text. If conversion or the check fails, stop and
report; the app change is not worth making.

**The engine.** `georgian-fc` gets a catalog entry with a file name and no
URL, hash or size. It runs the existing Georgian path unchanged: 20 second
pieces, one segment per piece, RNN-T head.

**Where it appears.** A new `TranscriptionSettings.SideloadedEngines` list
holds it, apart from `LocalEngines`. The "Transcribe again" menu lists
sideloaded engines after the local ones, enabled when the file is present,
otherwise greyed with a tooltip naming the file and the models folder. The
engine planner accepts a sideloaded engine when it is named explicitly and
never falls back to or from it. Settings, the setup window and `auto` read
`LocalEngines` only and so never see it.

**No download.** `EnsureReadyAsync` refuses a catalog entry without a URL with
a message that says where to put the file. The file is not hash-checked.

**Also touched.** The display name, the model-id mapping in
`ProcessingCoordinator`, the analytics allow-lists (analytics is off in this
fork, but the lists are tested), and a short note in `windows/README.md` on
how to obtain and place the file.

**Tests.** The planner accepts `georgian-fc` when ready and reports a missing
file otherwise; it is absent from the settings choices; the catalog entry has
no URL. The audio path itself is checked by hand on one recording.

## Calls made without asking

- The id `georgian-fc` and the label "Georgian (ka-fastconformer)".
- Q8_0 quantisation, to match the model it is compared against.
- The engine is offered only in "Transcribe again", not as a default.
- The doc lives in `docs/specs/`, where this project keeps its designs.

## Left to the builder

- The exact conversion commands and the Python environment.
- How the tooltip and the refusal message are worded, in English and Russian.
