# Audiveris — Testing & Regression

> **What this file is.** Scope: how Audiveris is tested — the **JUnit 4 unit-test tree** (`app\src\test\java\...`, 66 files), the **end-to-end MusicXML regression test** `XmlExportRegressionTest` and its fixtures (`data\regression`), the `-Pregression=` Gradle switch and `AUDIVERIS_UPDATE_BASELINE` baseline-refresh mechanism, the CI wiring in `build-and-test.yml`, and how to run / filter / add tests. It does **not** cover the app itself. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified for `XmlExportRegressionTest` (read in full), `CLITest`, `TrainedDataTest`, `BaseTestCase`, `AudiverisTest`, the test-related blocks of `app\build.gradle`, `build-and-test.yml`, and the `data\` listing; the other ~58 test classes were **inventoried by directory + `@Test`/`@Ignore` counts, not read** (listed in `## UNCLEAR`). Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`; `test\` below = `app\src\test\java\org\audiveris\omr\` unless prefixed. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`.

## 0. 60-second orientation

- **JUnit 4.13.2** (`app\build.gradle:150`), not JUnit 5; plus `jgrapht-ext 1.5.2` and `java-diff-utils 4.12` (used by the regression diff) as `testImplementation` (`:149-153`). One legacy base class still uses JUnit-3 `TestCase` (`test\util\BaseTestCase.java:32-33`).
- **Run:** `gradlew test` (root, `gradlew.bat test` on Windows) → `:app:test`. Working directory is `app\`; tests are hermetic via system property `audiveris.user.folder` = `app\build\test-user` (`app\build.gradle:520-521`) and `file.encoding=UTF-8` (`:270-272`). stdout/stderr are streamed and failures print the **full** exception (`:508-515`) so XML diffs show in the console.
- **Two very different kinds of test:** (1) ~60 fast **pure unit tests** (math, runs, moments, rationals, font alignment, CLI parsing …) with no OCR/GUI, and (2) **`XmlExportRegressionTest`** — launches a **separate JVM** running the *whole* batch pipeline on 11 sheet images and diffs the MusicXML against checked-in references. (2) dominates runtime (up to **15 min per file**, `XmlExportRegressionTest.java:124`) and needs **Tesseract English data**.
- **Regression switch:** `-Pregression=no_test` **excludes** the regression test; `-Pregression=test_update` sets env `AUDIVERIS_UPDATE_BASELINE=true` so the produced XML **overwrites** the references; **any other value or no property = run it normally** (`app\build.gradle:377-392`).
- ⭐ **CI runs the regression test on every `push`** (`build-and-test.yml:5` + `:77-78`; on a push `inputs.regression` is empty → `-Pregression=` → matches neither branch of `:384-391` → all tests run). Only a manual `workflow_dispatch` defaulting to `no_test` skips it.
- ⭐ **Fork-specific:** no fork tests exist. If you change pipeline behavior, the regression references (`data\regression\*.xml`) will legitimately change — refresh them deliberately (§5) and commit them as a **separate, reviewable change**.

## 1. Test tree inventory (`app\src\test\`)

`@Test`/`@Ignore` markers: **355 grep hits across 66 files** (grep counts lines containing `@Test`, `@Ignore` or `extends BaseTestCase` — an **approximate** activity measure, not a test count).

| Dir (`test\`) | Files | Notes |
|---|---|---|
| *(default package)* `AudiverisTest.java` | 1 | ⛔ **Dead**: body of `testMultipleCalls` is fully commented out (`:61-67`); refers to non-existent `data/examples/chula.png` (actual file: `data/regression/chula.png`). Always passes, tests nothing. |
| `CLITest` | 1 (12 `@Test`) | Parses args through `new CLI("AudiverisTest").parseParameters(...)` (`CLITest.java:42`): `-constant`/`-option` key forms (`key : value`, `key=value`, bare key), `-run` class (`org.audiveris.omr.step.RunClass`; bad class → `ClassNotFoundException` in message), `-sheets` lists + ranges (`"3-6"`, `"4 - 6"`, `"11 14"`), `-step PAGE`, `-step` with no arg errors, empty args, `-help -batch`. Dumps via `Dumping`. Pure arg-parsing; no pipeline. |
| `XmlExportRegressionTest` | 1 (2 `@Test`) | §3. |
| `glyph\GlyphFactoryTest` | 1 | |
| `image\` | 7 + resources | `ChamferDistance`, `ChamferMatching`, `ImageLoading` (loads `src\test\resources\...\image\{Dichterliebe01.pdf, SchbAvMaSample_rotated.pdf}` and compares to `-N.png` expected pages, `ImageLoadingTest.java:48-66`), `Mask`, `MedianGrayFilter` (one `@Ignore`, `:121`), `TemplateEvaluation` (6), `WatershedGrayLevel`. |
| `jaxb\{basic,facade,itf,refs,table}` | ~27 | **JAXB experiment fixtures** (`Day`, `Meeting`, `Purse`, `MyEntity`, `Apple`…`Universe`, `Table`…). **Most classes carry class-level `@Ignore`** (`facade\MyClass:47`, `itf\*`, `refs\*`, `table\Table:38`). Gradle excludes `**/jaxb/basic/**` and `**/jaxb/facade/**` outright (`app\build.gradle:378-380`). Only `table\TableTest` and `refs\TestRefs` are plausibly live (unverified). |
| `math\` | 11 | `BasicLine(Check/Test)`, `Clustering`, `GeometricMoments`, `Histogram` (15), `ImageUtil`, `InjectionSolver` (one `@Ignore`, `:75`), `NaturalSpline` (10), `PoorManAlgebra`, `Population` (5), `Rational` (18). |
| `moment\` | 3 | `ARTExtractor`, `LegendreMoments`, `MomentsExtractor` (**class-level `@Ignore`**, `:35`). |
| `run\` | 2 | `RunTable` (22), `RunTableBinding` (3). |
| `score\PartNamesTest` | 1 (7) | |
| `sheet\` | `ExportPatternTest` (10), `ParametersMarshalTest` (2), `stem\StemItemSortTest` (2) | |
| `sig\` | `GradesTest` (4); `inter\{ChordNameInterTest, FlagAttachmentTest (9), MetronomeInterTest (15), StaffBarlineInterTest (2)}` | ⛔ `ChordNameInterTest` is **class-level `@Ignore`** (`:31`) and its `@Test`s are commented out (`//    @Test`, `:38-59`) — the 90 grep hits are mostly comments. |
| `text\` | `TextWordTest` (8); `tesseract\{TesseractOrderTest (12), TrainedDataTest (8)}` | `TrainedDataTest` = pure byte-level tests of `TrainedData.engines(InputStream)` / `TrainedData.lacking(folder, "deu+ara+deu_frak", wantLstm)` using synthetic 24-entry headers (entry index **3 = legacy**, **17 = lstm**, `TrainedDataTest.java:157-160`), JUnit `TemporaryFolder` rule; no Tesseract install needed. |
| `ui\symbol\` | `AlignmentTest`, `MusicFontTest`, `TextFontTest` | Font/alignment; may need the `app\res` fonts (Bravura etc., downloaded by Gradle). |
| `util\` | `ArrangementsTest`, `BaseTestCase` (helper), `BrokenLineTest` (13), `NaturalSpecTest` (13), `StopWatchTest` | `BaseTestCase` = JUnit-3 `TestCase` + `assertNears(msg,a,b[,1E-5])` (`:55-72`), `checkException`, `print`, a dummy `testDummy`, `runTest` wrapper that prints a banner (`:99-106`). |
| `app\src\test\resources\...\image\` | 5 files | the PDF/PNG pair fixtures for `ImageLoadingTest`. |

⚠️ Tests are discovered by Gradle's JUnit-4 class scanning, **not** by `*Test` naming (e.g. `TestRefs`, `TestFacade`, `BasicLineCheck`, `MyBasicIndex` don't match); only the explicit excludes in `app\build.gradle:378-386` filter anything.

## 2. `data\` fixtures

| Path | Content |
|---|---|
| `data\examples\` | `Dichterliebe01.pdf`, `SchbAvMaSample.pdf` — sample inputs (**not referenced by any test**; `ImageLoadingTest` uses its own copies in `src\test\resources`). |
| `data\regression\` | **11 inputs + 11 reference `.xml`**: `BachInvention5.jpg`, `allegretto.png`, `batuque.png`, `carmen.png`, `chula.png`, `cucaracha.png`, `drum_notation_drumeo.png`, `drum_notation_mscore.pdf`, `hove.png`, `les_deux_coffrets.png`, `zizi.png`. |
| `data\regression\<name>.config\` | Per-input **user-config folder** copied into the hermetic user folder: `drum_notation_drumeo.config\{run.properties, drum-set.xml}` (run.properties sets `ProcessingSwitches.drumNotation/tremolos/smallHeads=true` and an empty `LogicalPart.defaultSingleStaffPartName`), `drum_notation_mscore.config\run.properties`. |
| `data\regression\<name>.target.xml` | **Hand-written desired output** where Audiveris is not yet correct (only `drum_notation_drumeo`, `drum_notation_mscore`). The `.xml` then holds *current* output so any change is still caught; the test merely **reports** distance to the target (§3). Never touched by update mode. |
| `<name>.xml.orig` | Backup of the previous reference written by update mode (ignored: `.gitignore:26` `*.orig`). |

`.gitignore` also ignores `data/args`, `data/benches`, `data/output/*`, `data/train/*.zip|*.csv`, `data/ocr`, etc. (`:39-54`) — not source fixtures.

## 3. `XmlExportRegressionTest` (`test\XmlExportRegressionTest.java`, 1016 lines)

Goal (class Javadoc `:63-115`): input image → full batch pipeline → MusicXML → **normalize** → diff against reference.

### 3.1 Test methods

- **`testAllReferenceConversions`** (`:229-342`): for each input in `data\regression` (`png|jpg|jpeg|pdf`, sorted, `:121,659-677`): fail if `<name>.xml` missing (unless update mode); copy input into a fresh temp dir `xml-export-*` (never touches the originals); build a **hermetic user folder** `tempDir\user` + copy `<name>.config\` into it (`prepareUserFolder` `:792-814`); run Audiveris (`:279-286`, actions `-transcribe -export`); read the single `.mxl`/`.xml` produced (`findSingleExportFile` `:566-584`, `readScoreXml` `:825-852` — for `.mxl` honours `META-INF/container.xml` rootfile, falls back to first non-META-INF `.xml`); `normalize`; `reportTarget`; in update mode write and `continue`, else `diffOf`. **All files are tested and failures are collected** into one final `fail(...)` listing each (`:334-338`). On a mismatch the temp dir is **kept** with `produced-normalized.xml` (`:319-323`) — path is printed ("Artifacts kept in: …").
- **`testBatchPrintWithoutOcr`** (`:353-412`): runs `zizi.png` with `-transcribe -export -print -constant …TesseractOCR.useOCR=false`; asserts no stack trace in the log (`STACK_TRACE` regex `:153`), the XML contains `<part ` and `<note `, **no `<words>`/`<credit-words>`**, and a `.pdf` print file exists starting with `%PDF-`. Temp prefix `xml-export-print-` (matches the CI artifact glob `/tmp/xml-export-*/`).

### 3.2 How Audiveris is launched (`runAudiveris`, `:926-982`)

Separate JVM: `<java.home>/bin/java` + JVM args (system property `audiveris.jvmArgs` = Gradle's `applicationDefaultJvmArgs` joined by `,` — `app\build.gradle:518` — else `DEFAULT_JVM_ARGS` `:130-135`) + `-D<WellKnowns.USER_FOLDER_PROPERTY>=<userFolder>` + `-cp <test JVM's java.class.path>` + **`org.audiveris.omr.Main -batch <actions> -output <tempDir> -constant … <input>`**. `cwd = app\` (`appFolder`, `:204,955`) because in dev mode `WellKnowns.RES_URI` is the relative path `res` (fonts/resources). `TESSDATA_PREFIX` set to an **isolated tessdata folder** containing only `eng.traineddata` (`prepareOcrData` `:445-481`: copy from the installed `TesseractOCR.getOcrFolder()` if present and non-empty, else **download** `https://raw.githubusercontent.com/tesseract-ocr/tessdata/main/eng.traineddata`, 30 s connect / 2 min read). 15 min timeout → `destroyForcibly` + `fail`. Non-zero exit → `fail` with the last 40 log lines.
- **Forced constants** (`:141-143`): `BookManager.useOpus=false` (exactly one export file per input) and `text.Language.defaultSpecification=eng`.

### 3.3 `normalize` (`:685-745`) — what is *ignored* in the diff

Whole-line drops: `<encoding-date>`, `<software>`, **entire `<credit>` blocks** (OCR titles/composer), `<display-step>`/`<display-octave>` inside a non-empty `<rest>`, `<system-distance>`, `<staff-distance>`. Per-line rewrites: `font-family`/`font-size` attributes removed; **all position attributes** (`default|relative|bezier-x|y[N]`) removed; text content of `<words>`/`<text>` blanked (`OCR_TEXT` keeps tags, drops text — OCR varies by platform); `<source>` and `source-file` misc-field reduced to the bare file name. Lines trimmed, blank lines dropped. ⭐ **Consequences:** a regression in **layout, positions, fonts, credits, lyrics/direction-word text, or rest placement is invisible to this test**; it detects only *content* changes (missing/extra symbol, pitch, duration, structure).

Diff = `DiffUtils.diff` on the normalized line lists → unified diff, **capped at 80 lines** (`MAX_DIFF_LINES`, `:156`) with `... and N more diff line(s)`.

### 3.4 `.target.xml` mechanism (`reportTarget`, `:883-904`)

If `<name>.target.xml` exists, count deltas between normalized target and normalized actual: prints `matches target, move <target> over <reference>` (0 deltas) or `N difference(s) left to target`. Informational only — it **never fails** a test. A passing `matches target` is the cue to promote the target to the reference by hand.

## 4. CI wiring (`.github\workflows\build-and-test.yml`)

- Triggers: **every `push`** and `workflow_dispatch` with input `regression` ∈ `no_test` (default) | `test` | `test_update` (`:4-16`). `permissions: contents: read`.
- Env: `TESSDATA_PREFIX=/home/runner/.config/AudiverisLtd/audiveris/tessdata` (`:24-25`); eng data installed via `.github\install-tessdata.sh eng` with `TESSDATA_TAG = theTessdataTag` (**4.1.0**, `gradle.properties:10`) and cached on key `<os>-tessdata-<tag>-eng` (`:49-60`).
- Steps: `./gradlew build -x test` (`:65-66`) → debug echo → *Update regression baseline?* (`if: inputs.regression =='test_update'` → `AUDIVERIS_UPDATE_BASELINE=true` into `$GITHUB_ENV`, `:72-75`) → *Unit-Test Audiveris* `./gradlew test -Pregression=${{ inputs.regression }}` (`:77-78`) → on `failure()` upload `app/build/reports/tests/`, `app/build/test-results/`, `/tmp/xml-export-*/` as artifact `test-failure-artifacts` (`:80-89`, `if-no-files-found: ignore`).
- **Mapping to the labels people use:** the "conditional regression test" = the `regression` input + `-Pregression` switch; the "update of regression baseline" = `test_update` (and the upstream commit `a2a3f17f0` "Update of regression baseline", 2026-12-03, which refreshed `data\regression`). The step names in the YAML are *Unit-Test Audiveris* and *Update regression baseline?*.
- Two real-world consequences: **`push` always runs the regression test** (see §0), and **a `test_update` CI run changes nothing durable** (§6).

## 5. How to run / extend

| Goal | Command (repo root, PowerShell: `.\gradlew.bat …`) |
|---|---|
| All tests incl. regression (default) | `gradlew test` |
| Fast unit tests only | `gradlew test -Pregression=no_test` |
| One class | `gradlew :app:test --tests "org.audiveris.omr.CLITest"` |
| One method | `gradlew :app:test --tests "org.audiveris.omr.CLITest.testSheetsRange"` |
| Regression only | `gradlew :app:test --tests "org.audiveris.omr.XmlExportRegressionTest"` |
| Refresh references | PowerShell: `$env:AUDIVERIS_UPDATE_BASELINE='true'; .\gradlew.bat :app:test --tests "org.audiveris.omr.XmlExportRegressionTest"` **or** `gradlew test -Pregression=test_update` (both set the env var; the property form sets it via `environment()` in the `test` task, `app\build.gradle:387-390`). Review `git diff data\regression`; `*.xml.orig` backups are git-ignored. |
| Reports | `app\build\reports\tests\test\index.html`, `app\build\test-results\test\*.xml` |

Prereqs for the regression test: **JDK 25** (`theMinJavaVersion`), network or an installed `eng.traineddata` (§3.2), the music fonts in `app\res` (downloaded by `downloadBravura`/`downloadJazzPerc`, `app\build.gradle:329-350`), and prebuilt bytedeco Tesseract/Leptonica for the host (or a local JNI build, `app\build.gradle:166-225`).
New pure unit test: JUnit 4 class under the matching `test\<pkg>\` dir; no registration needed. New regression case: drop `<name>.png|jpg|pdf` into `data\regression` (+ optional `<name>.config\run.properties`), run update mode once, **inspect** the generated `<name>.xml`, commit input + reference together.

## Cross-subsystem dependencies

- `build-gradle-and-dependencies.md` — the `test {}` blocks (`app\build.gradle:377-392,508-522`), `testImplementation` set, `tasks.withType(Test)` encoding.
- `packaging-ci-and-release.md` — the CI context for `build-and-test.yml`; install-tessdata script; cache.
- `app-startup-cli-and-config.md` — `CLI`/`Main` (`CLITest` target), `WellKnowns.USER_FOLDER_PROPERTY`, `-constant`/`-option` semantics, batch pipeline entry the regression test drives.
- `text-ocr-tesseract.md` — `TesseractOCR`, `TrainedData` (`engines`, `lacking`), `Language`, `useOCR` constant.
- `score-and-musicxml-export.md` — what the normalized XML represents; `-export`, `-print`.
- `persistence-omr-format.md` / `constants-and-params.md` — `-constant key=value` forcing; `run.properties` per-input config.
- `utilities-and-math.md` — the `math\`, `util\`, `run\` unit tests' subjects.

## Non-obvious gotchas

- ⭐ **`push` = regression test.** Any push to a fork branch runs the 11-sheet pipeline (long; needs eng tessdata). Use `workflow_dispatch` + `no_test` only for manual runs; there is no way to skip it on a push except editing the workflow.
- ⛔ **`test_update` in CI does not persist anything.** It rewrites `data/regression/*.xml` inside the runner workspace (`updateReference` `:1003-1015`), but the workflow has `contents: read`, no commit/push step, and uploads artifacts **only `if: failure()`** (`:80-82`) — a *successful* update run discards the new baseline. The real baseline refresh (commit `a2a3f17f0`) was necessarily done locally. (Hand-back note, not fixed.)
- ⛔ The `STACK_TRACE` log check only runs in `testBatchPrintWithoutOcr`; `testAllReferenceConversions` ignores logged exceptions as long as the exit code is 0 and one export file exists.
- ⚠️ Normalization **hides layout and OCR-text regressions** (§3.3). Don't read a green regression as "output unchanged".
- ⚠️ The reference set is **platform-sensitive in principle** (OCR `eng` model version, fonts); text is blanked precisely because of that. A new Tesseract/bytedeco bump can still flip detection of text-like glyphs → structural diffs.
- ⚠️ `ImageLoadingTest` compares against expected PNGs decoded from PDFs — sensitive to the PDF renderer (PDFBox) version.
- ⚠️ Excludes `**/jaxb/basic/**` + `**/jaxb/facade/**` are **path-based** (`app\build.gradle:378-380`); renaming those packages silently re-enables them.
- ⚠️ `AudiverisTest`, `ChordNameInterTest`, `MomentsExtractorTest` and most `jaxb\` fixtures contribute **zero** executed assertions; the JUnit report's test count therefore understates coverage gaps in `sig`/`moment`.
- ⚠️ `getJvmArgs` splits `audiveris.jvmArgs` on `,` (`:603`) — a JVM option containing a comma would break; none do today.
- Tests spawn `java` from the **test JVM's `java.home`** (`:936`): the regression test uses the Gradle test toolchain's JDK, not the fork's `C:\Dev\+JDK25+` unless Gradle itself is launched with it (the fork's `+Build+.bat` sets `JAVA_HOME` process-wide for this).

## UNCLEAR — needs verification

- ~58 test classes (everything except `CLITest`, `XmlExportRegressionTest`, `TrainedDataTest`, `AudiverisTest`, `BaseTestCase`, and header-level peeks) were inventoried, **not read**: which are live vs `@Ignore`d beyond the greps above, and which pass on this fork's HEAD, is unknown. **No `gradlew test` was run for this Guide.**
- Whether the regression test currently **passes** on `reprise` HEAD (fixtures date 2026-12-03; upstream HEAD `626e71549`).
- How `-Pregression=test` (explicit) differs from absence — by `app\build.gradle:383-391` there is **no** difference; the documented tri-state is only `no_test` / `test_update` / everything else.
- Exact Gradle toolchain/JDK used for `test` (no `toolchain {}` block seen; `sourceCompatibility` only, `audiveris-commons.gradle:82-84`) — the JVM running Gradle is what the spawned Audiveris JVM uses.
- Whether `TesseractOCR.getInstance().getOcrFolder()` (`:452`) can itself throw on a machine with no Tesseract/`TESSDATA_PREFIX` (it is inside the `try` whose `IOException` is wrapped, other exceptions are not).
- `refs\TestRefs`, `table\TableTest` live/ignored status; `ExportPatternTest`/`ParametersMarshalTest` dependencies on constants/state.

---
*Authoring basis: `app\src\test\java\org\audiveris\omr\{XmlExportRegressionTest,CLITest}.java` + `AudiverisTest.java` + `util\BaseTestCase.java` + `text\tesseract\TrainedDataTest.java` (read), `image\ImageLoadingTest.java` (grep), the whole `app\src\test` and `data\` directory listings, `@Ignore`/`@Test` greps, `app\build.gradle:140-165,377-392,505-522`, `.github\workflows\build-and-test.yml`, `.github\install-tessdata.sh`, `gradle.properties`, `.gitignore`, `git log` on the regression files (HEAD `5159b6414`). **Live source wins over this Guide.***
