# Sideloaded Georgian ka-fastconformer Engine Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Offer `lukab/ka-fastconformer` as a second Georgian engine, `georgian-fc`, in the Windows app's "Transcribe again" menu, backed by a GGUF file the user places in the models folder.

**Architecture:** The model is converted to GGUF once, by hand, and verified with the bundled CLI before any code changes. The engine then joins a new `SideloadedEngines` list that only the "Transcribe again" menu and the engine planner read, with a catalog entry that has a file name and no URL. It reuses the existing Georgian transcription path.

**Tech Stack:** C# / .NET (`windows/src/Amanu.Core`, `windows/src/Amanu.App`), xUnit (`windows/tests/Amanu.Core.Tests`), transcribe.cpp v0.1.3 CLI, Python for the one-off conversion.

**Spec:** `docs/specs/2026-12-10-georgian-fastconformer-sideload-design.md`

## Global Constraints

- Engine id: `georgian-fc`. Display name: `Georgian (ka-fastconformer)`. File name: `ka-fastconformer-Q8_0.gguf`.
- The existing `georgian` engine and its catalog entry do not change.
- `georgian-fc` never appears in `TranscriptionSettings.LocalEngines`, the Settings choices, the setup window, or the `auto` fallback.
- The app never downloads or hash-checks this file. The GGUF is not published or committed.
- The bundled CLI is transcribe.cpp **v0.1.3** (`windows/scripts/Build-LocalRuntime.ps1`); the conversion must produce a file that version loads.
- Conversion work (clone, venv, `.nemo`, output) lives outside the repo, in a scratch folder.
- User-facing strings go through `T(english, russian)` like their neighbours.
- Comments explain why, in full sentences. No em dashes in new text.
- **No commits.** The working tree holds uncommitted work in the same files (the `gigaam` to `georgian` change). Leave staging and committing to the user.
- Tests: `dotnet test windows/tests/Amanu.Core.Tests`.

## Review Focus

- A recording whose saved `transcribe.engine` is `georgian-fc`, processed after the file was removed: the status must say to put the file in the models folder, not "download it in Settings". Pinned in Task 2.
- Anything that asks `ModelManager` to download `georgian-fc`: a clear refusal, not an HTTP error on an empty URL. Pinned in Task 3.
- Code that walks every entry of `ModelCatalog.Models` (sizes, bulk download, cleanup): must not choke on an empty URL or zero size. Task 3 has a grep step for this.
- `config.json` hand-edited to `"engine": "georgian-fc"`: the planner honours it as a named local engine and the setup window reads it as `auto` without throwing. Pinned in Task 2.
- A wrong or corrupt file under the right name: the CLI's failure surfaces as the existing "Local transcription failed" message. Checked by hand in Task 4.

---

### Task 1: Convert the model and prove the bundled CLI runs it

This task is a gate. If it fails, stop and report; do not start Task 2.

**Files:** none in the repo.

**Interfaces:**
- Produces: `ka-fastconformer-Q8_0.gguf` in the scratch folder, loadable by `local-runtime/transcribe-cli.exe`.

- [ ] **Step 1: Get the converter.** Clone `https://github.com/handy-computer/transcribe.cpp` into the scratch folder. Find `convert-parakeet.py` and its variant profiles. Read `https://huggingface.co/LeonardoDaviti/Georgian-NeMo-GGUF` for how the `georgian-nemo` profile was defined; it may not be upstream. Use the newest converter whose output v0.1.3 still loads (the existing `georgian-nemo-Q8_0.gguf` is the reference for what v0.1.3 accepts).

- [ ] **Step 2: Get the model.** Download `ka-fastconformer.nemo` (459 MB) from `https://huggingface.co/lukab/ka-fastconformer/resolve/d2fecea/ka-fastconformer.nemo` into its own empty folder (resolve the full commit hash from the repo's history first).

- [ ] **Step 3: Convert.** In a fresh Python venv, run the converter with the Georgian profile and Q8_0 output, writing `ka-fastconformer-Q8_0.gguf`. Expected: a file of roughly 135 MB, RNN-T head, 1,024-token vocabulary plus blank.

- [ ] **Step 4: Verify with the bundled CLI.** Find or build `transcribe-cli.exe` (an installed Amanu's `local-runtime` folder, or `windows/scripts/Build-LocalRuntime.ps1`). Run it on a Georgian 16 kHz mono WAV of 20 seconds or less:

```powershell
& "<local-runtime>\transcribe-cli.exe" -m "<scratch>\ka-fastconformer-Q8_0.gguf" --backend cpu --batch batch.txt --batch-jsonl --timestamps auto
```

Use the same backend value `LocalComputeBackend.Processor` holds. Expected: exit code 0 and a JSONL line whose `text` is readable Georgian. Run the same clip through `georgian-nemo-Q8_0.gguf` to confirm the harness itself works.

- [ ] **Step 5: Report.** State the converter commit, the profile used, the output size and both transcripts. On failure, report the error and stop.

---

### Task 2: Core knows the sideloaded engine

**Files:**
- Modify: `windows/src/Amanu.Core/Processing/LocalModels.cs` (catalog, `DownloadArtifact`)
- Modify: `windows/src/Amanu.Core/Configuration/AppSettings.cs` (`TranscriptionSettings`)
- Modify: `windows/src/Amanu.Core/Processing/ProcessingPolicy.cs` (`Plan`, `DisplayName`, missing-model message)
- Modify: `windows/src/Amanu.Core/Analytics/AnalyticsPolicy.cs` (allow-lists)
- Test: `windows/tests/Amanu.Core.Tests/ProcessingContractTests.cs`, `windows/tests/Amanu.Core.Tests/SetupChoiceTests.cs`

**Interfaces:**
- Produces:
  - `TranscriptionSettings.SideloadedEngines : IReadOnlyList<string>` = `["georgian-fc"]`
  - `DownloadArtifact.Sideloaded : bool` (true when `Url` is empty)
  - `ModelCatalog.Models["georgian-fc"]` = `new("", "", 0, "ka-fastconformer-Q8_0.gguf")`
  - `EngineResolver.DisplayName("georgian-fc")` = `"Georgian (ka-fastconformer)"`
  - `EngineResolver.MissingSideloaded(string engine) : string` (public, used by the menu tooltip)

- [ ] **Step 1: Write the failing tests** in `ProcessingContractTests.cs`:

```csharp
[Fact]
public void SideloadedGeorgianIsCataloguedWithoutADownload()
{
    var artifact = ModelCatalog.Models["georgian-fc"];
    Assert.Equal("ka-fastconformer-Q8_0.gguf", artifact.FileName);
    Assert.True(artifact.Sideloaded);
    Assert.False(ModelCatalog.Models["georgian"].Sideloaded);
    Assert.Equal(["georgian-fc"], TranscriptionSettings.SideloadedEngines);
    Assert.DoesNotContain("georgian-fc", TranscriptionSettings.LocalEngines);
    Assert.Equal("Georgian (ka-fastconformer)", EngineResolver.DisplayName("georgian-fc"));
}

[Fact]
public void PlannerRunsASideloadedEngineOnlyWhenNamed()
{
    var ready = EngineResolver.Plan("georgian-fc", "assemblyai", "parakeet", _ => true, _ => true);
    Assert.Equal("georgian-fc", ready.Local);
    Assert.Null(ready.Cloud);

    var missing = EngineResolver.Plan("georgian-fc", "assemblyai", "parakeet", _ => true, model => model != "georgian-fc");
    Assert.False(missing.Usable);
    Assert.Contains("ka-fastconformer-Q8_0.gguf", missing.Problem);
    Assert.DoesNotContain("Settings", missing.Problem);

    // As the local fallback it is not a choice: auto lands on parakeet, as for any unknown id.
    var auto = EngineResolver.Plan("auto", "assemblyai", "georgian-fc", _ => false, _ => true);
    Assert.NotEqual("georgian-fc", auto.Local);
}
```

Match the `EnginePlan` property names to the record as it is declared (`Cloud`, `Local`, the problem text, `Usable`); read the record before writing the assertions. If `Plan` today passes an unknown `localEngine` straight to `localReady`, the third assertion needs `Plan` to fall back to `"parakeet"` for any `localEngine` outside `LocalEngines`.

In `SetupChoiceTests.cs`:

```csharp
[Fact]
public void ASideloadedEngineInConfigReadsAsAutoInSetup()
{
    var choice = SetupChoice.Read(true, "georgian-fc", "openai", "parakeet");
    Assert.Equal("parakeet", choice.LocalEngine);
}
```

- [ ] **Step 2: Run and see them fail.** `dotnet test windows/tests/Amanu.Core.Tests --filter "Sideloaded"`. Expected: compile errors for `Sideloaded` and `SideloadedEngines`.

- [ ] **Step 3: Implement.**
  - `DownloadArtifact`: add `public bool Sideloaded => Url.Length == 0;`.
  - Catalog: add the `georgian-fc` entry with a comment saying it is `lukab/ka-fastconformer` converted locally, placed by hand, and therefore has nothing to download or verify.
  - `TranscriptionSettings`: add `SideloadedEngines` with a summary saying these run only when named for one recording and are kept out of `LocalEngines` so no setting can choose a model that may not be on the machine.
  - `EngineResolver.Plan`: after the `LocalEngines` branch, accept `SideloadedEngines.Contains(engine)` the same way, with `MissingSideloaded(engine)` as the problem.
  - `MissingSideloaded`: `T($"{DisplayName(engine)} isn't installed. Put {file} in Amanu's models folder.", $"{DisplayName(engine)} не установлена. Положите {file} в папку моделей Amanu.")` where `file` is the catalog file name.
  - `DisplayName`: add the `georgian-fc` case.
  - `AnalyticsPolicy`: add `"georgian-fc"` to the four engine sets and `"ka-fastconformer-q8_0"` to the `model` set.

- [ ] **Step 4: Run the whole suite.** `dotnet test windows/tests/Amanu.Core.Tests`. Expected: all pass, including any test that pins the analytics sets or the settings schema options (the schema must not list `georgian-fc`).

---

### Task 3: The app runs it and offers it in "Transcribe again"

**Files:**
- Modify: `windows/src/Amanu.App/ModelManager.cs` (`EnsureReadyAsync`)
- Modify: `windows/src/Amanu.App/TranscriptionServices.cs:183-212` (Georgian path)
- Modify: `windows/src/Amanu.App/ProcessingCoordinator.cs:850-859` (`KnownModel`)
- Modify: `windows/src/Amanu.App/RecordingsWindow.cs:410-416` (menu)
- Modify: `windows/README.md`
- Test: `windows/tests/Amanu.Core.Tests/ModelManagerTests.cs`

**Interfaces:**
- Consumes: everything Task 2 produces.

- [ ] **Step 1: Write the failing test** in `ModelManagerTests.cs`, building the manager the way the neighbouring tests do (with a fake `transcribe-cli.exe` present):

```csharp
[Fact]
public async Task ASideloadedModelIsNeverDownloaded()
{
    var failure = await Assert.ThrowsAsync<InvalidOperationException>(() => manager.EnsureReadyAsync("georgian-fc"));
    Assert.Contains("ka-fastconformer-Q8_0.gguf", failure.Message);
    Assert.False(manager.IsReady("georgian-fc"));

    File.WriteAllBytes(manager.ModelPath("georgian-fc"), [1]);
    Assert.True(manager.IsReady("georgian-fc"));
    await manager.EnsureReadyAsync("georgian-fc"); // present: nothing to do, no request made
}
```

- [ ] **Step 2: Run and see it fail.** `dotnet test windows/tests/Amanu.Core.Tests --filter ASideloadedModelIsNeverDownloaded`. Expected: fails, because the manager tries to download from an empty URL.

- [ ] **Step 3: `ModelManager.EnsureReadyAsync`.** Before the download lock: when `artifact.Sideloaded`, return if the file exists, otherwise throw `InvalidOperationException(EngineResolver.MissingSideloaded(model))`.

- [ ] **Step 4: Check the catalog walkers.** `grep -n "ModelCatalog.Models" windows/src -r`. For every use that enumerates all entries (rather than indexing one), make it skip `Sideloaded` entries or confirm an empty URL and zero size are harmless there. Note what you found in your report.

- [ ] **Step 5: Georgian path.** In `LocalTranscriptionEngine`, replace both `model == "georgian"` checks with one private helper `private bool HearsInPieces => model is "georgian" or "georgian-fc";`, and widen the comment on `GeorgianChunkSeconds` to say both Georgian models share the chunking so their transcripts differ only by model.

- [ ] **Step 6: `KnownModel`.** Add `("georgian-fc", _) => "ka-fastconformer-q8_0"`.

- [ ] **Step 7: Menu.** In `OpenRetranscribeMenu`, after the `LocalEngines` loop, loop over `TranscriptionSettings.SideloadedEngines` with the same `Add(...)` call and the same " — on this computer" suffix, but with `EngineResolver.MissingSideloaded(engine)` as the tooltip when not ready. No separator between the two loops.

- [ ] **Step 8: README.** In `windows/README.md`, next to the existing Georgian model paragraph, add a short section: what `georgian-fc` is, that it is a test model for comparing against `georgian`, that the app does not download it, the file name, the models folder path (take it from how `AmanuRuntime` builds `ModelManager`'s data directory), and that it appears only under "Transcribe again".

- [ ] **Step 9: Build and test.** `dotnet build windows` then `dotnet test windows/tests/Amanu.Core.Tests`. Expected: build clean, all tests pass.

---

### Task 4: Check the A/B by hand

Audio paths are only testable by hand in this project.

**Files:** none.

- [ ] **Step 1:** Run the built app with no `ka-fastconformer-Q8_0.gguf` in the models folder. Open Recordings, select a Georgian recording with kept audio, open "Transcribe again ▾". Expected: "Georgian (ka-fastconformer) — on this computer" is greyed, with the tooltip naming the file. Settings and the setup window do not list it.
- [ ] **Step 2:** Copy the file from Task 1 into the models folder and reopen the menu. Expected: the entry is enabled.
- [ ] **Step 3:** Transcribe the recording with `Georgian`, then with `Georgian (ka-fastconformer)`. Expected: both finish, the transcript shows the engine that produced it, and the earlier version is still reachable through the app's transcript versions.
- [ ] **Step 4:** Replace the file with a few bytes of junk and transcribe again. Expected: the recording shows a "Local transcription failed" error and the previous transcript is still there. Restore the file.
- [ ] **Step 5:** Report what was seen at each step, including anything not checked.
