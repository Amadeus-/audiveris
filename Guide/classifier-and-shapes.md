# Audiveris — Glyph-Shape Classifier, Neural Net, Samples/Training & the OMR-Dataset API

> **What this file is.** Scope: how a **glyph becomes a `Shape` candidate list** — `omr\classifier\*` (`Classifier` / `AbstractClassifier` / `BasicClassifier` / `ShapeClassifier`, `Evaluation`, the glyph descriptors `Geo/Art/Img/Mix` + `BasicNorms` + `ScaledBuffer`), the home-grown net `omr\math\NeuralNetwork` (+ `PoorManAlgebra`, the ND4J stand-in), the trained model `app\res\basic-classifier.zip` and how it is loaded/overridden, the **training material** (`Sample`, `SampleSheet`, `SheetContainer`, `SampleRepository`, `Tribe`/`TribeList`), the **training GUI** (`classifier\ui\*`: `Trainer`, `SampleBrowser`, …), the **export** side (`Annotations`, `AnnotationsBuilder`, `OmrShapeMapping`) and the **separate dataset API** `org\audiveris\omrdataset\api` (`OmrShape`, `SheetAnnotations`, `SymbolInfo`, …). It does **not** cover the per-builder *use* of the classifier (clef/key/time → `steps-grid-headers.md`; symbols → `steps-curves-symbols-links.md`) nor the `Shape` enum / `ShapeSet` / `ShapeChecker` internals beyond what the classifier touches. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified for everything cited with `path:line`; skimmed/not-traced items are in the footer and in `## UNCLEAR`. Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`; `omrdataset\` = `app\src\main\java\org\audiveris\omrdataset\`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`.
>
> **Reprise-side companions (link, don't duplicate):** `C:\Dev\+Reprise+\Guide\Audiveris\Audiveris-Recognition-Reference.md` (what Reprise sees of recognition quality) and `Audiveris-Quirks-Cheatsheet.md`. Nothing in them depends on the classifier internals described here.

## 0. 60-second orientation

- ⭐ **There is NO ONNX / DL4J / ND4J / external ML runtime.** `app\build.gradle` has no such dependency (verified: grep of `*.gradle` for `nd4j|dl4j|deeplearning4j|onnx` = no hit). The classifier is a **one-hidden-layer sigmoid MLP** written in `omr\math\NeuralNetwork` (JAXB-XML persisted). The *names* `DataSet` / `INDArray` / `Nd4j` that appear in `AbstractClassifier`/`BasicClassifier` are **in-house shims** in `omr\math\PoorManAlgebra.java` (`:65 DataSet`, `:97 INDArray`, `:339 Nd4j`, `Nd4j.EPS_THRESHOLD = 1e-5` `:341`) — leftovers of a removed DL4J classifier (`ShapeClassifier.java:77-97` has the dead `DeepClassifier` branches commented out; `BasicClassifier` javadoc says "pre-DL4J").
- **Single classifier:** `ShapeClassifier.getInstance()` ≡ `BasicClassifier.getInstance()` (`omr\classifier\ShapeClassifier.java:75-83`, lazy singleton `BasicClassifier.java:803-806`). `ShapeClassifier` is only a facade + the `reproducibility` constant (`:148`, default **false**).
- **Net shape (read from the bundled model header, `model.xml`):** `input-size=110`, `hidden-size=149`, `output-size=149`, `learning-rate=0.1`, `momentum=0.9`, `lambda=1.0E-4`, `epochs-total=100`. Input = `MixGlyphDescriptor` (99 ART moments + 10 geometric moments + 1 aspect = **110**, `MixGlyphDescriptor.java:45-50`). Output = one cell **per physical shape** (`Classifier.SHAPE_COUNT = 1 + Shape.LAST_PHYSICAL_SHAPE.ordinal()`, `Classifier.java:43`; `LAST_PHYSICAL_SHAPE = CLUTTER`, `Shape.java:552`). Hidden size is *defined* = output size (`BasicClassifier.createModel` `:178-188`).
- **Glyph → shapes in one breath** (`AbstractClassifier.evaluate` `:138-179`): `isBigEnough` (else a single **NOISE** eval) → features (110 doubles) → subtract `means`, divide `stds` (norms stored beside the model) → `NeuralNetwork.run` → 149 sigmoid grades → **sort by grade desc** → walk the list: stop when `count` reached or `grade < minGrade`; with `Condition.CHECKED` run `ShapeChecker.annotate` (may *change* the shape, e.g. `HW_REST_set` → `WHOLE_REST`/`HALF_REST`) and drop `failure != null`; de-duplicate by shape. Returns `Evaluation[]` (`shape`, `grade`, `failure`).
- **Where the main call is:** `SymbolsBuilder.evaluateGlyph` (`omr\sheet\symbol\SymbolsBuilder.java:191-237`): `classifier.evaluate(glyph, system, maxEvaluationCount=2, Grades.symbolMinGrade=0.15, EnumSet.of(CHECKED))` → one `Inter` per eval via `InterFactory.create` → mutually **excluded** (`Exclusion.OVERLAP`) with their siblings. Other callers: `ClefBuilder`, `ResidualClefBuilder`, `KeyExtractor`, `HeaderTimeBuilder` (2 sites), `MetronomeInter`, `NumberInter` (grep `ShapeClassifier.getInstance`).
- ⭐ **Default model + user override:** the default model is **inside the app** (`app\res\basic-classifier.zip`, entries `model.xml`, `means.xml`, `stds.xml`); a user-trained `basic-classifier.zip` in `WellKnowns.TRAIN_FOLDER` (`= CONFIG_FOLDER\train`, `WellKnowns.java:177`) is tried **first** and silently wins (§3).
- **Training is a developer/GUI feature**, not part of normal recognition: `Trainer` / `SampleBrowser` windows (§6) or nothing. The headless CLI never trains.
- **Two exports that look like "ML" but are not the classifier:** `-annotate` writes SMuFL-named symbol annotations for an *external* dataset/DL project (§8); `OmrShapeMapping` maps `Shape` ⇄ `OmrShape` for that.

## 1. Evaluation API — `Classifier` / `Evaluation` / `AbstractClassifier`

| Item | Where | Facts |
|---|---|---|
| `Classifier` interface | `omr\classifier\Classifier.java` | `evaluate(glyph, interline, count, minGrade, conds)` (**no system**, `:68`) and `evaluate(glyph, system, …)` (`:85`); `getNaturalEvaluations` = all `SHAPE_COUNT` evals **in `Shape` ordinal order**, no checks (`:148`); `isBigEnough(glyph, interline)` / `(weight)`; training: `train(samples, epochs)`, `stop()`, `reset()`, lambda/learningRate/momentum get/set, `addListener(TrainingMonitor)`. `Condition` = `ALLOWED` (blacklist — **not referenced by `AbstractClassifier.evaluate`**, see UNCLEAR U3) and `CHECKED`. |
| `Evaluation` | `omr\classifier\Evaluation.java` | `public Shape shape; double grade; Failure failure`. Magic grades: `MANUAL = 3` (user-assigned), `ALGORITHM = 2` (structurally assigned), neural grades are 0..1 (`:40-43`). `byReverseGrade` comparator (`:48`). Inner `Grade extends Constant.Double` (units "Grade") used by `Grades`/other `ConstantSet`s. `Failure{test}` accumulates `checker:checker…` names (`ShapeChecker.annotate` `:203-211`). |
| NOISE gate | `AbstractClassifier.java:248-260`, `:313-317`, `:416-418` | `isBigEnough` ⇔ `glyph.getNormalizedWeight(interline) ≥ minWeight` (`Scale.AreaFraction 0.04` = 4 % of interline²). Too small ⇒ returns the **shared static** `noiseEvaluations` array (`:91-93`, one `Evaluation(NOISE, ALGORITHM=2)`) — **never** goes through the net. ⚠️ shared mutable array: `CHECKED` callers could mutate it (see gotchas). |
| `ShapeChecker` | `omr\glyph\ShapeChecker.java:86` (`annotate :189`) | Per-shape checker list (`checkerMap`, only when `constants.applySpecificCheck`); each checker may set `eval.failure` or rewrite `eval.shape`. Not covered here; `glyphChecker` field of `AbstractClassifier` (`:101`). |
| `Grades.symbolMinGrade` | `omr\glyph\Grades.java:141-143` | **0.15**, the minimum NN grade for a symbol candidate. Other `Grades` constants are contextual-grade thresholds (→ `sig-inters-and-relations.md`). |

`Evaluation.shape` values returned by `getNaturalEvaluations` are `Shape.values()[s]` for `s < SHAPE_COUNT` (`BasicClassifier.java:255-267`) — i.e. **the network output index IS the `Shape` ordinal** (so only *physical* shapes can be output; logical ones such as `WHOLE_REST` get there only via `ShapeChecker`, `Shape.getPhysicalShape()` `Shape.java:827`).

## 2. Features — the glyph descriptors

All extend `GlyphDescriptor` (`omr\classifier\GlyphDescriptor.java`: `getFeatures(glyph, interline)`, `getFeatureLabels()`, `length()`, `export(radix, samples, withNorms)` → CSV in `TRAIN_FOLDER` named `<radix>.<descriptor>.csv`, last column = physical-shape ordinal).

| Descriptor (`name`) | Features | Used by |
|---|---|---|
| `MixGlyphDescriptor` (`"mix"`) | `ARTMoments` (20 angular × 5 radial, **minus the (0,0) term** = 99; `ARTMoments.java:38-44`) + first **10** `GeometricMoments` + **aspect** `height/width` (double division ⇒ `Infinity` on a zero-width glyph, no exception). Labels `F%02d%1d` + `GeometricMoments.getLabel(k)` + `"aspect"`. `LENGTH = 110` (`:50`). | **The only one actually instantiated by the engine**: `BasicClassifier` ctor `:135`; `SelectionPanel.java:389` (export). |
| `GeoGlyphDescriptor` (`"geo"`) | 10 geometric moments + aspect (`MOMENT_COUNT=10`, `LENGTH=11`). | nobody (dead; `Mix` reuses its `MOMENT_COUNT`). |
| `ArtGlyphDescriptor` (`"art"`) | 99 ART + 3 geometric (`getN11/N21/N12`) + normalized weight + aspect (`LENGTH = 99+5`). | nobody (dead). |
| `ImgGlyphDescriptor` (`<H>x<W>` = `"48x24"`) | raw pixels of `ScaledBuffer` (1152 doubles, 0 bg / 255 fg), **no labels** (`NO_LABELS`). | nobody (a commented-out line in `SelectionPanel.java:385`). |
| `ScaledBuffer` | `omr\classifier\ScaledBuffer.java:45-51,67-99` | `INTERLINE=5`, `WIDTH=24`, `HEIGHT=48`: glyph run-table buffer rescaled so interline = 5 px, pasted into a 24×48 buffer **centred on the glyph centroid** (not the box centre). Only the `Img` descriptor uses it. |
| `BasicNorms` | `omr\classifier\BasicNorms.java:31-55` | `means` + `stds` as `INDArray` (PoorMan). `train()` computes them from the training set and adds `EPS_THRESHOLD` (1e-5) to every std (`BasicClassifier.java:631-632`) "to avoid later division by 0". |

⭐ Moments (`omr\moments\*`, `Glyph.getARTMoments()`, `Glyph.getGeometricMoments(interline)`) are **interline-normalized** (the `interline` argument), so a given net works at any scan resolution. The `interline` passed is the **sheet** interline for `evaluate(glyph, system,…)` (`AbstractClassifier.java:130`), not the staff's specific one (→ `steps-grid-headers.md` Hand-back #3).

## 3. Model storage & loading — `BasicClassifier.load`

`BasicClassifier` ctor (`:133-148`): `descriptor = new MixGlyphDescriptor()` → `network = load(MODEL_FILE_NAME)` → if `null` ⇒ `new Network()` + `createModel()` (a **brand-new untrained** random net). `MODEL_FILE_NAME = "basic-classifier.zip"` (`:100`); zip entries `model.xml` (JAXB `<neural-network>`), `means.xml`, `stds.xml` (JAXB `<vector><value>…`) — `means.bin`/`stds.bin` constants (`:106,112`) are legacy and unused.

`load` algorithm (`:310-385`):
1. **User data first** — `getTrainFolder().resolve("basic-classifier.zip")` (`= CONFIG_FOLDER\train\…`). If it exists: open as zip filesystem (`ZipFileSystem.open`), `loadModel` + `loadNorms`, then `isCompatible(model, norms)` (`:276-304`): input labels == descriptor labels, output labels == `ShapeSet.getPhysicalShapeNames()`, `learningRate != 0`. Compatible ⇒ log `custom.classifier.data.found.at` and **use it**. Incompatible/exception ⇒ `warn` and fall through.
2. **Default data** — `UriUtil.toURI(WellKnowns.RES_URI, "basic-classifier.zip")` (`RES_URI` = `res` dir on disk in dev mode, `jar:` URL in a packaged jar, `WellKnowns.java:144-148`). If the URI is `jar:` the zip is **copied to a temp file** first (`:350-361`, "quick fix, TODO"), else opened in place; `loadModel`/`loadNorms`; **`isCompatible` is commented out for the default path** (`:371-379`) — a default model that disagrees with the current `Shape` enum / feature labels is used anyway.
3. Failure ⇒ `warn` + `return null` ⇒ untrained net (see ⛔ below).

`store()` (`:528-546`) always writes the **user** file in `TRAIN_FOLDER` (`ZipFileSystem.create`, replacing). `train()` ends with `store()`.

🔎 Git (all three on `upstream/development` **and** `origin/reprise`, via `git branch -r --contains`): the bundled zip was last changed by `d05f00c82` "New version of basic-classifier" (H. Bitteur, 2026-11-18); regularization (`lambda`) by `4870fc295` (2026-07-10); the `reproducibility` switch + seeded weights by `6384ccbc6` (A. Acosta, 2026-09-18); the linear **learning-rate decay** by `9e2cc15ac` (2026-10-13).

## 4. The network — `omr\math\NeuralNetwork`

- `@XmlRootElement("neural-network")`, `@XmlAccessorType(NONE)`; persistent: sizes, `learningRate`, `momentum`, `lambda`, `epochsTotal`, `inputLabels`/`outputLabels` (`StringArray` as `@XmlValue String[]`), `hiddenWeights[hidden][input+1]`, `outputWeights[output][hidden+1]` (**column 0 = bias**). `unmarshal(InputStream)` `:848`, `marshal(OutputStream)` `:422`; JAXB context lazily cached `:826`.
- **Forward** (`forward` `:270-292`): `sum = bias + Σ w[i+1]·in[i]` → `sigmoid(sum) = 1/(1+e^-x)` (`:557`) at **both** layers. **Outputs are independent sigmoids, NOT a softmax** — grades do not sum to 1; several shapes can be high at once. (A ReLU variant is commented out at every site.)
- **Init** (`createMatrix` `:805-821`): `amplitude · (1 − 2·rand)`, `amplitude` = `BasicClassifier.Constants.amplitude` **0.5**. Randomness is the static `random` (`:778`), reseeded by `NeuralNetwork.setSeed` (`:789`) — only when `ShapeClassifier.enforceReproducibility()` (`BasicClassifier.java:172-175`, `REPRODUCIBLE_SEED=123`).
- **Train** (`train` `:598-743`): plain **online back-prop (batch size 1)** with momentum and L2 weight decay. Per epoch `rate = learningRate · (epochs − epoch + 1)/epochs` (**linear decay to ~0**, `:625`), `multiplier = 1 − rate·lambda` applied to every weight after each update (`:660,668,678,686`). Output error term `δ·out·(1−out)` (`sigmoidDif(out)`, takes the already-activated value). After each epoch it notifies `TrainingMonitor`s (`mse`, hidden/output squared weights, every `getIterationPeriod()` epochs). `stop()` sets a `volatile` flag checked once per epoch (`:728`). `epochsTotal` is cumulative across sessions (persisted).
- **Defaults** (`BasicClassifier.Constants` `:761-798`): `learningRate 0.1`, `momentum 0.9`, `lambda 1e-4`, `maxEpochs 100`, `internalIterPeriod 1`, `dumpNetwork false`, `printWatch false`.
- `ChartListener` (`BasicClassifier.java:705-756`) opens **two JFreeChart Swing windows** during training; created only `if !GraphicsEnvironment.isHeadless()` (`:607-609`).

## 5. Samples & the repository (training material)

| Class | Role |
|---|---|
| `Sample` (`omr\classifier\Sample.java:46`) | `extends Glyph`; JAXB `shape` (logical `Shape`), `interline` (int, **final**), optional `pitch`. Transient `isSymbol` (font-built) / `isIgnored` (redundant font sample). `equals` is **reference equality** (`:181-184`). `getRecordableShape(shape)` (`:345`) maps to the physical shape if trainable and not NOISE. Normalized getters divide by `interline` / `interline²`. |
| `SampleSheet` (`SampleSheet.java:73`) | All samples of one sheet, `EnumMap<Shape, ArrayList<Sample>>` by **logical** shape; optional binary `RunTable` image of the sheet; entries `samples.xml` / `tribes.xml` / `image.xml` (`:82-88`). Null-shape samples are skipped with a warning (`:143-147`). |
| `SheetContainer` (`SheetContainer.java:64`) | `META-INF/container.xml` (`:73`): `HashMap<Integer(RunTable hash), List<Descriptor>>` + names/aliases — avoids loading every image; `forgeUnique(name)` appends `_NN` (`UNIQUE_PATTERN` `:76`). |
| `SampleRepository` (`SampleRepository.java:109`) | Whole store. **Global** repo = `TRAIN_FOLDER\samples.zip` (+ `images.zip`); **per-book** repo = `<book-folder>\<radix>-samples.zip` (`SAMPLES_PATTERN` `:147`, `getSamplesFile` `:1958`). `getGlobalInstance()` (`:1876`) loads lazily and is a `GLOBAL` static. `loadRepository` (`:1375-1434`): open zip → `SheetContainer.unmarshal` → `loadSamples` → **`buildSymbols()`** → (if `USE_TRIBES`) `loadTribes`. `storeRepository` (`:1825-1853`) writes only modified sheets. `STANDARD_INTERLINE = 20` (`:123`). |
| Font-based samples | `buildSymbols` (`:333-390`) fabricates **one artificial sample per (font family, trainable shape)** from the music fonts (`MusicFamily`) and text fonts (`TextFamily`: digits/pluckings/romans/`CLUTTER`) — virtual sheets named `"# SYMBOLS FROM FONT # <family>"` (`SYMBOLS_PREFIX` `:138`). `checkFontSamples` flags redundant ones `ignored`. ⚠️ `buildSymbols` is called **only inside** `if (Files.exists(samplesFile))` (`:1380-1409`): with **no `samples.zip` there are no font samples either** (only an info log `no.file.in.folder`). |
| `splitTrainAndTest` | `SampleRepository.java:1758-1817`: group by **physical** shape; shuffle (seeded `Random(123)` iff reproducibility); ≥2 samples ⇒ `train = floor(ratio·n)` capped at `maxTrainCount`, `test = ceil((1−ratio)·n)` capped at `maxTestCount` taken from the **tail**; exactly 1 sample ⇒ train only (warn); GUI defaults in `SelectionPanel.Constants` (`:315-336`): `minTrainCount 10`, `maxTrainCount 150`, `maxTestCount 50`, `trainRatio 0.8`. ✅ Disjointness holds by arithmetic: `floor(r·n) + ceil((1−r)·n) = n`, and the per-shape caps only shrink either range, so head `[0,trainActual)` and tail `[size−testActual,size)` never overlap (samples between them are simply unused when a cap binds). |
| `Tribe` / `TribeList` (`Tribe.java:42`, `TribeList.java`) | A "tribe" = a **head sample** + `goods` (compatible) + `members` (must grade lower than head) — meant to teach the classifier that sub-optimal candidates are *worse*. **Disabled**: `SampleRepository.USE_TRIBES = constants.useTribes` default **false** (`:129`, `Constants :2044`). |
| `SampleSource` (`SampleSource.java`) | Tiny interface `getTrainSamples()` / `getTestSamples()` + `ConstantSource` (same list for both). |
| `TrainingMonitor` | listener interface fed by `NeuralNetwork.train`. |

⭐ The repository is a **GUI-session store** (`SampleRepository` registers an `Application.ExitListener` that pops a "Save …?" `JOptionPane` when modified, `:2111-2146`; only when `OMR.gui != null`, ctor `:214-216`). In batch mode `Main` stores the global repo if modified (→ `app-startup-cli-and-config.md`).

## 6. Training GUI — `omr\classifier\ui\*`

Launch points: `GuiActions.java:282` (`Trainer.launch()`), global/local Sample Browser (`GuiActions.java:96-137`), per-book browser (`BookActions.java:262-268`).

| Class | Role |
|---|---|
| `Trainer` (`Trainer.java:72`, `extends OmrGui`) | Frame = `SelectionPanel` + one `TrainingPanel` + two `ValidationPanel`s (train-set, test-set) for **the** classifier (`definePanel(ShapeClassifier.getInstance())` `:181`). Can run **stand-alone** (`main` `:307`, `standAlone` flag `:88`). `Task` = (classifier, `Activity{INACTIVE,TRAINING,VALIDATION}`) with `PropertyChangeSupport` (`:324-390`). Window close ⇒ `ConstantManager.storeResource()` then `System.exit(0)` (`:91-102`, stand-alone only effect). |
| `SelectionPanel` | Pick repository/sheets/shape-range, split train/test (§5). |
| `TrainingPanel` | Epoch field (`classifier.getMaxEpochs()` default 100), progress bar, runs `task.classifier.train(samples, epochs)` (`TrainingPanel.java:509`) on a worker; shows `epochsTotal`, `mse`, `hiddenW2`, `outputW2`. |
| `ValidationPanel` | Runs `classifier.evaluate` over a sample set, prints accuracy; can send **false positives / weak negatives / weak positives** to the `SampleBrowser` (`:379,434,453`). |
| `SampleBrowser` (+ `SampleListing`, `SampleBoard`, `SampleController`, `SampleModel`, `SampleContext`, `SampleMenu`, `ShapeMenu`, `TribeMenu`, `TribesMenu`, `GradedSample`) | Browse/edit the repository (rename shape, remove sample/sheet, define tribes). Sample **evaluation board** uses `BasicClassifier.getInstance()` directly (`SampleBrowser.java:462`). `Waiter` inner class wraps loading. |

How samples get *into* the repository during normal use: manual shape assignment in the sheet editor and the `-annotate`/sample recording paths feed `SampleRepository.addSample` (`:245-317`) — traced to the call sites only, see UNCLEAR U4.

## 7. Preload & threading

- `ShapeClassifier` has a **static** `Future<Void> loading = OmrExecutors.getCachedLowExecutor().submit(() → ShapeClassifier.getInstance())` (`ShapeClassifier.java:47-59`) — class initialization alone kicks off the (1.5 MB XML, JAXB) model load on a low-priority pool thread. `ShapeClassifier.preload()` (`:125`) is an empty method whose only job is to trigger that class init; `MainGui.initialize` calls it only if constant `preloadCostlyPackages` is set (`MainGui.java:497-500`). Batch mode never preloads: the first `evaluate` pays the load.
- `BasicClassifier` is a **lazy holder singleton** (`LazySingleton.INSTANCE`, `:803`) ⇒ thread-safe init; `NeuralNetwork.run` allocates per call (`hiddens`/`outputs` null) ⇒ `evaluate` is re-entrant for concurrent systems. `train` is **not** thread-safe against concurrent `evaluate` on the same net.
- Static init order hazard: `AbstractClassifier` forces `WellKnowns.ensureLoaded()` first (`:79-82`) — needed because standalone `Trainer` can start here.

## 8. Export side — `Annotations`, `AnnotationsBuilder`, `OmrShapeMapping`

This is **not** used by recognition; it produces ground-truth style output from a *recognized* sheet for an external OMR-dataset / deep-learning project.

- Trigger: CLI option `-annotate` (`omr\CLI.java:725-727`, run at `:948-951` → `Book.annotate(validStubs)` `omr\sheet\Book.java:385-414` → `Sheet.annotate(Path)` `omr\sheet\Sheet.java:468-493`); also `BookActions.annotateBook` (GUI, `sheet\ui\BookActions.java:167`). Output: `<radix>.annotations.zip` (`Annotations.BOOK_ANNOTATIONS_EXTENSION`, `Annotations.java:34`) containing per sheet `<sheetId>.annotations.xml` + `<sheetId>.png` (**the BINARY run table rendered**, `Sheet.java:478-482`).
- `AnnotationsBuilder.processSheet` (`AnnotationsBuilder.java:166-186`): `SheetAnnotations` version `"1.0"`, `complete=false`, source = `TOOL_NAME + TOOL_REF`, per `SystemInfo` a `SystemAnnotator` → `SymbolInfo(OmrShape, interline, id, scale, bounds)` per exportable `Inter` (excluded classes: chords, bar connectors, beam groups, brackets, endings, repeat dots, sentences, staff barlines, time numbers, words — `:113-129`); special handling for barline groups (outer + inner symbols `:239-296`), keys (manual only exports individual alters `:324-329`).
- `OmrShapeMapping` (`OmrShapeMapping.java:35`): two `EnumMap`s built statically; `Shape → OmrShape` many-to-one (e.g. `BEAM` & `BEAM_HOOK` → `beam`), reverse built by inversion plus **manual adjustments** (`cClefAlto/Tenor → C_CLEF`, `articXxxAbove/Below → ACCENT/MARCATO…`, `keyFlat/Sharp/Natural`; `:73-97`). Commented-out lines mark unmapped shapes.

## 9. The separate dataset API — `org\audiveris\omrdataset\api`

A self-contained package (note the **different root**: `org\audiveris\omrdataset`, not `org\audiveris\omr`) carrying the OMR-Dataset contract; the app imports it for the export above. Files and sizes: `OmrShape.java` (510 lines), `OmrShapes.java` (307), `SheetAnnotations.java` (324), `SymbolInfo.java` (359), `TablatureAreas.java` (156), plus two `package-info.java`.

| Type | Facts |
|---|---|
| `OmrShape` (enum) | SMuFL-named subset (`brace`, `bracket`, `ledgerLine`, `barlineSingle`, …; grouped by SMuFL table numbers) + three extras the Javadoc names: `keyFlat`, `keyNatural`, `keySharp`. Constructor takes a human description string. **Independent of `omr.glyph.Shape`.** |
| `OmrShapes` | `NAMES` list, `EnumSet`s `HEADS`, `TIME_NUMBERS`, `TIME_PARTIALS`, `TIME_COMMONS`, … (the `TIME_COMBOS` set is commented out). Static helpers over `OmrShape`. |
| `SheetAnnotations` | `@XmlRootElement("Annotations")`: attrs `version`, `complete`; elements `Source`, `Page` (`SheetInfo{Image, Size, ExcludedArea…}`), repeated `Symbol`. `marshall(Path)` / `unmarshal(Path)` (`:162`, `:280`), `nextSymbolId`, `setIds`. |
| `SymbolInfo` | JAXB: `interline` (Double3Adapter), `id`, `scale`, `shape` (via `OmrShapeAdapter`), `Bounds` (Rectangle2D), nested `Symbol` list (`addInnerSymbol`), transient `invalid`. `afterUnmarshal` warns on a null shape (`:138-145`). |
| `TablatureAreas` | `@XmlRootElement("TablatureAreas")`, list of `Rectangle` areas; referenced only by `omr\misc\RunTablatureCheck` (a developer tool) and not by the recognition engine. |

## Cross-subsystem dependencies

- ← `steps-grid-headers.md` §7-9: `ClefBuilder`, `KeyExtractor`, `HeaderTimeBuilder` call `ShapeClassifier.getInstance().evaluate(…)` with `ShapeSet` restrictions; the classifier knows nothing about clef/key/time.
- ← `steps-curves-symbols-links.md`: `SymbolsBuilder` / `InterFactory.create(eval, glyph, staff)` turn `Evaluation`s into `Inter`s; `ResidualClefBuilder` (LINKS epilog), `MetronomeInter`, `NumberInter` also evaluate.
- → `image-run-lag-glyph.md`: `Glyph` (`getARTMoments`, `getGeometricMoments`, `getNormalizedWeight`, `getRunTable`/`getBuffer`), `omr\moments\*`, `RunTable`.
- → `constants-and-params.md`: constants in `AbstractClassifier`, `BasicClassifier`, `ShapeClassifier`, `SampleRepository`, `SelectionPanel`, `Grades`; scale-relative `Scale.AreaFraction minWeight`.
- → `app-startup-cli-and-config.md`: `WellKnowns.TRAIN_FOLDER`/`RES_URI`/`CONFIG_FOLDER`, `-annotate`, batch-exit store of the global repository.
- → `persistence-omr-format.md`: JAXB conventions shared (`Jaxb.Double1Adapter`, `ZipFileSystem`); the classifier/sample zips are **not** `.omr` files.
- → `utilities-and-math.md`: `NeuralNetwork`, `PoorManAlgebra`, `ZipFileSystem`, `Jaxb`, `ChartPlotter`, `StopWatch`.
- → `ui-swing.md`: the trainer windows use the JGoodies `FormBuilder`/`Panel` helpers and the BSAF `Application`.
- → `testing-and-regression.md`: **no classifier tests exist** (`app\src\test\java\org\audiveris\omr\classifier` is absent; verified).
- Reprise side: none — Reprise treats Audiveris as a black box (`C:\Dev\+Reprise+\Guide\Audiveris\`); a custom classifier would only be visible to Reprise through different recognition output.

## Non-obvious gotchas

- ⭐ **Output index == `Shape` ordinal.** Inserting/removing/reordering a `Shape` constant *before* `CLUTTER` silently misaligns the bundled model (default path skips `isCompatible`, §3.2), shifting every shape label by one — no exception. A model/`Shape` change must ship a **retrained** `basic-classifier.zip`.
- ⭐ **A stale user model wins.** A previously trained `…\train\basic-classifier.zip` (user config dir) overrides a *newer* bundled model whenever it is "compatible" by label equality — so after changing the app model, testers with an old custom model see no change. Delete it (or compare the `custom.classifier.data.found.at` log line).
- ⭐ **Grades are independent sigmoids**, not probabilities: `minGrade 0.15` + `count 2` means "up to two shapes ≥ 0.15", and two unrelated shapes can both be ~0.9.
- ⭐ `Evaluation.grade` `2`/`3` (ALGORITHM/MANUAL) are *sentinels* in the same field as 0..1 neural grades — comparisons like `grade < minGrade` treat them as "excellent".
- ⭐ `evaluate()` **mutates** `Evaluation.shape` through `ShapeChecker.annotate` (physical → logical) *after* sorting; the same shape may then appear twice, hence the `bests` de-dup loop (`AbstractClassifier.java:169-173`).
- ⭐ The Swing `ChartListener` + `JOptionPane` exit prompt make `train()`/repository code **GUI-coupled**; headless guards exist only for the charts (`:607`).
- ⛔ **Untrained-net NPE on load failure:** if both user and default loads fail, `BasicClassifier` ctor builds `new Network(); network.model = createModel()` (`:140-143`) with **`network.norms == null`**; the first `getNaturalEvaluations` → `normalize()` dereferences `network.norms.means` (`:462-466`) ⇒ NPE, and even without it the net is random noise. (Hand-back #1.)
- ⛔ **`ShapeClassifier.getInstance()` swallow-and-rethrow in the preload future** (`:47-59`) logs a warn and rethrows into a `Future` nobody `get()`s — a model-load failure during preload is **silent** until first use (then a second attempt hits the same untrained-net path). Low severity.
- ⛔ **`Condition.ALLOWED` is declared but `AbstractClassifier.evaluate` only tests `CHECKED`** (`:156`); the "blacklisted shape" feature the Javadoc promises (`Classifier.java:216`) is not applied here. (Hand-back #2; verify there's no other implementor — only `BasicClassifier` exists.)
- ⛔ **`SampleRepository.loadRepository` builds the font symbols only if `samples.zip` exists** (`:1380-1409`); a fresh machine training from "font samples only" gets an empty set. (Hand-back #3, low; may be intended.)
- ⛔ **`BasicClassifier.loadNorms` null-checks are dead:** `root.resolve(MEANS_XML_ENTRY_NAME)` never returns null, so a missing `means.xml`/`stds.xml` throws from `Files.newInputStream` (caught by `load`'s `catch Exception` → falls back) rather than returning the documented `null` (`:423-447`).
- Minor: `BasicClassifier.java:9` doc says "pre-DL4J" but no DL4J remains; `AbstractClassifier.getRawDataSet` builds `Nd4j` arrays from `double[][]` through the shim — fine, but the names are misleading when grepping for ND4J.

## UNCLEAR — needs verification

- **U1.** Exact size of `Shape` physical range vs `output-size=149`: the model header says 149; `SHAPE_COUNT` is computed from `CLUTTER.ordinal()` and was **not** counted against the enum here (only matches by construction when the model was trained on the current enum). A one-line unit/log check at load would settle it.
- **U2.** `GeometricMoments.getValues()` length vs `MOMENT_COUNT = 10` (`MixGlyphDescriptor.java:91-93` indexes `values[k]` for `k<10`): `omr\moments\GeometricMoments` was not read; assumed ≥ 10.
- **U3.** Whether any code path passes `Condition.ALLOWED` and expects blacklist filtering (grep `Condition.ALLOWED` not exhaustively done; only the interface and `EnumSet.of(CHECKED)` call sites were seen).
- **U4.** The full set of producers of `Sample`s outside the GUI (sheet-editor manual shape assignment → `SampleRepository.addSample`, `Sheet.getSampleRepository`, `-annotate`-time recording) — only `addSample` signatures and `SampleBrowser` were read; call chains not traced.
- **U5.** `SampleRepository` internals not traced: `checkAllSamples` (`:481`), `checkFontSamples` (`:569`), `shrink` (`:1717`), `loadAllImages` (`:1236`), `includeSampleSheet`/`includeRepository` merge logic, `purgeOrphanDescriptors`; `SheetContainer.HashMapAdapter`/`Descriptor`; `TribeList` bodies; `SampleListing`/`SampleController`/`SampleModel` UI logic.
- **U6.** `ShapeChecker` per-shape checkers (`:86-1060`) not read — which shapes are rewritten/failed and with what thresholds.
- **U7.** `ARTMoments` / `GeometricMoments` math, and `PoorManAlgebra.Matrix/Vector/Scalar` implementations (`mean`/`std` use population vs sample std?) were not read; matters only for re-deriving `stds.xml` externally.
- **U8.** Whether `Nd4j.read(DataInputStream)` (`PoorManAlgebra.java:376`) and the legacy `means.bin/stds.bin` constants are reachable (appear dead).
- **U9.** Provenance beyond the four commits named in §3 (all confirmed on `upstream/development`, `origin/development`, `origin/reprise` via `git branch -r --contains`): **no claim** about which other constants/logic here are fork-only vs upstream — run `git log -S`/`git blame` per item.

---
*Authoring basis:* read in full — `omr\classifier\{AbstractClassifier, BasicClassifier, ShapeClassifier, Classifier, Evaluation, GlyphDescriptor, MixGlyphDescriptor, BasicNorms, Annotations, SampleSource, ScaledBuffer, OmrShapeMapping (head)}`; `omr\math\NeuralNetwork`; `omr\classifier\ui\Trainer`; `omrdataset\api\{SymbolInfo (head), OmrShapes (head), OmrShape (head), TablatureAreas (head)}`. Read in the relevant part — `ArtGlyphDescriptor`, `GeoGlyphDescriptor`, `ImgGlyphDescriptor`; `Sample`; `SampleRepository` (header/constants/loadRepository/buildSymbols/splitTrainAndTest/storeRepository/static factories/inner classes); `SampleSheet`/`SheetContainer` (headers); `Tribe` (head); `AnnotationsBuilder` (head → `exportBarlineGroup`/`exportInter`); `SelectionPanel` constants; `TrainingPanel`/`ValidationPanel` (grep of train/evaluate sites); `SymbolsBuilder.evaluateGlyph` + constants; `ShapeChecker.annotate`; `Shape` (`getPhysicalShape`, `isTrainable`, `LAST_PHYSICAL_SHAPE`); `Grades` (symbolMinGrade); `WellKnowns` (RES_URI/TRAIN_FOLDER); `Sheet.annotate`, `Book.annotate`, `CLI` (`-annotate`), `MainGui` (preload); `PoorManAlgebra` (declaration outline only). Data inspected — `app\res\basic-classifier.zip` (entry list; `model.xml` attributes; `means.xml` head) via a read-only Python `zipfile` call. Git — `git log -- <file>` on `basic-classifier.zip` and `NeuralNetwork.java`; `git branch -r --contains` on `6384ccbc6`, `d05f00c82`, `f211587e1`. **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
