# Audiveris (fork) — Guide CORE / Index

> **What this file is.** The entry point and connective tissue for the Audiveris developer Guide — a point-in-time synthesis of how the **Audiveris 5.12.0 (`development`-branch content) source at `C:\Dev\+Audiveris+`** is built, so an AI assistant (or a human) can fix bugs, add features, tune recognition, and answer questions about the whole codebase. **Read this file first every session, then load ONLY the topic file(s) the task needs** (the map in §3). This is connective tissue, not a content dump.
>
> **Authoritative-source precedence (high → low):**
> 1. **The live source tree** `C:\Dev\+Audiveris+` — ground truth. **Re-Read/Grep before asserting current contents or editing.** If a Guide file contradicts the live code, **the live code wins** — re-verify and fix the Guide.
> 2. In-repo docs: `README.md`, `project-structure.md`, `app\README.md`, `app\internationalization.md`, `packaging\README.md`, `docs\`, per-package `package-info.java` and Javadoc.
> 3. Upstream online docs (Audiveris handbook, GitHub wiki, Weblate) — secondary; versions drift.
> 4. This Guide — a synthesis; always re-verify fragile detail (class layouts, file paths, line numbers) against (1).

---

## 1. Project identity

- **App:** Audiveris — open-source **optical music recognition (OMR)** engine: scanned sheet music (image/PDF) -> `.omr` book -> MusicXML. Here it is **our fork**, used as the OMR engine behind Reprise (Reprise's Audiveris preference points at this fork's build output).
- **Local version:** **5.12.0** (`audiveris-commons.gradle:21`), dev-branch content; `git describe` = `5.10.1-532-g5159b6414`. Working branch **`reprise`** (the fork's dev branch); **`development`** is the **pristine mirror** of `upstream/development` (see `contributing-and-conventions.md`).
- **Repo:** origin `https://github.com/Amadeus-/audiveris` (the fork) · upstream `https://github.com/Audiveris/audiveris`. Update path: `+Update (from upstream)+.bat` (fetches upstream `development` into local `development`, merges into `reprise`).
- **Tech stack:** **Java 25**, **Gradle 9.x** (`gradlew`, multi-project: `app`, `packaging`, `schemas`, `flatpak`, `docs`, `buildSrc`), **Swing / BSAF / FlatLaf** UI, **JavaCPP-Tesseract 5.5.2** (Bytedeco) OCR, **proxymusic** MusicXML bindings, JAXB persistence, and an **in-house neural-net classifier** (`NeuralNetwork` + `PoorManAlgebra` shim — no external ML runtime). Logback logging.
- **Local build:** built with **Amazon Corretto 25** at `C:\Dev\+JDK25+` via `+Build+.bat` into `dist\Audiveris\Audiveris.exe` (jpackage app-image). `+Build+.bat` is the only thing that sets JDK 25 (a shell with `JAVA_HOME` on JDK 17 fails). Installer/bundling for Reprise is a later concern.

## 2. Who uses this Guide / how to use it

- **Audience:** the `Audiveris-EXPERT` agent (and the author). The agent is pointed here by its definition; it reads `00-core.md` first, then dispatches to topic files via §3.
- **Domain vs workflow split:** this **Guide** holds **Audiveris domain knowledge** (how the code works). Operational playbooks (build, troubleshoot, sync with upstream) live with the agent, not here.
- **Citing:** this Guide is for internal dev use against full source — cite `path:line` freely (paths relative to `app\src\main\java\org\audiveris\omr\` unless otherwise stated in the file).
- **Suspected bugs** are aggregated in **`BUGS.md`** (155 code-derived, unreproduced items). Check it before trusting or "fixing" odd-looking code.

## 3. Guide file map — load ONLY what the task needs

| File | Load when… |
|---|---|
| **`00-core.md`** (this) | always first — identity, precedence, file map, conventions, status. |
| `BUGS.md` | before touching suspicious code, or when a symptom may match a known/suspected bug; HIGH-severity "verify first" list at top. |
| `architecture-and-pipeline.md` | the big picture — package map, the `OmrStep` pipeline (LOAD…PAGE), step scheduling/executors, GUI-vs-batch, how a book is processed end to end. Start here for "where does X happen". |
| `app-startup-cli-and-config.md` | `Main`/`CLI` flags (`-batch`, `-step`, `-export`, `-constant`, `-sheets`…), `WellKnowns` folders, logging, config/user dirs (`audiveris.user.folder`), GUI bootstrap. |
| `constants-and-params.md` | the `Constant`/`ConstantSet` tuning system (~1,218 tunables), `run.properties`, `-constant key=value`, `Param`/`ConstantBasedParam`, processing switches, profiles. |
| `book-sheet-model.md` | `Book`, `SheetStub`, `Sheet`, `Picture`, `Scale`, `Staff`/`StaffLine`, `SystemInfo`, `Part`, `Page`/`Score`/`PageRef`, ids, swap-out safety. |
| `persistence-omr-format.md` | the `.omr` zip container, `book.xml`/`sheet#N.xml`, JAXB adapters, versions/upgrade, `ZipFileSystem`, store/load lifecycle. |
| `image-run-lag-glyph.md` | image loading/binarization, `RunTable`, `Lag`/sections, `Glyph`/`GlyphIndex`/`Shape`, filaments, templates (chamfer distances). |
| `steps-grid-headers.md` | LOAD/BINARY/SCALE/GRID/HEADERS: scale, staff lines, bars/systems/parts, clef/key/time header recognition. |
| `steps-stems-beams-heads-ledgers.md` | STEM_SEEDS/BEAMS/LEDGERS/HEADS/STEMS/REDUCTION: spots, beams, ledgers, note heads, stems, whole notes, multi-rest. |
| `steps-curves-symbols-links.md` | CURVES (slurs, wedges, endings), SYMBOLS (clump search), LINKS (+ `ResidualClefBuilder`), `SymbolsFilter`/`SigReducer` interplay. |
| `sig-inters-and-relations.md` | the **SIG**: `Inter` hierarchy, `Relation`s, supports/exclusions, contextual grades, `SigReducer`, and the interactive edit stack (`InterController`, `TaskHistory`). |
| `classifier-and-shapes.md` | `Shape` enum, `BasicClassifier`/`NeuralNetwork` model (`basic-classifier.zip`), training/`SampleRepository`, `ShapeChecker`, glyph descriptors. |
| `text-ocr-tesseract.md` | TEXTS step: Tesseract (JavaCPP) wiring, languages/tessdata discovery, `TextBuilder`, roles (lyrics/part names), `-constant`-tunable OCR behavior. |
| `rhythm-measures-voices.md` | MEASURES/CHORDS/RHYTHMS: barlines->measures, slots, voices, tuplets, `MeasureFixer`, `TimeSignatureFixer` (dead). |
| `score-and-musicxml-export.md` | PAGE/export: `Score`/`LogicalPart`/collation, `PartwiseBuilder`, `ScoreExporter`, `.mxl`, drum sets, plugin hand-off data. |
| `ui-swing.md` | the Swing GUI: `MainGui`, actions/menus, sheet tabs/views, selection event bus, boards, editors, painters/fonts, i18n. |
| `plugins-and-extensibility.md` | export plugins (`plugins.xml`), `user-actions.xml`, `shape-shortcuts.xml`, `-run <class>`, other automation surfaces. |
| `utilities-and-math.md` | `omr\util`, `omr\math` (geometry, `Rational`, `Population`, `NeuralNetwork`, JAXB adapters), executors, logging utilities. |
| `build-gradle-and-dependencies.md` | Gradle layout, dependency versions (Bytedeco etc.), tasks, `ProgramId`, font downloads, JDK requirements. |
| `packaging-ci-and-release.md` | `packaging\` (jpackage, jlink custom JRE), `+Build+.bat`, GitHub workflows, flatpak/scoop/winget, release flow. |
| `testing-and-regression.md` | unit tests, the `XmlExportRegressionTest` whole-pipeline regression, baselines, CI test behavior. |
| `contributing-and-conventions.md` | fork/upstream relationship, branch policy (`development` vs `reprise`), `+Update+` bat, source style, upstream contribution process. |

## 4. Per-file skeleton (every topic file follows this)

1. `> **What this file is.**` blockquote — scope + the precedence reminder.
2. `## 0. 60-second orientation` — what the subsystem is, where it lives, the key files/classes.
3. The **mechanism** — how it works, with `path:line` cites and short excerpts.
4. The **inventory** — exhaustive tables (class/role, option/effect).
5. `## Cross-subsystem dependencies` — what this leans on / feeds, with `see \`other-file.md\`` pointers.
6. `## Non-obvious gotchas` and `## UNCLEAR — needs verification`.
7. Footer: **Authoring basis** (what was actually read vs not) + the "live source wins" reminder.

## 5. Conventions used across this Guide

- **Markers:** ⛔ = hazard / suspected bug (also indexed in `BUGS.md`) · ⭐ = key fact · `UNCLEAR — needs verification` = not source-confirmed.
- **Cites:** `path:line` (mostly `omr`-relative; each file states its base). Line numbers **drift with every upstream sync** — re-verify before editing.
- **Flag bugs, don't silently "fix":** record suspected bugs in the file's gotchas (and `BUGS.md`) and surface them; do not change upstream-owned source outside the task.
- ⚠️ **AUDIVERIS SOURCE STYLE (differs from the owner's global style — important):** Audiveris Java uses **Allman braces for class and method declarations** but **K&R (same-line) braces for control flow** (`if/for/while/try`), `//-----//` banner comments above methods, `//~ Section ---` markers separating class sections, **~100-column** lines, **4-space** indent (jalopy/NetBeans settings in `dev\jalopy`; recent code is hand/NetBeans formatted, members mostly alphabetical). **THE RULE for editing: MATCH THE SURROUNDING STYLE in upstream-owned files.** Reformatting (or imposing the owner's global "Allman everywhere / ~180-col / no wrapping" rule on upstream Java) creates merge conflicts on every `+Update (from upstream)+`. Apply the owner's global style only to wholly new, fork-private files (and say so). Details: `contributing-and-conventions.md`.
- **Fork edits policy:** commits go to branch `reprise` (never to `development`, which stays a pristine upstream mirror). Same commit/push rules as Reprise: no commit unless the owner asks.

## 6. Architecture one-screen (orientation)

- **A sheet is processed by an ordered pipeline of `OmrStep`s:** `LOAD -> BINARY -> SCALE -> GRID -> HEADERS -> STEM_SEEDS -> BEAMS -> LEDGERS -> HEADS -> STEMS -> REDUCTION -> CUE_BEAMS -> TEXTS -> MEASURES -> CHORDS -> CURVES -> SYMBOLS -> LINKS -> RHYTHMS -> PAGE`. Step order = enum order = persisted format; you cannot "re-run just step N" (reset-and-replay forward). Steps run on worker threads under a watchdog; GUI vs batch (`OMR.gui == null`) changes swap/save/exit behavior. -> `architecture-and-pipeline.md`.
- **The SIG is the heart.** Each system has an `SIGraph` (JGraphT) of `Inter`s (interpretations) linked by `Relation`s (supports/exclusions/structural). Builders propose **competing** inters with intrinsic grades; **`SigReducer`** resolves exclusions and prunes weak/unsupported inters via contextual grades. -> `sig-inters-and-relations.md`.
- **Pixels -> glyphs -> inters:** `Picture` -> binary `RunTable`s -> `Lag`/sections -> `Glyph`s (+ `Filament`s for lines/stems) -> classifier / template matching -> `Inter`s. -> `image-run-lag-glyph.md`, `classifier-and-shapes.md`.
- **Score model:** after MEASURES/RHYTHMS (measures, slots, voices) the PAGE step builds `Page`s, which are collated into `Score`s (movements) with `LogicalPart`s; `PartwiseBuilder` exports **MusicXML** (`.xml`/`.mxl`) via proxymusic. -> `rhythm-measures-voices.md`, `score-and-musicxml-export.md`.
- **Persistence:** a `Book` is an `.omr` zip (`book.xml` + `sheet#N.xml` + images); sheets can be swapped out of memory; recognition data is JAXB. -> `book-sheet-model.md`, `persistence-omr-format.md`.
- **Tunables:** thousands of thresholds are `Constant`s in per-class `ConstantSet`s, overridable via `run.properties` or `-constant key=value`. -> `constants-and-params.md`.
- **UI on top:** a Swing app (BSAF) with a selection event bus, boards, and editors (`InterController` drives undoable edits). Batch mode never touches it. -> `ui-swing.md`.

## 7. Status table (KEEP IN SYNC)

| File | Status | Notes |
|---|---|---|
| 00-core.md | ✅ | Index (this file). |
| BUGS.md | ✅ | 155 aggregated suspected items (12 HIGH). |
| architecture-and-pipeline.md | ✅ written + coordinator-reviewed | Pipeline, step scheduling, executors, GUI/batch split. |
| app-startup-cli-and-config.md | ✅ written + coordinator-reviewed | CLI flags, folders, logging, config. |
| constants-and-params.md | ✅ written + coordinator-reviewed | Constant/ConstantSet system, params, switches. |
| book-sheet-model.md | ✅ written + coordinator-reviewed | Book/Stub/Sheet/Score/Page model. |
| persistence-omr-format.md | ✅ written + coordinator-reviewed | `.omr` container, JAXB, upgrade. |
| image-run-lag-glyph.md | ✅ written + coordinator-reviewed | Image, runs, lag, glyphs, templates. |
| steps-grid-headers.md | ✅ written + coordinator-reviewed | Scale/grid/headers. |
| steps-stems-beams-heads-ledgers.md | ✅ written + coordinator-reviewed | Stems/beams/heads/ledgers. |
| steps-curves-symbols-links.md | ✅ written + coordinator-reviewed | Curves/symbols/links. |
| sig-inters-and-relations.md | ✅ written + coordinator-reviewed | SIG, inters, relations, reducer, edit stack. |
| classifier-and-shapes.md | ✅ written + coordinator-reviewed | Classifier, shapes, training. |
| text-ocr-tesseract.md | ✅ written + coordinator-reviewed | OCR/Tesseract/lyrics. |
| rhythm-measures-voices.md | ✅ written + coordinator-reviewed | Measures, slots, voices, tuplets. |
| score-and-musicxml-export.md | ✅ written + coordinator-reviewed | Score model + MusicXML export. |
| ui-swing.md | ✅ written + coordinator-reviewed | Swing UI (see depth note in review: candidate for expansion). |
| plugins-and-extensibility.md | ✅ written + coordinator-reviewed | Export plugins, user actions, `-run`. |
| utilities-and-math.md | ✅ written + coordinator-reviewed | util/math/executors/JAXB adapters. |
| build-gradle-and-dependencies.md | ✅ written + coordinator-reviewed | Gradle, deps, JDK. Gradle was not executed by the author. |
| packaging-ci-and-release.md | ✅ written + coordinator-reviewed | jpackage/jlink, CI, release. |
| testing-and-regression.md | ✅ written + coordinator-reviewed | Tests + regression. |
| contributing-and-conventions.md | ✅ written + coordinator-reviewed | Fork workflow, style, upstream process. GitHub wiki not fetched. |

## 8. Cross-cutting / corrected facts (call-outs)

- ⭐ **`Constant`/`ConstantSet` tuning system:** ~**1,218** tunables (count method in `constants-and-params.md` U3); persisted user overrides in `run.properties`; CLI `-constant <fully.qualified.Owner.name>=value` (key must be the full owner-class name; values go through `Properties.load`, so backslashes are escapes). Suspected: CLI cannot override `Main.*` constants (`BUGS.md` A3).
- ⭐ **clef / key / time are SIBLINGS of `header\`**, not subpackages of it (HEADERS step orchestrates them). Don't look for `header\clef`.
- ⭐ **NO external ML runtime.** The classifier is the in-house `NeuralNetwork` (`omr\math`) with a `PoorManAlgebra` shim; legacy ND4J/DL4J names survive only in comments and `logback-elements.xml`. A stale user model (`…\train\basic-classifier.zip`) overrides the bundled one.
- ⭐ **The lyric-role NPE (upstream #1124) is ALREADY FIXED in 5.12.0** (`TextBuilder.java:221-223`); only residual sites remain (`BUGS.md` L1).
- ⭐ **"Check for updates" polls UPSTREAM Audiveris** (`Versions.poll`, upstream-only repository) — a fork user is told about upstream releases, not fork builds (`BUGS.md` E8).
- ⭐ **JVM flags are hand-duplicated in 3 places:** `app\build.gradle` (`applicationDefaultJvmArgs`), `packaging\build.gradle:207-214`, `+Build+.bat:76-83` (plus the regression-test default list). Change them together (`BUGS.md` R3).
- ⭐ **`+Build+.bat` regex-scrapes `project.version`** from `audiveris-commons.gradle:21` and deletes `packaging\build\{jars,custom-jre}` first because `collectJars`/`customJre` skip when their output exists (stale jars otherwise).
- ⭐ **Step enum order is a persistence + gating contract**; **`Shape` enum order is a classifier-model contract** (output index == `Shape` ordinal; a change needs a retrained `basic-classifier.zip`).
- ⭐ **First build needs network** (Maven deps, Bytedeco natives, `Bravura.otf` from GitHub, `JazzPerc.ttf` from an unpinned third-party site).
- ⭐ **Upstream-owned files: match style, avoid formatting-only commits** (see §5). Never source downloads from the fake sites `audiveris.com`/`audiveris.net` (README warning).

*Authored from: the Audiveris fork source tree at `C:\Dev\+Audiveris+` (branch `reprise`, HEAD `5159b6414`), via 21 topic-file passes plus this consolidation. Some topic files record what was and was NOT read in their "Authoring basis" footer. **If this contradicts the live source, the source wins.***
