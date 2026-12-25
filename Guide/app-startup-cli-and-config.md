# Audiveris — App Startup, CLI & Config/Folder Surfaces

> **What this file is.** Scope: everything that happens **before and around** the OMR pipeline — the default-package launcher `Audiveris.java` (Windows Unicode-args fix), `omr\Main` (static-init order, startup phases, locale, batch-vs-GUI fork, exit status), `omr\CLI` (**every** args4j option + positional-argument task routing), `omr\WellKnowns` (identity, platform flags, how every config/data/log/temp/train/doc/examples folder is resolved per OS + env/system-property overrides), `omr\OMR`/`OmrEngine` (only the seam), `GlobalMessages`/`Translator`, `omr\log\*` + the LogBack config lookup, the **user-settings/config file inventory** (`run.properties`, `logback.xml`, `user-actions.xml`, …) and the `app\res\*` resource files with their loaders, plus the JVM-args/start-script wiring. The engine lifecycle + step dispatch are **not** repeated here (→ `architecture-and-pipeline.md`); the constant system's internals are in `constants-and-params.md`. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified for everything cited with `path:line`; anything not confirmed is in `## UNCLEAR`. Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` below is shorthand for `app\src\main\java\org\audiveris\omr\`. `res\` = `app\res\`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`. Provenance: `git log upstream/development..HEAD` over `Main/CLI/WellKnowns/constant/util\param/ProcessingSwitches/log/app\res` is **empty** — none of this is fork-added (only HEAD adds fork setup scripts).

## 0. 60-second orientation

- **`app\src\main\java\Audiveris.java:48`** — default-package `main`; only repairs Windows ANSI-mangled args (`fixWindowsArgs :75`), then `org.audiveris.omr.Main.main` (`omr\Main.java:199`).
- **`omr\Main.java`** — **class-init order is load-bearing** (`:69-78`): `WellKnowns.ensureLoaded()` → `new Constants()` → `readLocale()`. Then `main`: file log → `processCli` → (GUI log pane) → help/version early-exit → `OMR.engine = BookManager.getInstance()` → **GUI** `Application.launch(MainGui.class,args)` (`:265`) **or** **batch** `runBatchTasks()` (`:278`). No `-batch` ⇒ GUI.
- **`omr\CLI.java`** — args4j `Parameters` inner class (`:645-750`) holds all options; positional args become `CliTask`s by **file extension** (`getCliTasks :153`). `ProcessingTask.processBook :831` is the per-book driver (traced in the architecture file).
- **`omr\WellKnowns.java`** — static final folder constants resolved once at class-init (`:155-190`); `-Daudiveris.user.folder=<dir>` collapses CONFIG=DATA=LOG into one folder (`:90,498`).
- **`omr\log\LogUtil.java:201`** — 4-step LogBack config discovery (system prop → `CONFIG_FOLDER\logback.xml` → bundled `res\logback.xml` → hard-coded console). **`res\`** holds fonts, the pre-trained classifier zip, action/shortcut/drum/alias/ISO-639 XMLs, icons.

## 1. The launcher — `Audiveris.java`

| Item | Cite | Notes |
|---|---|---|
| `main(String[])` | `Audiveris.java:48-51` | `Main.main(fixWindowsArgs(args))`. This is the Gradle `mainClass` (= `rootProject.name`, `app\build.gradle:64`) and the jar `Main-Class` (`:373`). |
| `fixWindowsArgs` | `:75-111` | Windows only, and only if `args.length>0`. Calls `GetCommandLineW` + `CommandLineToArgvW` via private JNA interfaces `Kernel32`/`Shell32` (`:116,126`) and takes the **last `args.length` tokens** (`offset = argc - args.length`, `:93`) as the true Unicode args. `LocalFree` in `finally` (`:106`). |
| failure mode | `:89,103` | `argv==null`, `argc < args.length`, or **any** `Throwable` ⇒ silently returns the original (possibly mangled) args. |

⭐ Reason: the JVM launcher converts the command line to the ANSI code page *before* the JVM starts, so non-ANSI characters in file names (e.g. `ă`) become lookalike ASCII and file lookups fail (Javadoc `:57-69`). `-Dsun.jnu.encoding` cannot fix it. ⭐ Relies on the tail-alignment assumption: if the Windows command line has the app args **not** as its trailing tokens, the wrong tokens are returned silently.

## 2. `Main` — startup phases (`omr\Main.java`)

### 2.1 Class-init order (do not reorder)

```java
static { WellKnowns.ensureLoaded(); }            // :69  folders, LogUtil.initialize, disableDirectDraw/MediaLib, HiDPI
private static final Constants constants = new Constants();   // :74
static { readLocale(); }                          // :76  first constant read → resolves ALL Main constants (see ⛔ below)
private static Translator ct = new Translator(Main.class);    // :82
private static CLI cli;                           // :85  still null during the static init above
```

### 2.2 `main()` sequence

| # | Step | Cite | Notes |
|---|---|---|---|
| 1 | `LogUtil.addFileAppender()` | `:212` | **Always** (even for `-help`/`-version`): creates `LOG_FOLDER\<yyyyMMdd'T'HHmmss>.log` (`LogUtil.java:140`); empty/zero-byte logs accumulate on this machine for `-help`/`-version`/early-crash runs. |
| 2 | `processCli(args)` | `:215,323` | `new CLI(WellKnowns.TOOL_NAME)` + `parseParameters`. `CmdLineException` ⇒ logs + `Runtime.exit(1)` (`:335`). |
| 3 | GUI log pane | `:217-220` | `LogUtil.addGuiAppender()` iff not batch (even for `-help`). |
| 4 | startup banner | `:222-233` | locale; batch/interactive; replays `LogUtil.allInitialMessages()` (messages queued before the locale was known — translated now, `LogUtil.Message.translated :411`). |
| 5 | Java modules dump | `:236-241` | constant `showAllJavaModules` (default false). |
| 6 | `-help` | `:244-248` | `cli.printUsage()` then **return** (no engine, no executors). |
| 7 | `-version` | `:251-254` | `showEnvironment()` then return. Prints the `getEnvironment()` block (`:444-458`: version `TOOL_REF`, commit `TOOL_BUILD`, OS, arch, JVM, **OCR engine** via `TesseractOCR.getInstance().identify()` ⇒ loads JavaCPP natives) only if constant `showEnvironment` (default true); `showAllEnvironmentVariables` (default false) logs sorted `System.getenv()`. |
| 8 | `initialize()` | `:257,167` | only `OmrExecutors.restart()`. |
| 9 | engine | `:260` | `OMR.engine = BookManager.getInstance()`. |
| 10a | **GUI** | `:262-265` | `Application.launch(MainGui.class, args)` (BSAF). `MainGui.initialize :483` (L&F, fonts, optional `preloadCostlyPackages` → `ShapeClassifier.preload()`/`PartwiseBuilder.preload()`), `startup :624` (`OMR.gui = this :634`, menus, layout, drop handler, `show(frame)`), `ready :587` (exit listener, `Versions.considerPolling()`, `Languages.checkSupport()`, then each CLI task **submitted** to `OmrExecutors.getCachedLowExecutor()` `:614-617`). Exit: `GuiExitListener.willExit :701` closes books then **`ConstantManager.storeResource()` `:730`**. |
| 10b | **batch** | `:266-317` | `Languages.checkSupport()` (**comment `:271` — no release-version poll in batch, issue #562**), `runBatchTasks()`, `OmrExecutors.shutdown()`, store global `SampleRepository` if modified, `storeResource()` iff `persistBatchCliConstants`, then `System.exit(status)` only on failure(+1)/timeout(+2). |

`runBatchTasks :358-405`: sequential by default (each `task.call()`, exception ⇒ `failure=true`, continue); parallel (`invokeAll` on `cachedLow`) iff constant `runBatchTasksInParallel`.

### 2.3 `Main.Constants` (`:465-500`) — qualified keys are `org.audiveris.omr.Main.<name>`

| Constant | Type / default | Meaning |
|---|---|---|
| `locale` | String `"en"` | App locale; read at class-init (`readLocale :345`), written by `setLocale :415` (GUI language choice). |
| `supportedLocales` | String `"de,en,fi,fr,ro,zh,zh_TW"` | Comma list offered by the GUI (`getSupportedLocales :143`). Must stay in sync with the `*_xx.properties` bundles. |
| `sheetStepTimeOut` | Integer `120` s | Per-step watchdog (`getSheetStepTimeOut :135`; consumer `SheetStub.doOneStep`). |
| `persistBatchCliConstants` | Boolean `false` | Persist CLI-defined constants after a batch run. |
| `runBatchTasksInParallel` | Boolean `false` | Parallel CLI tasks in batch. |
| `showEnvironment` / `showAllEnvironmentVariables` / `showAllJavaModules` | Boolean `true` / `false` / `false` | `-version` / startup diagnostics. |

## 3. `CLI` — every option (`omr\CLI.java`)

Parser config (`:121-124`): `withAtSyntax(true)` (an arg `@file` expands the file; **one item per line, blank line = empty item**, class doc `:76-81`), usage width 100, **no option sorting**, defaults hidden. Usage text keys live in `omr\resources\CLI.properties` (+ `_de/_fi/_fr/_ro/_zh/_zh_TW`). Every arg is `trim()`med and legacy **`-option` is rewritten to `-constant`** (`:306-308`).

| Option | Field (`:line`) | Type / handler | Effect |
|---|---|---|---|
| `-batch` | `batchMode :649-650` | boolean | Run with no GUI. **Absent ⇒ interactive.** `-batch` with no inputs just exits. |
| `-constant <key=value>` | `constants :653-654` | `PropertyOptionHandler` (`:994-1045`) → `Properties` | Repeatable; each value is parsed with `Properties.load(StringReader)` (**so `\` is an escape char and `:`/`=`/space are separators** — see ⛔ gotcha). Overrides source+user values (`ConstantManager.addConstant :186-199`). Key = `<fully.qualified.OwnerClass>.<fieldName>`. |
| `-export` | `export :657-658` | boolean | Export MusicXML (`Book.export`, which transcribes first). |
| `-force` | `force :661-662` | boolean | Force step/transcribe re-processing (→ `reachBookStep(..., force, ...)`). |
| `-help` | `helpMode :665-666` | `help=true` | Print usage then stop (`Main:244`). |
| `-output <folder>` | `outputFolder :669-670` | `Path` | Base output folder; **wins over** the persisted `BookManager.baseFolder` and over "next to input" (`BookManager.getBaseFolder :445-451`, `getDefaultBookFolder(Book) :499-503`). Interactive `setBaseFolder` nulls it (`BookManager:660`). |
| `-playlist <file.xml>` | `playListPath :673-674` | `Path` | Build a compound book (batch: `PlayList.load` + `buildCompound`, target `<playlist-name>.omr` beside the playlist; GUI: just opens Split&Merge). Its task is added **first** (`:158-160`). |
| `-print` | `print :677-678` | boolean | Print book PDF (`-print.pdf`). |
| `-save` | `save :681-682` | boolean | Batch: store the book after every successful step (`SheetStub:546`). |
| `-sheets <spec…>` | `sheets :685-686` | `IntArrayOptionHandler` (`:594-637`) | List/ranges, e.g. `1 4-5`; **consumes every following token until one starts with `-`** (`:626`), decoded by `NaturalSpec.decode`. `getSheetIds :742` → null = all sheets. |
| `-step <step>` | `step :689-690` | `StepOptionHandler` (`:1083-1124`) | `OmrStep.valueOf(name)` (case-sensitive upper-case enum name, 20 values); bad name ⇒ `CmdLineException(invalid.step.name)`. |
| `-swap` | `swap :693-694` | boolean | Swap every sheet out after processing (also forced on in batch). |
| `-transcribe` | `transcribe :697-698` | boolean | Transcribe whole book. `checkParams :135-142` forces `step = OmrStep.last()` and **rejects** an explicit different `-step`. |
| `-upgrade` | `upgrade :701-702` | boolean | Upgrade book file (batch also upgrades if `Book.batchUpgradeBooks()`). |
| `-version` | `versionMode :705-706` | `help=true` | Print version/environment then stop. |
| `--` | `arguments :709-712` | `@Argument` + `StopOptionHandler` | End-of-options marker; remaining items = `List<Path>` inputs. |
| `-run <class>` | `runClass :718-719` | `ClassOptionHandler` (`:427-468`) | *(advanced)* `Class.forName`; must have ctor `(Book, SortedSet)` and extend `RunClass` — instantiated reflectively in `processBook :914-930`. |
| `-sample` | `sample :722-723` | boolean | *(advanced)* produce symbol samples (`Book.sample`). |
| `-annotate` | `annotate :726-727` | boolean | *(advanced)* produce symbol annotations (`Book.annotate`). |

**Positional args → tasks** (`getCliTasks :153-178`): each arg is trimmed, `\`→`/`, empty skipped; then **by extension only** — `*.omr` ⇒ `BookTask` (`engine.loadBook`), `*-samples.zip` (`"-" + SampleRepository.SAMPLES_FILE_NAME`, value `"samples.zip"`) ⇒ `SamplesTask` (`includeSamplesFile`), **anything else ⇒ `InputTask`** (`engine.loadInput`, i.e. treated as an image/PDF). `CliTask.call :500` first checks the file exists (throws `RuntimeException`), `radix` = alias (`BookManager.getAlias`) else name-sans-extension. `InputTask.openBookDialog :570` pops the book-parameters dialog only when `OMR.gui != null`.

Accessors used elsewhere: `isBatchMode/isHelpMode/isVersionMode/isSave/isSwap`, `getConstants`, `getOutputFolder`, `getPlayListPath`, `nullifyOutputFolder`, `printUsage :348` (also prints the 20 step names + tips, `%-10s : %s`).

## 4. `WellKnowns` — identity, platform, folders (`omr\WellKnowns.java`)

### 4.1 Identity (from generated `ProgramId`)

`COMPANY_NAME`, `COMPANY_ID`, `TOOL_NAME`, `TOOL_ID`, `TOOL_REF`, `TOOL_BUILD` (`:62-80`) come from **`app\build\generated-src\org\audiveris\omr\ProgramId.java`**, generated by Gradle `generateProgramId` (`app\build.gradle:456-485`, `onlyIf commitChanged`, depends on `getCommit` = `git log -n1 --pretty=%H`). Values: `companyName = "Audiveris Ltd."`, `companyId = "AudiverisLtd"`, `programName = "Audiveris"` (= `rootProject.name`), `programId = "audiveris"`, version = `project.version`, build = commit hash (`buildSrc\...\audiveris-commons.gradle:56-60`). `TOOL_PREFIX = "/AudiverisLtd/audiveris"` (`:83`). `FLATPAK_ID` = env `FLATPAK_ID` (`:74`).

### 4.2 Platform flags (`:97-128`)
`WINDOWS`, `MAC_OS_X`, `UNIX` (= neither), `FLATPAK`, `WINDOWS_64` (env `ProgramFiles(x86)` present), `OS_ARCH`, `FILE_ENCODING` (**forced `"UTF-8"` by `System.setProperty("file.encoding")`, `:483-491`** — cosmetic after JVM start), `FILE_SEPARATOR`, `LINE_SEPARATOR`, `STD_OUT_ERR` (system prop `stdouterr`; **unused anywhere**).

### 4.3 Program (read-only) area

| Constant | Cite | Value |
|---|---|---|
| `CLASS_CONTAINER` | `:135` | URI of `WellKnowns`' code source. |
| `RUNNING_FROM_JAR` | `:144` | container URI ends with `.jar` (case-insensitive). |
| `RES_URI` | `:147` | jar: classloader resource `"res"` (jar task copies `app\res` into `res\`, `app\build.gradle:363-365`); dev (class files): **`Paths.get("res").toUri()` — relative to the JVM working dir** ⇒ must run with cwd = `app\` (Gradle `run` default `workingDir`). |

### 4.4 Folder resolution — `getFolder(kind)` (`:496-511`)

Order: **(1)** system property `audiveris.user.folder` (`USER_FOLDER_PROPERTY :90`, added upstream by `f8a05c45b`, meant for hermetic tests): if non-empty, **that single absolute folder is returned for ALL of CONFIG, DATA and LOG**; **(2)** by OS:

| Constant | Windows (`:571-592`) | macOS (`:551-566`) | Linux/Unix (`:516-546`) |
|---|---|---|---|
| `CONFIG_FOLDER` (`:155`) | `%APPDATA%\AudiverisLtd\audiveris\config` | `~/Library/Application Support//AudiverisLtd/audiveris` | `$XDG_CONFIG_HOME/AudiverisLtd/audiveris` (Flatpak: `$XDG_CONFIG_HOME` itself) else `~/.config/AudiverisLtd/audiveris` |
| `DATA_FOLDER` (`:162`) | `<Documents>\Audiveris` (`FileSystemView.getDefaultDirectory()` + `TOOL_NAME`) | `~/Library//AudiverisLtd/audiveris/data` | `$XDG_DATA_HOME/AudiverisLtd/audiveris` (Flatpak: itself) else `~/.local/share/AudiverisLtd/audiveris` |
| `LOG_FOLDER` (`:187`) | `%APPDATA%\AudiverisLtd\audiveris\log` | `~/Library//AudiverisLtd/audiveris/log` | `$XDG_CACHE_HOME/AudiverisLtd/audiveris/log` (Flatpak: `…/log` under it) else `~/.cache/AudiverisLtd/audiveris/log` |
| derived | `DOC_FOLDER = DATA\www` (`:168`, **unused**), `EXAMPLES_FOLDER = DATA\examples` (`:174`, default image-open folder: `BookManager.Constants.defaultImageFolder :781`), `TRAIN_FOLDER = CONFIG\train` (`:177`), `DEFAULT_BASE_FOLDER = DATA` (`:180`, default output base: `BookManager.Constants.baseFolder :773`), `TEMP_FOLDER = LOG\temp` (`:190`) | same | same |

(`//` in the macOS strings is a literal double slash from `"/Library/" + TOOL_PREFIX` — harmless, `Paths` normalizes.) This machine (Windows): `C:\Users\Andy\AppData\Roaming\AudiverisLtd\audiveris\{config,config\tessdata,log,log\temp}` — verified on disk; `run.properties` absent here.

### 4.5 Static-init side effects (`:192-219`)
1. `LogUtil.initialize(CONFIG_FOLDER, RES_URI)` (**before** `LOG_FOLDER` exists), 2. `createFolder(LOG_FOLDER)`, 3. `logDeclaredData()` (TRACE only), 4. `createFolder(TEMP_FOLDER)`, 5. `disableDirectDraw()` (`sun.java2d.d3d=false` unless user set), 6. `disableMediaLib()` (`com.sun.media.jai.disableMediaLib=true`), 7. **`enableHiDpiScaling()` (`:293-339`, Unix only)**: skipped if `sun.java2d.uiScale`/`flatlaf.uiScale` already set; scale from `GDK_SCALE` env → `Xft.dpi` via JNA/Xlib (`getXftScale :349`, rounded to 0.05) → GTK3 monitor scale (`getGdkMaxScale :374`); Java2D gets the integer part, FlatLaf the fractional ratio. ⭐ `CONFIG/DATA/LOG/…` folders are created lazily by their users (`getTrainFolder(true)`, `TesseractOCR.findOcrFolder`, `ConstantManager.store`); only LOG and TEMP are created at startup.

## 5. `OMR`, `OmrEngine`, `GlobalMessages`, `Translator`

- `omr\OMR.java` — two statics `engine` (`:62`) / `gui` (`:65`) + extension constants `.omr .mxl .mvt .opus.mxl .xml -print.pdf` and sheet suffix `#` (`:38-59`). `OMR.gui == null` **is** the batch test. `OmrEngine` (interface) / `BookManager` (impl) → `architecture-and-pipeline.md §1.2`.
- `omr\GlobalMessages.java:31` — **empty marker interface**; its sibling bundle `omr\resources\GlobalMessages*.properties` is the shared message pool used by the no-arg `Translator()` (`util\Translator.java:56-63`) — referenced by 29 files (`logging.config.found.at`, `logging.file`, `logging.minimal.config`, `default.set.to`, `unit.manager.all.units`, `NO_OCR`…).
- `util\Translator` — `trans(key, args…)` = bundle lookup (`ResourceUtil.getBundle(cls)` → `<package>.resources.<SimpleName>`, `ResourceUtil.java:60-66`) then `ResourceUtil.format` (`MessageFormat` with `'` **preserved**, `:79-84`). A missing key logs an error and **returns the key**; a key containing a space logs `"Space found in resource key"` (`:118-120`) but still looks it up.

## 6. Logging (`omr\log\*`, `res\logback*.xml`)

### 6.1 `LogUtil.initialize` — config discovery (`LogUtil.java:201-280`), first hit wins

| # | Source | Cite | Behavior |
|---|---|---|---|
| 1 | system property `logback.configurationFile` pointing at an existing file | `:205-215` | used as-is; queues info message `logging.config.found.at`. (A property pointing at a **missing** file silently falls through.) |
| 2 | **`CONFIG_FOLDER\logback.xml`** | `:218-225` | sets the system property to it. User override point. |
| 3 | bundled **`res\logback.xml`** | `:228-251` | from the jar it is **copied to a temp file** (`Files.createTempFile("logback-",".xml")`, `deleteOnExit`) because LogBack needs a file; in dev it is the file under `res\`. |
| 4 | hard-coded fallback | `:257-279` | console appender `"%-5level %caller{1} [%X{BOOK}%X{SHEET}] %msg%n%ex"`, root INFO, `StatusPrinter.print`. |

`res\logback.xml` (21 lines) is only an example/stub that `<include optional>`s `res\logback-elements.xml` twice (`resource=` for jar, `file=` for dev) and shows commented per-class `<logger>` lines. `res\logback-elements.xml` defines: `CONSOLE` appender (pattern `%-5level [%X{BOOK}%X{SHEET}] %25replace(%file){'\.java$',''} %-4line | %msg%n%ex`), root INFO → CONSOLE, and `WARN` loggers for `org.nd4j.nativeblas.*` and `org.reflections.Reflections`. ⭐ The **FILE** and **GUI** appenders are intentionally *not* in XML (OS-dependent/dynamic) — see below. To raise a class to DEBUG put a `<logger name="…" level="DEBUG"/>` in `CONFIG_FOLDER\logback.xml` (copy `res\logback.xml`).

### 6.2 Appenders and MDC

| Piece | Cite | Notes |
|---|---|---|
| `LogUtil.addFileAppender` | `:130-154` | appender `FILE` on root; file `LOG_FOLDER\<yyyyMMdd'T'HHmmss>.log`, `append=false`; pattern `%date %-5level [%X{BOOK}%X{SHEET}] %25replace(%file){'\.java$',''} %-4line | %msg%n%ex`. **One new file per run, never rotated/pruned.** |
| `LogUtil.addAppender(name, folder)` / `removeAppender` | `:100-122,290` | per-book file `<folder>\<radix>-<yyyyMMdd'T'HHmm>.log`, batch only (`CLI:842-844`), removed in `finally` (`CLI:981-983`). Attached to **root with no filter** — see ⛔ gotcha. |
| `LogUtil.addGuiAppender` | `:163-174` | appender `GUI` = `LogGuiAppender`; not batch. |
| `LogGuiAppender` | `log\LogGuiAppender.java:40-97` | static `ArrayBlockingQueue<ILoggingEvent>(10_000)` (`:49`, "cannot be a Constant, for elaboration dependencies"); `append` = `offer` (**drops silently when full**) + `OMR.gui.notifyLog()`. `getEventCount/pollEvent` are drained by `LogPane`. |
| MDC keys | `LogUtil:69,72,305-361` | `BOOK` (alias else radix), `SHEET` (stub number). `start/stop*` are **no-ops on the EDT** and must be re-done on every worker thread. |
| `toLevel :372` | | unknown level string ⇒ INFO. |
| `LogUtil.Message` | `:392-422` | deferred-translation message (level, key, args) queued before locale is known. |
| `LogPane`, `LogStepAppender`, `LoggingStream` | `log\` | `LogPane` = GUI log window. **`LogStepAppender` (INFO+ ⇒ `StepMonitoring.animate()`) and `LoggingStream` (stdout/err → logger) have no references in source or `res\*.xml`** — dead unless a user `logback.xml` names `LogStepAppender`. |

## 7. User-settings / config file inventory

All under `WellKnowns.CONFIG_FOLDER` unless noted. "Merge" = how the user file combines with the bundled `res\` one.

| File (in `CONFIG_FOLDER`) | Loader (cite) | Written by app? | Merge semantics |
|---|---|---|---|
| **`run.properties`** | `constant\ConstantManager.java:137,151` | **yes** (`storeResource :270`: on GUI exit `MainGui:730`, `Trainer:97`, `BookManager.setCompression :697`, batch iff `persistBatchCliConstants` `Main:294`) | `key=value` per constant, only values ≠ source (`UserHolder.cleanup :403-421`), UTF-8 (`:365,438`). → `constants-and-params.md`. |
| **`logback.xml`** | `LogUtil.initialize :218` | no | replaces the bundled one entirely (step 2 above). |
| **`user-actions.xml`** | `ui\action\ActionManager.loadAllDescriptors :184-208` | no | **additive** after `res\system-actions.xml` (system mandatory → `logger.error` if missing; user optional). |
| **`shape-shortcuts.xml`** | `sig\ui\ShapeShortcuts.loadAllConfigurations :180-208` (save `:271`) | **yes** (`saveUserShortcuts`) | system loaded first, user **overlays** (maps merged, then reverse maps rebuilt). Unknown set/shape names ⇒ warning, skipped. |
| **`drum-set.xml`** | `score\DrumSet.loadAllConfigurations :167-197` | no | system first, then user entries merged by staff line-count/pitch/motif. |
| **`alias-patterns.xml`** | `sheet\AliasPatterns.loadAliasPatterns :125-169` | no | user file read **first**, then `res\` — patterns from **both** accumulate (order user→res; first match wins at use). Gated by constant (`useAliasPatterns :179`). |
| **`plugins.xml`** | `plugin\PluginsManager.loadPlugins :198-225` (file name `:79`) | no | optional; absent ⇒ no plugins. |
| **`tessdata\`** | `text\tesseract\TesseractOCR.findOcrFolder :120-152` | folder auto-created | order: env **`TESSDATA_PREFIX`** (if a directory) → `CONFIG\tessdata` (created if missing) → warn + `null`. Language `*.traineddata` files go here. |
| **`train\`** (`TRAIN_FOLDER`) | `classifier\AbstractClassifier.getTrainFolder :270-298` | yes (trainer) | holds user-trained `basic-classifier.zip` and global `samples.zip` (`SampleRepository:1893`). `BasicClassifier.load :310-385`: **user zip first** (compat-checked by `isCompatible`), else bundled `res\basic-classifier.zip` (copied to a temp file if inside the jar). |
| *(outside CONFIG)* `LOG_FOLDER\*.log`, `LOG_FOLDER\temp\` | `LogUtil`, `ImageUtil:392`, `TesseractOrder:849`, `ProjectEncoding:104` | yes | per-run logs; temp scratch (never auto-purged here). |
| *(outside CONFIG)* BSAF session state | BSAF `LocalStorage`, ids from `ui\resources\OmrGui.properties:17,35` (`Application.id=audiveris`, `vendorId=AudiverisLtd`) | by BSAF | window geometry etc. Exact directory is BSAF-internal → UNCLEAR U3. |
| *(outside CONFIG)* book output | `BookManager.getDefaultBookFolder(Book) :492-538` | yes | order: **`-output`** → "next to input" (constant `useInputBookFolder`, default **true**) → `baseFolder`[/radix if `useSeparateBookFolders`]. |

Other config knobs that live in `run.properties` as plain constants: `BookManager.Constants` (`:754-801`: `useOpus`=false, `useCompression`=true, `useSeparateBookFolders`=false, `useInputBookFolder`=true, `baseFolder`, `defaultBookFolder`, `defaultImageFolder`, `defaultSigned`=true, `imageHistory`, `bookHistory`, `historySize`=10) and `ui\action\AdvancedTopics.Constants` (`swapProcessedSheets`=true, `processSystemsInParallel`=false, `multipleDelete`, `useCustomSet`=true, `useSamples`, `useAnnotations`, `usePlots`, `useSpecificViews`, `useSpecificItems`, `useDebug` — the Tools▸Preferences "advanced topics" that gate menu items via `topic="…"` in `system-actions.xml`).

## 8. `app\res\*` — bundled resources

Packed into the jar under `res\` (`app\build.gradle:363-365`); located at runtime via `WellKnowns.RES_URI` + `UriUtil.toURI`. **Not** on the normal classpath root — they are `res\…` entries/folder.

| File | Size | Loader | Purpose / notes |
|---|---|---|---|
| `logback.xml`, `logback-elements.xml` | 1.0 / 2.0 KB | `LogUtil.initialize` | §6. |
| `system-actions.xml` | 13 KB | `ActionManager.loadAllDescriptors :187` → `Actions.loadActionDescriptors` (JAXB) | The menu/toolbar definition: `<action domain= section= class= method= [menu=] [item=] [button=] [topic=]/>`. Domains seen: FILE, BOOK, SHEET, VIEW, TOOL, PLUGIN, DEBUG, HELP (**STEP menu is auto-generated** `:67`). `class` is loaded by reflection and reused via static `getInstance()` if present (`ActionManager.registerAction :221-245`); `topic=` ties an item to an `AdvancedTopics.Topic` (SAMPLES, ANNOTATIONS, PLOTS, SPECIFIC_VIEWS, SPECIFIC_ITEMS, DEBUG). `section` orders items inside a menu (and separators). Notable: `TOOL/defineConstants` = the constants editor, `TOOL/definePreferences` (`:98-99`). |
| `shape-shortcuts.xml` | 2 KB | `ShapeShortcuts` | Two-key shortcuts `<set name key><shape name key/>` (set key + shape key, e.g. `af` = FLAT); `name` must match a `ShapeSet` name / `Shape` enum name. |
| `drum-set.xml` | 8 KB | `DrumSet` | Default percussion mapping per staff line-count (1 or 5): (pitch-position, motif, sign) → GM percussion sound. Header comment documents the schema. |
| `alias-patterns.xml` | 0.5 KB | `AliasPatterns` | Regex file-name aliasing; ships one pattern `(IMSLP[0-9]*)-.*`. |
| `ISO639-3.xml` | 5 KB | `text\Language.DefinedLanguages :229-249` | `Properties.loadFromXML` map code→name (e.g. `aze_cyrl`, `chi_sim`) for the OCR-language UI. |
| `basic-classifier.zip` | 396 KB | `BasicClassifier.load` | Default neural-net shape classifier (`model.xml`, `means.xml`, `stds.xml` entries, `BasicClassifier:103-115`). → `classifier-and-shapes.md`. |
| `Bravura.otf`, `Leland.otf`, `Primus.ttf`, `FinaleJazz.otf`, `FinaleJazzText.otf`, `JazzPerc.ttf`, `MusicalSymbols.ttf` | 0.03–0.9 MB | `ui\symbol\OmrFont.createFont :291-334` | SMuFL music fonts / text font; loaded with `Font.createFont` + `GraphicsEnvironment.registerFont`; on failure falls back to a platform font of the same family name. **`Bravura.otf` and `JazzPerc.ttf` are downloaded at build time** (`downloadBravura` v1.480 / `downloadJazzPerc`, `app\build.gradle:329-351`, `overwrite false`; `classes` depends on both) — the file in `res\` is a build product. |
| `icon-256.png/.ico`, `icon-50/64.*`, `all-icons-256.ico`, `splash.png/.bmp` | — | `AboutAction:158` (`splash.png`), `MacApplication:226` (`icon-256.png`); `.ico`/`.bmp` for packaging/launcher | Branding. |

## 9. Launch scripts and JVM args

- `application { … }` (`app\build.gradle:280-306`) defines the default JVM args — **`--add-exports=java.desktop/sun.awt.image=ALL-UNNAMED`**, **`--enable-native-access=ALL-UNNAMED`**, `-Dsun.java2d.uiScale.enabled=true`, `-Dfile.encoding/-Dstdout.encoding/-Dstderr.encoding=UTF-8`, plus on macOS `--add-exports=java.desktop/com.apple.eawt=ALL-UNNAMED`. Comment `:283`: **the same list must be copied into `packaging\build.gradle` `javaOptions`** (jpackage launcher) — see `packaging-ci-and-release.md`.
- `tasks.run` (`:310-325`): heap `-Xms512m/-Xmx8g`; extra JVM args via `-PjvmLineArgs=a,b`, app args via `-PcmdLineArgs=a,b` (comma-split — a comma inside an arg is not possible).
- Start scripts are custom templates `app\dev\scripts\custom-{windows,unix}StartScript.txt` (`app\build.gradle:489-504`): token `THE_MIN_JAVA_VERSION` replaced from `gradle.properties` `theMinJavaVersion=25`; the script **warns and aborts** if `java -fullversion` < 25 (Windows: `pause` + `goto fail`, `custom-windowsStartScript.txt:73-89`). Honors `JAVA_HOME`, `JAVA_OPTS` and the Gradle-generated per-app opts variable (UNCLEAR U4 for its exact name).
- Jar manifest (`:367-374`): `Main-Class` = `Audiveris`, `Built-By`/`Specification-Vendor` = `Audiveris Ltd.`, `Implementation-Version` = `project.version`.

## Cross-subsystem dependencies

- → `architecture-and-pipeline.md` (§1 engine lifecycle, `ProcessingTask` → `reachBookStep`; this file only documents the options feeding it).
- → `constants-and-params.md` (`ConstantManager`, `run.properties` semantics, `-constant` resolution order — **read its ⛔ on `Main.*` constants and `Properties.load` escaping before relying on `-constant`**).
- → `persistence-omr-format.md` (`.omr` extension, `book.xml`; `-upgrade`).
- → `classifier-and-shapes.md` (`basic-classifier.zip`, `train\`, `samples.zip`), `text-ocr-tesseract.md` (`tessdata`, `TESSDATA_PREFIX`, `Languages.checkSupport`).
- → `ui-swing.md` (`MainGui`, `ActionManager`/`system-actions.xml`, `ConstantsUI`, `Preferences`/`AdvancedTopics`, `OmrFont`, `LogPane`).
- → `build-gradle-and-dependencies.md` / `packaging-ci-and-release.md` (`ProgramId` generation, `jar` copying `res\`, JVM-args duplication, start scripts, `theMinJavaVersion`).

## Non-obvious gotchas

- ⭐ **No `-batch` ⇒ GUI.** The only way to be headless is `-batch`; `OMR.gui == null` follows from it.
- ⭐ **`-help`/`-version` still create a log file** and (non-batch) attach the GUI appender; both return before the engine/executors start.
- ⭐ **`-step` takes the enum NAME, upper-case** (`LOAD … PAGE`); `-transcribe` ≡ `-step PAGE` and conflicts with any other `-step`.
- ⭐ **Positional args are classified purely by extension**: `.omr` book, `-samples.zip` samples, everything else is fed to the image loader — a typo'd extension becomes an "input image" error, not a CLI error.
- ⭐ **`-output` outranks the persisted base folder**, but the *interactive* "set base folder" clears it (`BookManager:660`).
- ⭐ `RES_URI` in dev mode is **cwd-relative** (`Paths.get("res")`) — launching the class files from any directory but `app\` loses fonts, classifier, logback, actions (`Main` then logs the mandatory-file errors).
- ⭐ `audiveris.user.folder` is the clean isolation switch (config+data+log in one folder) — useful for a bundled/embedded Audiveris so it cannot touch the user's `%APPDATA%\AudiverisLtd`. TRAIN/TEMP/DOC/EXAMPLES then become `<folder>\train|temp|www|examples`.
- ⭐ Log files are **never pruned** (one per launch, plus per-book logs in batch).
- ⛔ **`-sheets` is greedy.** `IntArrayOptionHandler.parseArguments` (`CLI.java:623-633`) consumes every following token that does not start with `-`; so `audiveris -batch -sheets 1 4-5 book.omr` swallows `book.omr` as a sheet spec (decode failure). Put the input first, or end with `--`/another option.
- ⛔ **`-constant` values go through `Properties.load`** (`CLI.java:1037`): a backslash is an escape, so `…baseFolder=C:\Out\x` loses its backslashes (use `/` or `\\`); the first unescaped `=`/`:`/space splits key from value. The key must be the full owner-class name, e.g. `org.audiveris.omr.Main.persistBatchCliConstants` (the `ConstantManager` Javadoc `:90,109` still shows the stale short forms `omr.sheet.ScaleBuilder.minInterline` / `omr.Main.…` and the old `-option` name).
- ⛔ **Suspected — CLI `-constant` cannot override `Main.*` constants.** `Main`'s static init calls `readLocale()` (`Main.java:76`) which reads `constants.locale` → `Constant.checkInitialized` → `UnitManager.checkDirtySets` → `ConstantSet.initMap` binds **all** `Main.Constants` (locale, `persistBatchCliConstants`, `runBatchTasksInParallel`, `sheetStepTimeOut`, `show*`) via `ConstantManager.addConstant`, which consults `Main.getCli()` — still `null` at that moment (`ConstantManager.java:187-199`). So `-constant org.audiveris.omr.Main.<x>=…` is ignored; only `run.properties` can set them. (Source-read, not executed — see U1.)
- ⛔ **`Main.main` batch exit.** A clean batch run only exits because `OmrExecutors.shutdown()` closed the non-daemon pool; any other lingering non-daemon thread keeps the JVM alive with no forced exit (status 0 path never calls `System.exit`, `Main:299`).
- ⛔ **`WellKnowns.getFolder` can return `null`** (missing `HOME`/`APPDATA`: `:536-538,555-558,576-579` only `printError`) ⇒ the very next `CONFIG_FOLDER.resolve(...)` NPEs inside a static initializer → `ExceptionInInitializerError`/`NoClassDefFoundError` cascade at startup.
- ⛔ **Per-book log appender is unfiltered** (`LogUtil.addAppender :100-122` attaches to ROOT, no MDC filter): with `runBatchTasksInParallel` or parallel sheets, every book's log file receives **all** books' lines.
- ⛔ Minor dead/unused: `WellKnowns.DOC_FOLDER`, `STD_OUT_ERR`, `getJarFile :597` (unused), `LogStepAppender`, `LoggingStream`; `Main.initialize` only restarts executors; `GlobalMessages` is an empty interface by design.
- ⛔ Minor resource-key noise: `OmrExecutors.Default.setSpecific` uses key `"parallelism.is.now allowed"` (space) and `DrumSet.loadAllConfigurations :187` uses `"mandatory.file.not.found "` (trailing space, key absent in the bundle) — each logs an `ERROR`/`MissingResourceException` through `Translator`.
- ⛔ Minor: `Book.java:616` and `BookManager.setBaseFolder :660` call `Main.getCli().…` unguarded — NPE when the engine is used without `Main.main` (tests/embedding) unless a CLI is injected.

## UNCLEAR — needs verification

- **U1.** Run-time confirmation of the `-constant` vs `Main.*` ordering ⛔ (e.g. `-batch -constant org.audiveris.omr.Main.sheetStepTimeOut=5` with a debugger/log of the resolved value). Also whether other sets created before `processCli` (class-init of statics reachable from `WellKnowns`/`LogUtil`) are similarly pre-bound.
- **U2.** `Application.version = ???` in `ui\resources\OmrGui.properties:28` — where/if it is overwritten with `TOOL_REF` at runtime (About dialog reads `ProgramId` directly?). Not traced.
- **U3.** Where BSAF `LocalStorage` writes session state (window size/position) on each OS — BSAF jar internals not read; derived from `Application.id/vendorId`.
- **U4.** Exact name of the Gradle-generated opts env var in the start scripts (Gradle convention `<APPLICATIONNAME>_OPTS` ⇒ `AUDIVERIS_OPTS`); no built script was present to confirm.
- **U5.** `Languages.checkSupport()` (`text\tesseract\Languages`) and `Versions.considerPolling()` bodies were not read (what they download/prompt, and where release-check state is stored).
- **U6.** Whether the `res\` `Bravura.otf`/`JazzPerc.ttf` are git-ignored build products or tracked in this fork (`.gitignore` not checked).
- **U7.** `ProcessingTask.processBook` GUI-branch details (`StubsController.displayStubs`, `BookActions.preOpenBookParameters/isTargetConfirmed`) not read.

---
*Authoring basis:* read in full — `Audiveris.java`; `omr\Main.java`, `omr\CLI.java`, `omr\WellKnowns.java`, `omr\OMR.java`, `omr\GlobalMessages.java`, `omr\log\{LogUtil,LogGuiAppender,LogStepAppender,LoggingStream}.java`, `omr\resources\CLI.properties`, `util\Translator.java`, `res\{logback.xml,logback-elements.xml,alias-patterns.xml}`, `gradle.properties`; read in relevant part — `app\build.gradle` (deps/application/run/jar/ProgramId/downloads), `buildSrc\…\audiveris-commons.gradle` (names), `omr\ui\MainGui.java` (initialize/ready/startup/willExit), `omr\sheet\BookManager.java` (folders/constants/`setBaseFolder`), `omr\constant\ConstantManager.java` (store/CLI lookup), `omr\ui\action\{ActionManager,Preferences,AdvancedTopics}.java`, `omr\sig\ui\ShapeShortcuts.java`, `omr\score\DrumSet.java`, `omr\sheet\AliasPatterns.java`, `omr\plugin\PluginsManager.java`, `omr\text\tesseract\TesseractOCR.java` (`findOcrFolder`), `omr\text\Language.java`, `omr\classifier\{BasicClassifier,AbstractClassifier}.java`, `omr\ui\symbol\OmrFont.java`, `util\ResourceUtil.java`, `res\{system-actions,shape-shortcuts,drum-set,ISO639-3}.xml` (head/structure), `omr\ui\resources\OmrGui.properties`, `app\dev\scripts\custom-*StartScript.txt` (grep), `%APPDATA%\AudiverisLtd\audiveris` (directory listing). `git log upstream/development..HEAD` for fork provenance. **Not read:** `Languages`, `Versions`, `Actions`/`ActionDescriptor`, `LogPane`, `UriUtil`, the BSAF library, `packaging\`. **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
