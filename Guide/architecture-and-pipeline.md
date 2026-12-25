# Audiveris — Architecture & the OMR Step Pipeline

> **What this file is.** Scope: the end-to-end shape of the Audiveris app (Java 25 / Gradle optical-music-recognition engine, GUI = Swing) — the **process entry** (`Audiveris` → `Main` → `OMR`/`OmrEngine`/`BookManager`), the **object lifecycle** `Book` → `SheetStub` → `Sheet` (created, processed, stored, swapped), the **20-step pipeline** (`OmrStep`, `AbstractStep`, `AbstractSystemStep`, `StepPause`, …) with a step→builder table, the **package layering**, and **threading**. It gives LIFECYCLE and DISPATCH only; deep model detail lives in sibling files (§9). **Live source wins** — re-verify before editing. Depth: ✅ source-verified for everything cited with `path:line`; anything not confirmed is in `## UNCLEAR`. Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` below is shorthand for `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`.

## 0. 60-second orientation

- **Entry:** `app\src\main\java\Audiveris.java:48` (default-package launcher; only fixes Windows Unicode args via JNA, then calls `omr\Main.java:199` `main`). Gradle `mainClass` = `rootProject.name` = `Audiveris` (`buildSrc\src\main\groovy\audiveris-commons.gradle:56`, `app\build.gradle:64`).
- **`omr\Main.java`** — parse CLI (`omr\CLI.java`) → `OMR.engine = BookManager.getInstance()` (`:260`) → **interactive** `Application.launch(MainGui.class)` (`:265`) OR **batch** `runBatchTasks()` (`:278`). Batch vs GUI is decided globally by `cli.isBatchMode()`; in code it appears as **`OMR.gui == null`** (≈70 occurrences / 30 files — the universal "headless?" test).
- **`omr\sheet\Book.java`** (3000+ lines) = one `.omr` project = N `SheetStub`s + N-movement `Score`s. **`omr\sheet\SheetStub.java`** = light per-sheet record (persisted) that owns the processing lock, `doneSteps`, and lazily holds the heavy **`omr\sheet\Sheet.java`**.
- **`omr\step\OmrStep.java:55`** — the enum of the 20 steps, each wrapping an `AbstractStep` "helper" that delegates to a builder in a `omr\sheet\*` subpackage (table §4).
- **Driver chain:** `CLI.ProcessingTask.processBook` (`omr\CLI.java:831`) / GUI `StepMenu.StepAction` (`omr\step\ui\StepMenu.java:158`) → `Book.reachBookStep` (`omr\sheet\Book.java:1929`) → `SheetStub.reachStep` (`:1386`) → `SheetStub.doOneStep` (`:504`) → `OmrStep.doit` → `AbstractStep.doit`.

## 1. Process entry & engine lifecycle

### 1.1 `Main` (`omr\Main.java`)

| Phase | Where | Notes |
|---|---|---|
| static init | `:69-78` | `WellKnowns.ensureLoaded()` MUST run first (folders/versions/encoding); then `readLocale()` from persisted constant `Main.Constants.locale` (default `"en"`, `:480`). |
| log | `:212,219` | `LogUtil.addFileAppender()` always; `addGuiAppender()` only if not batch. |
| help/version | `:244-254` | return before any init. |
| `initialize()` | `:257,167` | only `OmrExecutors.restart()` (re-allow pool creation). |
| engine | `:260` | `OMR.engine = BookManager.getInstance()` — static singleton in `omr\OMR.java:62` (`OMR.gui` at `:65`). |
| GUI | `:265` | `Application.launch(MainGui.class, args)` — Swing Application Framework (`org.jdesktop.application`); `MainGui.initialize/startup/ready` (`omr\ui\MainGui.java:483/624/587`); `OMR.gui = this` set at `:634`; CLI tasks are then **submitted** from `ready()` (`:614-617`) to `OmrExecutors.getCachedLowExecutor()`. |
| batch | `:268-317` | `Languages.checkSupport()` → `runBatchTasks()` → `OmrExecutors.shutdown()` → store global `SampleRepository` if modified → optionally persist constants → exit-status. |

⭐ **Batch exit status** (`:299-316`): `System.exit(status)` is only called when `failure` (+1) or `timeout` (+2); a clean batch run relies on `OmrExecutors.shutdown()` having closed the **non-daemon** pool threads (`OmrExecutors.java:327-329` forces `setDaemon(false)`).
⭐ Batch tasks run **one at a time** by default; parallel only if constant `runBatchTasksInParallel` (default `false`, `Main.java:492-494`, loop `:365-401`).
⭐ `Main.getSheetStepTimeOut()` (`:135`, constant `sheetStepTimeOut` = **120 s**, `:496-499`) is the per-STEP-per-sheet watchdog used by `SheetStub.doOneStep` (§3.3).

### 1.2 `OMR` / `OmrEngine` / `BookManager`

- `omr\OMR.java` — abstract holder of two statics (`engine`, `gui`) + file-extension constants (`.omr` book, `.mxl` compressed score, `.mvt` movement, `.opus.mxl`, `-print.pdf`, sheet suffix `#`; `:38-59`).
- `omr\OmrEngine.java:44` — the **API interface** (`addBook/getAllBooks/getBook/loadBook/loadInput/removeBook/renameBook`); doc says a `Book` comes from an **input image** (`loadInput`) or a **saved book file** (`loadBook`).
- `omr\sheet\BookManager.java:117` — the only implementation (private ctor `:156`, `getInstance :630`). Holds `LinkedHashMap<Path,Book> books` keyed by **absolute book-or-input path** (`:134`, `addBook :166`, mutated under `synchronized(books)`), plus image/book history and alias patterns. `loadInput` (`:275`) = `new Book(inputPath)` + alias + `setModified(true); setDirty(true)`; `loadBook` (`:257`) = `Book.loadBook(path)` + `setBookPath` + history. Also hosts the static **path policy** (`getDefaultBookFolder`, `getDefaultSavePath`, `getDefaultExportPathSansExt`, `useCompression/useOpus/useSignature/useSeparateBookFolders`, `:443-744`).

### 1.3 CLI → pipeline (batch path)

`CLI.checkParams` (`omr\CLI.java:132-143`): `-transcribe` forces `step = OmrStep.last()` and **rejects** an explicit `-step` other than PAGE. Per input/book, `ProcessingTask.processBook` (`:831-985`) runs, in order:

1. create book folder, per-book log appender (batch only, `:841-846`), `swap = batch || -swap || swapProcessedSheets()` (`:847`);
2. `book.createStubs()` if no stubs, then `book.store(...)` immediately (`:850-861`);
3. select `-sheets` → `Book.getValidStubs(book.getStubs(sheetIds))` (`:864-865`); batch may `upgradeStubs()` (`:875`);
4. `-step X` → `book.reachBookStep(step, force, validStubs, swap)` (`:886-901`; failure in batch → `throw Exception`);
5. `-transcribe` → `book.transcribe(...)` (`:904-911`); optional `RunClass` plugin (`:914-930`, see §5);
6. `-export` → `book.export` (`:933`, which itself calls `transcribe` first, `Book.java:617`); `-sample`, `-annotate`, `-print`;
7. `finally` (batch): `book.store(defaultSavePath, cancelled)` + `book.close(null)` (`:966-983`) — a **cancelled** book is stored *with backup*.

## 2. Domain object lifecycle: `Book` → `SheetStub` → `Sheet`

(Deep field-level model → `book-sheet-model.md`. Here: who creates what, when.)

```
input .pdf/.tiff/.png…  --BookManager.loadInput--> Book(inputPath)          [BookManager:275]
Book.createStubs()      --ImageLoading.getLoader--> N × SheetStub(book, i)   [Book:577]
SheetStub.getSheet()    --lazy-->  new Sheet(stub,null,false)  if LOAD not done            [SheetStub:971-975]
                                   Sheet.unmarshal(sheet#N.xml) from the .omr zip + afterReload  [SheetStub:981-1012]
.omr file               --BookManager.loadBook--> Book.loadBook (JAXB book.xml → stubs; sheets NOT loaded) [Book:2994]
```

| Class | Role | Persisted? | Key facts |
|---|---|---|---|
| `Book` | one project; owns `stubs`, `scores`, project `Lock` (`Book.java:240`), `pauseRequired`/`closing`/`modified` flags (`:258-264`), book-level params. | `book.xml` (JAXB, `storeBookInfo :2565`) inside the zip `.omr`. | `scores` are built from stubs' `PageRef`s by `updateScores :2663` / `createScores`; **scores are transcription output, not input**. |
| `SheetStub` | per-sheet **light** record: `number`, `invalid`, `parameters`, `doneSteps` (`EnumSet<OmrStep>`, `:182`), `pageRefs` (`:188`), `Lock` (`ReentrantLock`, `:194`), `volatile Sheet sheet` (`:201`), `volatile currentStep` (`:204`), `modified/upgraded`. | in `book.xml`. | Survives sheet **swap-out**; a stub with `sheet == null` is "not loaded". |
| `Sheet` | **heavy** per-sheet data: `Picture`, `Scale`, `Skew`, `pages`, `GlyphIndex`, `InterIndex`, `SystemManager`/`StaffManager`/`LagManager` (`Sheet.java:171-232`). | `sheet#N/sheet#N.xml` + image/table files (`Sheet.store :1562`). | Constructed 3 ways: from image (`:295`), from binary RunTable (`:313`, marks LOAD+BINARY done via `setBinary :1440-1454`), or JAXB no-arg (`:266`). `setImage` marks LOAD done (`:1495`). |

**Persistence + memory management**
- `SheetStub.storeSheet` (`:1642`) opens the zip `.omr`, writes book info + `sheet#N` folder; only if `isModified() || isUpgraded()`.
- `SheetStub.swapSheet` (`:1671`) = store-if-modified → `sheet = null` → `Memory.gc()` (+ EDT: grey the tab, reset assembly). Batch/`-swap`/`swapProcessedSheets()` swap after each sheet to bound memory (`Book.reachBookStep :1982-1984, 2039-2042, 2067-2070`).
- ⭐ `getSheet()` is the lazy loader (double-checked under `synchronized(this)`, `:958-1033`). It logs `"XXX Unmarshalling .omr file on EDT XXX"` if called on the EDT (`:982-984`) — a known smell, not a guard. On load failure it **falls back to `resetToBinary()`** (`:1025-1029`).
- `Sheet.afterReload` (`:379-441`) rebuilds transients (`initTransients :1221`), re-dispatches sections to systems, rebuilds `InterIndex`, forwards `system.afterReload()`, and applies version-upgrade shims.
- Reset family: `SheetStub.resetToGray` (`:1520`), `resetToBinary` (`:1496`), `reset` (`:1476`) all call `doReset` (`:568`: clears `doneSteps`, `pageRefs`, `sheet=null`) then build a fresh `Sheet`. `Book.resetTo(LOAD|BINARY)` (`:2163`) is the book-wide wrapper and **rejects any other step** (`:2165-2168`).

**Where pages/systems are born:** GRID. `GridBuilder.buildInfo` → `PeakGraph` creates `SystemInfo` (`omr\sheet\grid\PeakGraph.java:637`) → `SystemManager.allocatePages` (`omr\sheet\SystemManager.java:127-162`) creates `Page`s + `PageRef`s; an **indented** first-staff system starts a new page/movement (`isIndented`, `:135`). Then `GridStep` calls `book.updateScores(stub)` (`omr\sheet\grid\GridStep.java:103`) to (re)group pages into `Score`s.

**Invalid sheets:** `SheetStub.invalidate()` (`:1205`) flags `invalid`, drops every done-step after BINARY, clears `pageRefs`, `book.updateScores`. Triggered via `decideOnRemoval` (`:426-452`) — from `LoadStep` (image > `maxPixelCount` 20 M px, `omr\step\LoadStep.java:79-88,111-114`) and from SCALE-time checks; in a **multi-sheet** book the stub is also `close()`d and a `StepException("sheet.removed")` thrown; in a single-sheet book it is only "ignored". Batch has no dialog → auto-discards.

## 3. How the pipeline is driven

### 3.1 `OmrStep` (`omr\step\OmrStep.java:55-76`)

```java
public enum OmrStep {
    LOAD(new LoadStep()), BINARY(new BinaryStep()), SCALE(new ScaleStep()), GRID(new GridStep()),
    HEADERS(new HeadersStep()), STEM_SEEDS(new StemSeedsStep()), BEAMS(new BeamsStep()), LEDGERS(new LedgersStep()),
    HEADS(new HeadsStep()), STEMS(new StemsStep()), REDUCTION(new ReductionStep()), CUE_BEAMS(new CueBeamsStep()),
    TEXTS(new TextsStep()), MEASURES(new MeasuresStep()), CHORDS(new ChordsStep()), CURVES(new CurvesStep()),
    SYMBOLS(new SymbolsStep()), LINKS(new LinksStep()), RHYTHMS(new RhythmsStep()), PAGE(new PageStep()); }
```

- ⭐ **Declaration order IS the execution order** — everything uses `EnumSet.range(first(), target)` / `compareTo` (`SheetStub.getNeededSteps :835-847`, `InterController.epilog :2479-2486`). Never reorder or insert mid-enum without checking `doneSteps` persistence (`@XmlList EnumSet<OmrStep>` is stored by **name** in `book.xml`, so a rename/removal breaks old `.omr` files).
- Each constant is a thin facade: `doit` → `helper.doit(sheet)` (`:142`); also forwards `displayUI`, `getSheetTab`, `impact`, `isImpactedBy`, `clearErrors`. `getDescription()/getTip()` read `OmrStep` resource bundle keys `<NAME>.text` / `.toolTipText` (`:156-201`).
- `isParallel()` = `helper instanceof AbstractSystemStep` (`:240`). `lastParallel()` = **`LINKS`** (`:279-282`): the cross-sheet parallelism boundary — RHYTHMS and PAGE need page/score context and always run sequentially (§3.4).
- `OmrStep.first()/last()` = LOAD/PAGE (`:253,266`). `last()` is "transcribed".

### 3.2 Step class hierarchy (`omr\step\`)

| Class | Role |
|---|---|
| `AbstractStep` (`:41`) | base: abstract `doit(Sheet) throws StepException`; defaults: `displayUI` no-op, `getSheetTab()` → `SheetTab.DATA_TAB`, `impact(UITaskList, OpKind)` no-op, `isImpactedBy(Class)` false; helper `isImpactedBy(Class, Collection<Class>)` uses `isAssignableFrom` (`:147-157`). |
| `AbstractSystemStep<C>` (`:45`) | **template method** for per-system steps: `doit` = `doProlog(sheet)` (builds context `C`, once per sheet) → `doitPerSystem` (one `doSystem(system, ctx)` per `SystemInfo`) → `doEpilog(sheet, ctx)` (`:118-129`). Systems run **sequentially unless** `AdvancedTopics.processSystemsInParallel()` (user pref, **default false**, `omr\ui\action\AdvancedTopics.java:83-85`) → then `OmrExecutors.getLowExecutor().invokeAll(tasks)` (`:172-175`), with `LogUtil.start/stopStub` per worker thread (`:152-164`). `clearErrors` is a no-op (done per system). |
| `StepException` | **checked**; "stop THIS step" (logical failure). In `doitPerSystem` it is caught **per system and only logged** (`:159-161`), so one bad system does not abort the sheet. |
| `ProcessingCancellationException` | **unchecked**; "abort processing" (timeout, executor closed `OmrExecutors.java:455`, `RunsRetriever.java:198`). |
| `StepPause` | extends `ProcessingCancellationException`; "soft stop": current step counts as done, processing halts at step end (`omr\step\StepPause.java:25-31`). Raised only by `SheetStub.reachStep` when `book.isPauseRequired()` (`:1426-1427`), set from `BookActions.java:1444`, cleared in `StubDependent.java:431`. |
| `RunClass` (`:33`) | abstract hook `process()` over `(Book, SortedSet<Integer> sheetIds)`; instantiated **reflectively** by CLI `-run <class>` (`CLI.java:914-929`). Not a step. |
| `DeltaStep`, `TestStep` | `@Deprecated`, **not in `OmrStep`** (dead code; `TestStep.Holder` would open a temp file at class-init if ever loaded). |

`omr\step\ui\` — `StepMenu` (GUI step menu), `StepMonitoring` (progress bar + post-step `displayUI` dispatch, §3.5).

### 3.3 `SheetStub.reachStep` / `doOneStep` — the per-sheet engine

```java
// SheetStub.reachStep :1386 — under stub Lock
if (force && latestStep != null && target <= latestStep) { target > BINARY ? resetToBinary() : resetToGray(); }
for (step : getNeededSteps(target))        // = range(first,target) minus doneSteps   :835
{ if (book.isPauseRequired()) throw new StepPause("Pause required"); doOneStep(step); }
// SheetStub.doOneStep :504
future = OmrExecutors.getCachedLowExecutor().submit(() -> { setCurrentStep(step); setModified(true);
             sheet.reset(step); step.doit(sheet); done(step); StepMonitoring.notifyStep(...); });
future.get(Main.getSheetStepTimeOut(), SECONDS);          // 120 s default
if (OMR.gui == null && Main.getCli().isSave()) storeSheet();
catch (TimeoutException) { future.cancel(true); throw new ProcessingCancellationException(tex); }
```

- ⭐ **`force` semantic:** re-running any step ≤ the latest one **resets the sheet to BINARY** (or to GRAY for LOAD/BINARY targets) and re-runs everything from SCALE up to the target — you cannot re-run one mid-pipeline step in isolation (`:1403-1409`; the `latestStep != null` guard `:1400-1403` lets a fresh sheet process forward). GUI `StepAction` always passes `force=true` (`StepMenu.java:227`).
- ⭐ **Each step executes on a pooled worker thread** (`cachedLow`), while the caller blocks on `future.get` — so step code never runs on the EDT or the caller thread. `LogUtil.start(stub)` re-binds per-stub logging on that thread (`:519`).
- ⭐ `sheet.reset(step)` (`omr\sheet\Sheet.java:1355-1393`) is **not** a general "clear this step's data": its `switch` only clears for LOAD/BINARY/SCALE/GRID (picture, scale, pages, skew, lags, staff/system managers). Steps after GRID clean their own results in their prolog/builders. It also clears per-step errors and (GUI) `InterController` history (`:1385-1392`).
- Per-stub **Lock**: `reachStep` takes `getLock()` for its whole duration (`:1394-1449`), serializing concurrent GUI/batch requests on the same sheet.

### 3.4 `Book.reachBookStep` — across sheets (`omr\sheet\Book.java:1929-2096`)

- `getLeastStep(stubs)` (least-advanced sheet) short-circuits when `!force && least >= target` (`:1936-1943`).
- **Sequential branch** (default, `:2048-2077`): `for stub: stub.reachStep(target, force)`; a per-stub `Exception` is logged and processing **continues** with the next stub (`someFailure = true`); `StepPause` **breaks** the loop. `swapAllSheets()` after each stub if `swap`.
- **Parallel branch** (`:1958-2047`) only if `isMultiSheet() && constants.processAllStubsInParallel` (**default false**, `:3097-3099`) `&& OmrExecutors.defaultParallelism`: phase 1 runs *every* stub up to `min(target, LINKS)` concurrently on `cachedLow` (each task `LogUtil.start`, `stub.reachStep(maxStep, force)`, then `stub.swapSheet()` if batch); phase 2 runs RHYTHMS/PAGE (`target > LINKS`) **one stub after the other** (`:2018-2046`) because they need cross-sheet score context.
- `Book.transcribe` (`:2638-2653`) = `reachBookStep(OmrStep.last(), false, …)` then `createScores` (if empty) + `reduceScores` (**ScoreReduction** part collation + `Voices.refineScore`, `:2108-2136`). `Book.export` (`:612-661`) = `transcribe` → `OpusExporter` or one `ScoreExporter` per movement.

### 3.5 GUI feedback after a step

`StepMonitoring.notifyStep` (`omr\step\ui\StepMonitoring.java:126-150`): when `stub.getCurrentStep() == null` (i.e. the **final** notification in `doOneStep`'s `finally :561`), on the EDT it calls `step.displayUI(stub.getSheet())` and selects `step.getSheetTab()` (`:134-139`). `displayUI` overrides: BINARY (`createBinaryView`), GRID (`getSheetEditor().refresh()` + optional NO_STAFF tab), STEM_SEEDS/LEDGERS (check boards only when `Preferences.Topic.DEBUG`), SYMBOLS (refresh editor + republish last glyph selection). Default tab is `DATA_TAB`; LOAD→`GRAY_TAB`; BINARY and SCALE→`BINARY_TAB` (`LoadStep.java:98`, `BinaryStep.java:144`, `ScaleStep.java:73`).

### 3.6 Edit-time re-processing: `impact` / `isImpactedBy`

Interactive edits (`sig\ui\InterController`) re-run only the affected tail: `InterController.epilog` (`omr\sig\ui\InterController.java:2468-2487`) finds `firstImpactedStep()` (first `OmrStep` whose `isImpactedBy(class)` is true for the edited Inter/Relation classes, `:2494-2520`) and, **if it is ≤ the latest step done**, calls `step.impact(seq, opKind)` for every step in `range(firstStep, latestStep)`. Only some steps override it:

| Step | `impact` effect (cite) | Impacting classes |
|---|---|---|
| TEXTS | renumber lyric lines (`text\TextsStep.java:120-139`) | `LyricLineInter` |
| MEASURES | merge/remove measure stacks when `StaffBarlineInter` added/removed (`sheet\rhythm\MeasuresStep.java:163-…`) | `StaffBarlineInter` |
| LINKS | re-link lyric items / sentences (`sheet\symbol\LinksStep.java:168-206`) | `WordInter`, `SentenceInter` |
| RHYTHMS | re-run `PageRhythm` for impacted pages/stacks (`sheet\rhythm\RhythmsStep.java:236-315`; also `impact(Collection<Inter>)` `:204`, called from `SheetReduction.java:217`) | big `forStack` + `forPage` sets, minus `whiteClasses` (`:324-327`) |
| PAGE | recompute parts/measures/slurs/lyrics/voices per page via `Impact` flags (`step\PageStep.java:260-377`, `doProcessPage :224-254`) | `forVoices/forLyrics/forSlurs/forParts/forMeasures` (`:107-193`) |

Everything else inherits the no-op. ⛔ Adding a new Inter/Relation type that affects timing/voices/parts **requires** adding it to the relevant `for*` set or edits won't propagate (silently).

## 4. Step inventory — what each step consumes / produces / delegates to

`Base` = `AbstractStep` (whole-sheet, `doit`) or `AbstractSystemStep` (per-system, parallel-capable, `∥`). "Prolog/Epilog" = sheet-level work before/after the per-system loop. Builders live under `omr\sheet\<pkg>\` unless noted.

| # | Step | Base | Consumes | Produces | Delegates to (`doit`/`doSystem`) |
|---|---|---|---|---|---|
| 1 | **LOAD** | Abstract | stub's input image (`stub.loadGrayImage`) | `Picture` GRAY source; `setImage` marks LOAD; may invalidate (> `maxPixelCount`=20 M px) | `step\LoadStep` → `Sheet.setImage` (`:1480`), `SheetStub.decideOnRemoval` |
| 2 | **BINARY** | Abstract | GRAY source | BINARY **vertical `RunTable`** (`Picture.TableKey.BINARY`); GRAY disposed, and discarded from disk unless switch `keepGrayImages` | `step\BinaryStep.runBinarizationFilter` (`:112`) → `FilterDescriptor.getFilter` + `RunTableFactory(VERTICAL)` |
| 3 | **SCALE** | Abstract | binary table | `Scale` (interline, line thickness, beam height, …); `sheet.setScale`; may invalidate sheet | `step\ScaleStep` → `sheet\ScaleBuilder.retrieveScale` |
| 4 | **GRID** | Abstract | binary + scale | staff lines, bar lines, `Skew`, `Staff`s, `SystemInfo`s, `Part`s, `Page`s/`PageRef`s, hLag/vLag, NO_STAFF image; updates book scores | `sheet\grid\GridStep` → `GridBuilder.buildInfo` (`LinesRetriever`, `BarsRetriever`, `PeakGraph`), `StaffLineCleaner`, `Book.updateScores` |
| 5 | **HEADERS** ∥ | System\<Void> | systems/staves | per-staff header: clef + key + time inters (`StaffHeader`) | `sheet\header\HeadersStep.doSystem` → `HeaderBuilder.processHeader`; **epilog** recovers weak header clefs by cross-system rank (`ClefBuilder.findWeakClef`, `:76-127`; upstream PR #1110) |
| 6 | **STEM_SEEDS** ∥ | System\<Void> | NO_STAFF image, scale | `StemScale` (prolog, only if none user-set); stem-seed verticals per system | `sheet\stem\StemSeedsStep` → `StemScaler.retrieveStemWidth`; `VerticalsBuilder.buildVerticals` |
| 7 | **BEAMS** ∥ | System\<Context> | whole-sheet closing "spots" | `BeamInter`s / hooks, multiple-rest inters; spot glyphs disposed in epilog | `sheet\beam\BeamsStep` → `SpotsBuilder.buildSheetSpots`, `BeamsBuilder.buildBeams`, `MultipleRestsBuilder` |
| 8 | **LEDGERS** ∥ | System\<Context> | horizontal sticks | `LedgerInter`s per staff; epilog drops abnormal ones | `sheet\ledger\LedgersStep` → `LedgersFilter`, `LedgersBuilder`, `LedgersPostAnalysis` |
| 9 | **HEADS** ∥ | System\<Context> | distance table, head spots | note-head inter candidates (`HeadInter`), seed-head tallies; HEAD_SPOTS image discarded | `sheet\note\HeadsStep` → `DistancesBuilder`, `HeadSpotsBuilder`, `NoteHeadsBuilder`, `HeadSeedTally.analyze` (template matching) |
| 10 | **STEMS** ∥ | System\<Void> | seeds, heads, beams | `StemInter`s + Head-Stem/Beam-Stem relations; contextual grades computed in epilog | `sheet\stem\StemsStep` → `StemsRetriever.process/finalizeBeams`; prolog migrates old beam groups (`BeamGroupInter`) |
| 11 | **REDUCTION** ∥ | System\<Void> | SIG of foundations | reduced SIG (conflicting inters resolved), refined stem ends; epilog: beam-group check, `ResidualBeamBuilder`, **prunes glyph index** to glyphs still referenced | `step\ReductionStep` → `sig\SigReducer.reduceFoundations` |
| 12 | **CUE_BEAMS** ∥ | System\<Context> | spots, switches | small (cue) beams. Skipped unless switch `smallHeads` set **and** no small-beam scale known (`prolog` returns `null` ctx) | `sheet\beam\CueBeamsStep` → `BeamsBuilder.buildCueBeams` |
| 13 | **TEXTS** ∥ | System\<Context> | whole-sheet OCR | `Word/Sentence/Lyric` inters; **needs Tesseract** (`OcrUtil.getOcr().isAvailable()`; else logs `NO_OCR` and continues with no lines, `:94-98`) | `text\TextsStep` → `SheetScanner.scanSheet` (OCR), `TextBuilder.processSystem` |
| 14 | **MEASURES** ∥ | System\<Void> | bar-line inters | `MeasureStack`s / `Measure`s, `PartBarline`s; epilog `page.numberMeasures()` | `sheet\rhythm\MeasuresStep` → `MeasuresBuilder.buildMeasures` |
| 15 | **CHORDS** ∥ | System\<Void> | head inters | `HeadChordInter`s (note chords) | `sheet\note\ChordsStep` → `ChordsBuilder.buildHeadChords` |
| 16 | **CURVES** | Abstract (**whole sheet**, not ∥) | sheet | slurs, wedges, endings | `sheet\curve\CurvesStep` → `Curves.buildCurves` |
| 17 | **SYMBOLS** ∥ | System\<Context> | NO_STAFF image with good+weak inters erased | fixed-shape symbols (rests, flags, dots, tuplets, accidentals, …) + rest chords | `sheet\symbol\SymbolsStep` → `SymbolsFilter` (prolog), `SymbolsBuilder`+`InterFactory`, `ChordsBuilder.buildRestChords`, `InterFactory.lateChecks` |
| 18 | **LINKS** ∥ | System\<Void> | all inters | relations among symbols; final reduction; clef/key into measures; tremolo aggregation; lyric/purge cleanup; optional `clearFreeGlyphs`; epilog `ResidualClefBuilder` + staff-tie check | `sheet\symbol\LinksStep` → `MeasureFiller`, `SymbolsLinker`, `SigReducer.reduceLinks`, `BeamHeadCleaner` |
| 19 | **RHYTHMS** | Abstract (per page, **not ∥**) | measure stacks + chords | durations, time slots, **voices** per stack | `sheet\rhythm\RhythmsStep.doit` → `PageRhythm(page).process()` |
| 20 | **PAGE** | Abstract (per page, **not ∥**) | all of the above | inter-system cleanup, logical parts, cross-system slurs/ties, voices IDs, lyric syllables | `step\PageStep.doit` → `SheetReduction`, then `doProcessPage` ← `ScoreReduction`, `MeasureFixer`, `Page.connectOrphanSlurs/checkPageCrossTies`, `Voices.refinePage` |

⭐ `lastParallel()` = LINKS → steps 1–18 may run for several sheets concurrently (parallel branch of `Book.reachBookStep`); 19–20 are sheet-sequential. ⭐ CURVES is *not* `AbstractSystemStep`, so it is whole-sheet even though it sits between per-system steps. ⭐ After REDUCTION, glyphs not owned by a staff line or an Inter are **deleted from `GlyphIndex`** (`ReductionStep.java:122-148`; safe during iteration because `BasicIndex.entities` is a `ConcurrentSkipListMap`, `util\BasicIndex.java:78`) — later steps cannot rely on free glyphs surviving REDUCTION.

Post-pipeline (not steps, driven by `Book`): `ScoreReduction`/`Voices.refineScore` (`reduceScores`), `ScoreExporter`/`OpusExporter` → MusicXML (`omr\score\`), `sample`/`annotate`/`print`. → `score-and-musicxml-export.md`.

## 5. Plugins and `RunClass`

`omr\plugin\` (4 files, `PluginsManager` builds the GUI Plugin menu — injected in `MainGui.defineMenus :231,237`) and the CLI `-run`/`RunClass` reflection hook (§3.2). Neither participates in `OmrStep`. → `plugins-and-extensibility.md` / `app-startup-cli-and-config.md`.

## 6. Package layering

All under `omr\` (file counts incl. subpackages): `image` 42 · `run` 11 · `lag` 20 · `glyph` 45 · `sheet` 219 · `sig` 224 · `score` 38 · `text` 23 · `step` 19 · `ui` 163 · `classifier` 40 · `math` 31 · `util` 66 · `constant` 10 · `check` 9 · `log` 6 · `misc` 11 · `moments` 14 · `plugin` 4. Plus top-level `Main/CLI/OMR/OmrEngine/WellKnowns/GlobalMessages` and sibling root `org\audiveris\omrdataset\api`.

```
 pixels                structure                     semantics                       output / interaction
 image ─▶ run ─▶ lag ─▶ glyph ─▶ sheet.<builders> ─▶ sig (inter + relation, SIGraph) ─▶ score ─▶ MusicXML export
   │       │      │       │            │                     │                            │
   └───────┴──────┴───────┴── math, moments, util, constant, check, log (leaf utilities, used everywhere)
 classifier (shape classification: glyph → Shape/Inter)   text (OCR: Tesseract/Leptonica via JavaCPP)
 ui + <pkg>.ui (Swing views/boards/menus) sit on top and are reached from step/sheet/sig via OMR.gui
```

- **image/run/lag/glyph**: `image` (loaders, binarization filters, morphology, `DistanceTable`, `Template*`), `run` (`RunTable`, `RunTableFactory`, `RunsRetriever`, `Orientation`), `lag` (`Lag`/`BasicLag`, `Section`, `LagManager`), `glyph` (`Glyph`, `GlyphIndex`, `GlyphFactory`, `Shape`, `GlyphGroup`) — pixel→run→section→glyph. → `image-run-lag-glyph.md`.
- **sheet**: the orchestration domain: `Book/SheetStub/Sheet/Picture/Scale/SystemInfo/Staff/Part/…` + one subpackage per pipeline phase — `grid` 25, `header` 4 (+`clef` 3, `key` 7, `time` 7), `stem` 15, `beam` 13, `ledger` 5, `note` 10, `rhythm` 20, `curve` 28, `symbol` 9, `ui` 33.
- **sig**: `SIGraph` per system (`SystemInfo.getSig()`), `inter` 97 classes, `relation` 68, `ui` 49 (the edit **UITask** model used by `InterController`). → `sig-inters-and-relations.md`.
- **score**: `Page`/`Score`/`LogicalPart` + MusicXML (`PartwiseBuilder`, `ScoreExporter`, `OpusExporter`). → `score-and-musicxml-export.md`.
- ⛔ **Layering is NOT clean.** Domain code reaches into UI packages: `OmrStep` imports `sheet.ui.SheetTab` and `sig.ui.UITaskList` (`OmrStep.java:39,40-41`); steps call `sheet.getErrorsEditor()`, `getSheetEditor()`, `getAssembly()`; there are ≈70 `OMR.gui != null` guards (§0). Headless code paths must keep those guards intact (`UI`-object accessors return null in batch: `Sheet.addItemRenderer` returns false, `getAssembly()` doc says "null in batch"). New step code must not touch Swing without an `OMR.gui != null` guard.
- **constant**: `ConstantSet` / `Constant.*` — every class's private `Constants` inner class (e.g. `LoadStep.Constants`, `Main.Constants`) registers tunables that are overridable via `-constant key=value` and persisted by `ConstantManager`. Pervasive; the main tuning/config surface.

## 7. Threading model

| Thread / pool | Source | Used for |
|---|---|---|
| **EDT** | Swing; `@UIThread` annotation (`omr\ui\util\UIThread.java`, documentation-only, RUNTIME retention, no enforcement) | all view/board/menu code; `StepMonitoring.notifyStep` body (`SwingUtilities.invokeLater`, `:131`) |
| **GUI background** | `VoidTask` (`omr\util\VoidTask.java:30`, extends `BasicTask<Void,Void>` = Swing Application Framework Task) | GUI-launched work, e.g. `StepMenu.StepAction` (`:175`) and `InterController` edit tasks |
| `cachedLow` (unbounded, `MIN_PRIORITY`) | `OmrExecutors.getCachedLowExecutor()` (`omr\util\OmrExecutors.java:108`) | **one task per step** (`SheetStub.doOneStep :517`), per-stub tasks in parallel book mode, batch/GUI CLI tasks (`MainGui.ready :616`) |
| `low` (fixed `cpus+1`, or 1 if `defaultParallelism` false, `MIN_PRIORITY`) | `getLowExecutor()` (`:134,365-374`) | per-**system** tasks of `AbstractSystemStep` (parallel mode only) |
| `high` (fixed `cpus+1`, `NORM_PRIORITY`) | `getHighExecutor()` (`:121,343-352`) | (defined; check callers — UNCLEAR §U3) |

- ⭐ **Two-level pool design avoids deadlock:** the step runs on a `cachedLow` thread and fans out onto the *separate* `low` pool, so the step thread never starves its own children.
- `defaultParallelism` (`OmrExecutors.java:62`, constant `useParallelism`, default true) gates both fixed pool sizes AND parallel-book mode; `processSystemsInParallel` (default false) is separate.
- `OmrExecutors.shutdown()` (`:172-193`) closes pools with a 60 s grace (`graceDelay`, `:231-234`) then `shutdownNow`; afterwards `getPool()` **throws `ProcessingCancellationException("Executor closed")`** (`:452-456`) until `restart()` — so late submissions after batch shutdown surface as cancellations.
- **Locks:** `Book.getLock()` (project zip file access; held in `loadBook`, `storeSheet`, `getSheet` unmarshal, `store`), `SheetStub.getLock()` (whole `reachStep`), `BookManager` `synchronized(books)`/`synchronized` methods, `Book.updateScores` is `synchronized`. Lock order seen in the code: stub lock (`reachStep`) → book lock (`storeSheet`/`getSheet`) — keep that order.
- **Per-thread logging context:** `LogUtil.start(stub|book)` / `stopStub()` / `stopBook()` (thread-local MDC) must be re-established on every worker thread (`doOneStep :519`, `Book:1977`, `AbstractSystemStep:153`) — omit it and per-sheet log lines/appenders are lost.
- `OmrStep` timeout: see §1.1 / §3.3.

## 8. OCR / Tesseract seam (relevant to the fork)

TEXTS is the only step with a native dependency. `omr\text\OcrUtil.java:60,79` holds a static `TesseractOCR.getInstance()`; `omr\text\tesseract\TesseractOCR.java` loads JavaCPP natives with `Loader.load(tesseract.class)` (`:382`, failure → `nativeLoaded=false`, warning) and `isAvailable()` = `useOCR` constant ∧ natives loaded ∧ a tessdata folder found (`:256-259`; folder via `TESSDATA_PREFIX` env, then `WellKnowns.CONFIG_FOLDER\tessdata`, `:116-149`). Versions are pinned in `app\build.gradle:26-28` (`tessVersion 5.5.2`, `leptVersion 1.87.0`, `jcppVersion 1.5.13`) with prebuilt JNI for windows-x86_64/linux/macos; `theTessdataTag = 4.1.0` (`gradle.properties:10`). No OCR ⇒ pipeline still completes, with no text/lyrics. → `text-ocr-tesseract.md` / `build-gradle-and-dependencies.md`.

## Cross-subsystem dependencies

- → `book-sheet-model.md` (Book/SheetStub/Sheet/Page/Score/Part/Staff/SystemInfo fields, JAXB persistence, `.omr` zip layout, versions/upgrade).
- → `image-run-lag-glyph.md` (Picture sources/tables, `RunTable`, lags/sections, glyph index) — consumed by steps 2–10, 17.
- → `steps-*.md` (per-step algorithm depth: scale/grid/headers → stems/beams/ledgers/heads → reduction/texts/measures/chords/curves → symbols/links/rhythms/page; exact filenames per `00-core.md` file map).
- → `sig-inters-and-relations.md` (`SIGraph`, `Inter` hierarchy, relations, `SigReducer`, the `UITask` edit model behind §3.6).
- → `score-and-musicxml-export.md` (`ScoreReduction`, `PartwiseBuilder`, `ScoreExporter`/`OpusExporter`).
- → `ui-swing.md` (`MainGui`, `StubsController`, `SheetAssembly`, boards/views, `StepMenu`, actions).
- → build/config files (`gradle.properties`, `app\build.gradle`, `buildSrc`) for Java/JavaCPP/Tesseract versions (`theMinJavaVersion = 25`, `gradle.properties:9`).

## Non-obvious gotchas

- ⭐ **Step order = enum order = persistence format.** `doneSteps` is stored as a name list; steps also gate on `compareTo`. Adding a step mid-enum shifts every `compareTo` comparison; renaming one orphans stored `.omr` data (`SheetStub.java:180-182`).
- ⭐ **You cannot "re-run just step N".** `force` resets to BINARY/GRAY and replays forward (§3.3). The Redo confirmation dialog (`StepMenu.java:211-221`) exists because of this.
- ⭐ **Steps run on a worker thread under a 120 s watchdog.** A long OCR or huge image can hit it; `future.cancel(true)` only interrupts — the step thread may keep mutating the `Sheet` after the caller has moved on (`SheetStub.java:550-558`). Constant: `Main.Constants.sheetStepTimeOut`.
- ⭐ **`StepException` ≠ failure of the sheet.** In system steps it is swallowed per system with a warning (`AbstractSystemStep:159-161`); a system silently ends up with partial data while `done(step)` still marks the step complete.
- ⭐ **Batch is the `OMR.gui == null` branch** — behavior differs there: auto-swap, auto-store after each step if `-save` (`SheetStub:546`), auto-discard of oversized/invalid sheets, exit-status logic.
- ⭐ `BookManager.books` is keyed by **absolute book path (or input path until first save)**; `renameBook` re-keys. A book loaded twice by different path spellings is two entries unless `toAbsolutePath()` equalizes them (`:175,208`).
- ⭐ `Book.reachBookStep` parallel phase 1 stops at `LINKS`; the early-parallel tasks `swapSheet()` in batch before RHYTHMS/PAGE re-load them from disk (`:1982-1984` then `reachStep(target,false)` at `:2026`) — so RHYTHMS/PAGE in a multi-sheet batch always start from a reloaded (`afterReload`) sheet. Bugs that appear only in that mode usually trace to `Sheet.afterReload`/transient rebuild.
- ⭐ A step is **not** the only place pipeline logic runs: `GridStep` updates book scores; `PageStep.doProcessPage` runs score-level `ScoreReduction`; `Book.transcribe` runs `reduceScores` after PAGE.
- ⛔ **Suspected bug — `StepPause` raised inside a step never arrives as `StepPause`.** `doOneStep` catches `StepPause` inside the worker callable (`SheetStub.java:530-534`), rethrows it, but the caller sees it wrapped in `ExecutionException` from `future.get(...)` (`:543`), which is not caught there (only `TimeoutException`, `:550`); `reachStep`'s `catch (StepPause)` (`:1437`) and `Book`'s (`:2027,2055`) therefore only ever fire for the *pre-step* check at `:1426-1427`. Latent today because nothing throws `StepPause` from inside a step.
- ⛔ **Suspected bug — parallel `AbstractSystemStep` swallows RuntimeExceptions.** `OmrExecutors.getLowExecutor().invokeAll(tasks)` (`AbstractSystemStep.java:174`) returns `Future`s that are **never inspected**; only `StepException` is caught inside the task (`:159`), so any `RuntimeException`/`ProcessingCancellationException` in `doSystem` is lost in parallel mode. In sequential mode the same exception is wrapped in a plain `RuntimeException` (`:184-185`), **losing its type** (a `ProcessingCancellationException` thrown inside `doSystem` will no longer match the `catch (ProcessingCancellationException)` in `Book.reachBookStep:2089` / `CLI.java:959`).
- ⛔ **Suspected bug — `StepMenu.StepAction` nulls its own `step` field** (`step = null;` at `omr\step\ui\StepMenu.java:193,204` — inside the anonymous `VoidTask`, `step` resolves to the **action's field**, `:162`). After the "Input file not found" / "Gray source not found" warning, that menu item holds `step == null` and the next click NPEs at `sofar.compareTo(step)` (`:184`).
- ⛔ **Suspected bug — `Sheet.initTransients` registers a null renderer.** `addItemRenderer(staffManager)` (`omr\sheet\Sheet.java:1232`) runs **before** `staffManager = new StaffManager(this)` (`:1285`); on a fresh/reset sheet it is null (the method ignores null, `:336`), so the `StaffManager` item renderer is never registered via this path (may be benign if it renders elsewhere — unverified).
- ⛔ **Suspected bug — `Sheet.afterReload` NPE guard.** `stub.getLatestStep()` can be `null` (no step done) and `latestStep.compareTo(...)` is dereferenced at `Sheet.java:405`; the blanket `catch (Exception)` (`:438`) turns it into a logged `error.in` warning and **skips the remaining upgrade checks** (`:413-421`).
- ⛔ **Quirk — `Book.export` reports success on per-score failures.** The score loop catches and logs each `ScoreExporter` exception then `return true` (`Book.java:652-660`), so the CLI's `-export` can exit "OK" with missing files.
- ⛔ **Quirk — `Book.reachBookStep` parallel branch ignores its `swap` argument** (decides by `OMR.gui == null`, `:1982`) and per-stub task always `return true` (`:1986`); failure is detected only via `ExecutionException`.
- ⛔ **Minor — `LedgersStep.displayUI`** does `sheet.getSystems().get(0)` (`LedgersStep.java:73`) with no empty check (debug topic only). **`OmrStep.getDescription()/getTip()`** null-fallbacks are dead code (`ResourceBundle.getString` throws, never returns null; `:158-163,192-197`). `BinaryStep.hasGray` (`:158`) is unused; `DeltaStep`/`TestStep` are dead.

## UNCLEAR — needs verification

- **U1.** Exact **sibling file names** for the "steps-*" group — this file names them by intent; reconcile with `00-core.md`'s final file map.
- **U2.** Where each step's **SCALE-time invalidation** is decided (`ScaleBuilder` → `decideOnRemoval`?) — only `LoadStep` was read to confirm the call.
- **U3.** Callers of `OmrExecutors.getHighExecutor()` (high-priority pool) — not audited; likely GUI/glyph-classifier work.
- **U4.** Whether `StaffManager` is rendered through another registration path (see `Sheet.java:1232` finding) — read `StaffManager`/`SheetEditor`/`SheetView` rendering to confirm or refute.
- **U5.** `AdvancedTopics.processSystemsInParallel` default is `false` as a **Constant**, but it is a user-pref-backed constant (`ui\action\AdvancedTopics.java:83`); effective value per install not checked (prefs/`run.properties`).
- **U6.** The `omrdataset` package (`org\audiveris\omrdataset\api`) and `app\src\test` were only located, not audited — out of scope here.
- **U7.** `MainGui.GuiExitListener.willExit` body (`:700+`) — shutdown/close sequence of books and executors in GUI mode was not read to the end.
- **U8.** Which of `ResidualBeamBuilder` / `ResidualClefBuilder` / weak-header-clef epilog are upstream vs fork-added: git history shows the weak-clef path arrived via upstream PR #1110 (`f04b34d51`); the Residual* builders' provenance was not checked.

---
*Authoring basis:* read in full or in relevant part — `Audiveris.java`; `omr\Main.java`, `OMR.java`, `OmrEngine.java`, `CLI.java` (checkParams, ProcessingTask); `omr\step\*` (all 12 core classes incl. `OmrStep`, `AbstractStep`, `AbstractSystemStep`, `LoadStep`, `BinaryStep`, `ScaleStep`, `ReductionStep`, `PageStep`, `StepPause`, `DeltaStep`, `TestStep`, `RunClass`, exceptions); every other step class (`GridStep`, `HeadersStep`, `StemSeedsStep`, `BeamsStep`, `LedgersStep`, `HeadsStep`, `StemsStep`, `CueBeamsStep`, `TextsStep`, `MeasuresStep`, `ChordsStep`, `CurvesStep`, `SymbolsStep`, `LinksStep`, `RhythmsStep`); `omr\sheet\Book.java` (reachBookStep, transcribe, export, store, updateScores, loadBook, createStubs, resetTo), `SheetStub.java` (reachStep, doOneStep, getSheet, reset*, invalidate, decideOnRemoval, swap/store), `Sheet.java` (ctors, reset, initTransients, afterReload, setImage/setBinary, store), `BookManager.java`, `SystemManager.allocatePages`; `omr\util\OmrExecutors.java`; `omr\ui\MainGui.java`; `omr\step\ui\StepMenu.java`/`StepMonitoring.java`; `omr\sig\ui\InterController.java` (epilog); `omr\text\tesseract\TesseractOCR.java`/`OcrUtil.java`; `gradle.properties`, `app\build.gradle`, `buildSrc` (versions/main class). Builder internals (e.g. `GridBuilder`, `BeamsBuilder`) were **not** read beyond their step entry points — the "Consumes/Produces" cells for them come from step Javadoc + the step's own `doit`/`doSystem`, not from the builders' code. **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
