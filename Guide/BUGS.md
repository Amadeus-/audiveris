# Audiveris (fork) — BUGS / quirks / dead-code index

> **Snapshot:** fork branch `reprise`, HEAD `5159b6414`, Audiveris **5.12.0** (dev-branch content; `git describe` = 5.10.1-532-g5159b6414). Aggregated from the `⛔` / "suspected" / "dead" items of the 21 topic files of this Guide.
>
> **READ THIS FIRST:**
> - These are **SUSPECTED, code-derived** findings from reading source. **NONE were reproduced** unless the owning Guide file says so. Most Guide files state "source-read; not executed".
> - **Flag, don't fix.** Do not edit upstream-owned files to "fix" these without the owner's go-ahead (every edit to an upstream file is a merge-conflict risk on the next `+Update (from upstream)+.bat`). Candidate upstream bug reports belong upstream (github.com/Audiveris/audiveris), not just in the fork.
> - **Line numbers drift** with every upstream sync. Re-verify against live source (`Read`/`Grep`) before acting. The owning Guide file carries the full reasoning, code excerpts and the UNCLEAR/verification notes.
> - Many items are **latent** (unreached today). Severity reflects *likelihood of being real AND reachable*, not blast radius alone.
> - Entry IDs: group letter + number. Items documented in two Guide files are listed ONCE (in the owner file's group) and cross-referenced as "(xref)".
>
> **Severity key:** **HIGH** = likely real and reachable; verify first. **MED** = plausible/real but narrow or unverified. **LOW** = minor/cosmetic/latent. **DEAD** = dead/unused code. **DOC** = stale doc/comment/Javadoc.
>
> **TOTAL: 155 entries** (HIGH 12 · MED 48 · LOW 64 · DEAD 20 · DOC 11). Count excludes the "FIXED/not-a-bug" note and xrefs.

---

## HIGH-severity — verify first

| ID | Where | One-liner |
|---|---|---|
| A1 | `omr\CLI.java:623-633` | `-sheets` is greedy: swallows the following positional input (`-sheets 1 4-5 book.omr`). |
| B2 | `omr\step\AbstractSystemStep.java:159,174,184-185` | Parallel system step never inspects `Future`s; `RuntimeException`s lost; sequential wrap loses exception type. |
| B3 | `omr\step\ui\StepMenu.java:193,204` | `StepAction` sets its own `step = null` after a "source not found" warning; next click NPEs. |
| C1 | `omr\constant\Constant.java:411-417,430,754-757,136-139` | Persisted enum constant with overridden `toString()` cannot be decoded next launch -> constant never initializes -> `checkInitialized` spins forever (hang). |
| D1 | `omr\score\Score.getPageNumber(Page)` (book-sheet-model §6.3) | Ignores page id -> wrong `Score` for 2nd/3rd movement on one sheet. |
| E1 | `omr\util\ZipFileSystem` call sites (persistence §8.4) | Zip file systems not closed in `finally`; closing = "commit", so a leak can lose/lock the `.omr`. |
| G1 | `omr\sheet\grid\GridBuilder.java:163-164` | `catch (Throwable)` + warn: GRID marked done with partial staves/systems; downstream runs on incomplete data. |
| G2 | `omr\sheet\header\HeaderTimeBuilder.java:364` | `Math.max(x, x)` of the same `yAt(stop)`; should compare start and stop. |
| H1 | `omr\sheet\stem\StemBuilder.java:391-402` | `it.remove()` only inside the VIP-head `if` (misplaced brace): normal heads never filter small chunks. |
| J1 | `omr\sig\ui\TaskHistory.java:60-73` | Remove-while-incrementing leaves stale redo entries; Redo replays an old sequence after a new action. |
| J2 | `omr\sig\ui\InterController.java:2470-2472` | `CtrlTask.epilog` marks sheet modified only on DO; UNDO/REDO after a save are not marked modified. |
| P1 | `omr\math\GeoUtil.java:116-131` | `iou` returns 1.0 for rectangles disjoint on both axes (empty-intersection area test). |

---

## A. App startup / CLI / config — `app-startup-cli-and-config.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| A1 | HIGH | `CLI.java:623-633` | `-sheets` greedy argument consumption. |
| A2 | MED | `CLI.java:1037`; `ConstantManager` Javadoc `:90,109` | `-constant` values go through `Properties.load`: backslashes are escapes (`C:\Out` loses them); Javadoc shows stale short key forms / old `-option` name. |
| A3 | MED | `Main.java:76`; `ConstantManager.java:187-199` | Suspected: CLI `-constant` cannot override `Main.*` constants (static init binds them before `getCli()` is set). Source-read only (U1). |
| A4 | LOW | `Main.java:299` | Clean batch exit relies on `OmrExecutors.shutdown()`; any other non-daemon thread keeps the JVM alive (no `System.exit`). |
| A5 | MED | `WellKnowns.java:536-538,555-558,576-579` | `getFolder` can return `null` (missing HOME/APPDATA) -> NPE in static init -> `ExceptionInInitializerError` cascade. |
| A6 | MED | `LogUtil.java:100-122` | Per-book log appender attached to ROOT with no MDC filter: parallel books/sheets write into each other's log files. |
| A7 | DEAD | `WellKnowns.DOC_FOLDER`, `STD_OUT_ERR`, `getJarFile:597`; `LogStepAppender`; `LoggingStream`; `Main.initialize`; `GlobalMessages` | Unused/empty members. |
| A8 | LOW | `OmrExecutors.Default.setSpecific` key `"parallelism.is.now allowed"`; `DrumSet.java:187` key `"mandatory.file.not.found "` | Resource keys with stray spaces -> ERROR/`MissingResourceException` via `Translator`. |
| A9 | LOW | `Book.java:616`; `BookManager.java:660` | Unguarded `Main.getCli().…` -> NPE when engine used without `Main.main` (tests/embedding). |

## B. Architecture and pipeline — `architecture-and-pipeline.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| B1 | MED | `SheetStub.java:530-543,1426-1437`; `Book.java:2027,2055` | Suspected: `StepPause` raised inside a step arrives wrapped in `ExecutionException`; catch sites only fire for the pre-step check. Latent (nothing throws it). |
| B2 | HIGH | `AbstractSystemStep.java:159,174,184-185` | Parallel mode ignores `Future`s (RuntimeExceptions lost); sequential rewrap loses `ProcessingCancellationException` type (`Book:2089`, `CLI:959`). |
| B3 | HIGH | `StepMenu.java:162,184,193,204` | `StepAction` nulls its own `step` field -> later NPE at `sofar.compareTo(step)`. (Also see O-group note on off-EDT dialogs.) |
| B4 | MED | `Sheet.java:1232,1285,336` | `initTransients` registers `staffManager` renderer before `staffManager` is constructed (null ignored); may be benign if rendered elsewhere (U4). |
| B5 | MED | `Sheet.java:405,413-421,438` | `afterReload` derefs possibly-null `stub.getLatestStep()`; blanket catch logs and skips remaining upgrade checks. |
| B6 | MED | `Book.java:652-660` | `export` returns true after logging per-score exporter failures: CLI `-export` can exit OK with missing files. |
| B7 | LOW | `Book.java:1982,1986` | Parallel `reachBookStep` ignores its `swap` arg (uses `OMR.gui == null`); per-stub task always returns true. |
| B8 | LOW | `LedgersStep.java:73` | `getSystems().get(0)` with no empty check (debug topic). |
| B9 | DEAD | `OmrStep.getDescription/getTip` null-fallbacks `:158-163,192-197`; `BinaryStep.hasGray:158`; `DeltaStep`; `TestStep` | Dead code. |

## C. Constants and params — `constants-and-params.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| C1 | HIGH | `Constant.java:411-417,430,754-757,136-139`; `BarlineHeight.java:121-124`; `MusicFamily.java:135-138`; `InputQuality.java:56-60`; `FilterKind.java:74-77` | Suspected hang: global default of an enum with overridden `toString()` persists the label; decode fails; qualifiedName never set; `checkInitialized` spins. Also any hand-edited bad value. |
| C2 | MED | `Constant.java:131-140` | `checkInitialized` spin is unbounded (unused counter, no timeout); any never-named `Constant` hangs the first caller. |
| C3 | LOW | `Constant.java:749` | `Constant.Enum.isSourceValue()` broken for custom-`toString` enums (explicit default flagged "modified"). |
| C4 | LOW | `Constant.java:520-523` | `Boolean.valueOf` leniency: typos silently become false. |
| C5 | LOW | `ConstantSet.java:265-269` | `initMap` early return on null field; retry re-applies CLI/user values over run-time `setValue`s. |
| C6 | LOW | `UnitManager.checkDirtySets`; `ProcessingSwitches.java:176-180`; `LogGuiAppender:46`; `UnitManager.preLoadUnits:311` | Thread-safety and elaboration-cycle hazards in constant bootstrap (don't read constants in `ConstantSet` ctors). |
| C7 | DEAD | `Constant.Angle`; `ConstantManager.getUselessKeys` | Unused. |
| C8 | DOC | `UnitManager` `package-info.java:31`; `ProcessingSwitch` Javadoc `:44-47` | Claim a DEFAULT property file / `omr.xml`; neither exists (`book.xml`). |

## D. Book / sheet model — `book-sheet-model.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| D1 | HIGH | `Score.getPageNumber(Page)` (§6.3) | Ignores page id -> wrong `Score` for 2nd/3rd movement of one sheet. Reachability unverified (U6). |
| D2 | MED | `SheetStub.removePageRef` (§6.4) | Page/PageRef ids not renumbered after removal; three id/index conventions then disagree. |
| D3 | MED | `Page.java:418-421,148,253` | `getMeasureCount` unboxes null Integer before numbering; `subList(1,size)` throws on system-less page. |
| D4 | DOC | `PageRef.java:275`; `SystemRef.java:114` | "Avoid loading!" comment on a line that loads. |
| D5 | LOW | `Staff.java:186-189` | `StringIntegerAdapter` "to allow use as XML ID" but no `@XmlID`; refs are plain ints. |
| D6 | LOW | `Skew.java:46` | Missing `@XmlAccessorType(NONE)` unlike siblings. |
| D7 | MED | `SheetStub.java:292` | Copy ctor shares `PageRef` instances with the source stub (author TODO); compound-book back-pointers (U5). |

## E. Persistence / .omr format — `persistence-omr-format.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| E1 | HIGH | `ZipFileSystem` call sites (§8.4) | Zip FS leaks: no `finally { fs.close() }`; closing is the commit. |
| E2 | MED | §8.2 | Backup-before-open ordering problem. |
| E3 | MED | `Jaxb.java:133`; `PlayList.store` (§3.3) | `Jaxb.marshal(Path)` lacks `TRUNCATE_EXISTING`; stale tail bytes if the file is not deleted first (hits `PlayList.store`). |
| E4 | LOW | `Double*Adapter` (§3.4); `Jaxb.java:452,491,530` | Static shared `NumberFormat` not thread-safe under parallel marshalling (unreproduced). |
| E5 | DEAD | `BOOK_TOO_OLD` (§9) | Dead status. |
| E6 | DEAD | `INTERLEAVED_RESTS` (§9) | No-op upgrade flag. |
| E7 | MED | CLI `-upgrade` (§9) | NPE path. |
| E8 | MED | `Versions.poll` (§9) | NPE; polls the **upstream-only** repository (fork users get upstream update prompts). |
| E9 | LOW | `ZipFileSystem.java:79` | `createDirectories(path.getParent())` NPE for a bare relative file name. |
| E10 | MED | `Book.java:2518-2521` | `openBookFile` returns null on failure; Save-As uses it unchecked -> masked NPE. |

## F. Image / run / lag / glyph — `image-run-lag-glyph.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| F1 | MED | `RunTable.java:761-770,813-822` | `fillTable(fat)` off-by-`dx`. |
| F2 | LOW | `RunTable.java:1539,1562` | `trim` on an empty table. |
| F3 | DEAD | `Glyphs.java:199-202` | `buildLinks` dead early-exit. |
| F4 | MED | `ImageLoading.java:110-127,285` | Stream leak. |
| F5 | MED | `StickFactory.java:518-529` | `thickenFilament` mutates shared adjacency lists. |
| F6 | MED | `TemplateFactory.java:164-181`; `Catalog.java:931,1185` | Broken double-checked locking in `getCatalog`; `getTemplate` may return null. |
| F7 | MED | `ImageUtil.java:283-292` | `rgbToGray` swapped weights. |
| F8 | LOW | `AdaptiveDescriptor.java:128-173` | `equals`/`hashCode` mismatch. |
| F9 | LOW | `Picture.java:341` | `buildStaffLineGlyphsImage` null glyph. |
| F10 | LOW | `GlyphIndex.java:425` | `originals` strong map never pruned (memory). |
| F11 | DEAD | `Shape.java:773` | `getLocalizedName` dead fallback. |
| F12 | LOW | `Filament.java:140` | `getSlope` divide by zero. |
| F13 | LOW | `AbstractExtractor.java:107` | int overflow. |

## G. Steps: grid / headers — `steps-grid-headers.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| G1 | HIGH | `GridBuilder.java:163-164` | Swallows all but `StepException`; GRID "done" with partial data. |
| G2 | HIGH | `HeaderTimeBuilder.java:364` | `Math.max(x, x)` ROI bottom bug. |
| G3 | MED | `KeyBuilder.java:463-466` | Browse-rect loop ignores its index (O(width) waste; ignores skew in ROI height). |
| G4 | MED | `KeyExtractor.java:~625` | Classifies at sheet interline, not `staff.getSpecificInterline()` (wrong scale on small staves). Verify `Classifier.evaluate` semantics. |
| G5 | LOW | `BasicTimeColumn.java:156`; `BasicTimeBuilder.java:58-62` | `lines.get(0)` unguarded; `cleanup()` throws `UnsupportedOperationException` (unreached). |
| G6 | DEAD | `HeaderTimeColumn.lookupTime`; `HeaderTimeBuilder.lookupTime`; `HeaderBuilder.setSystemClef/Key/TimeStop` (3 identical) | No callers / duplicates. |
| G7 | LOW | `BarsRetriever.java:884-886` | `createPart` returns null; callers ignore it. |
| G8 | LOW | `KeyBuilder.java:2076`; `TimeColumn.java:155` | Unjustified TODO heuristics (drops last peak; averages intrinsic grades). |

## H. Steps: stems / beams / heads / ledgers — `steps-stems-beams-heads-ledgers.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| H1 | HIGH | `StemBuilder.java:388,391-402` | Misplaced brace in `filterHeadParts` (VIP-only chunk removal). Do not "fix" without regression runs. |
| H2 | MED | `SpotsBuilder.java:156-158`; `LedgersBuilder.java:261` | Swallow all exceptions; downstream null spots/no beams with only a WARN. |
| H3 | DOC | `StemsRetriever` Javadoc | Describes `finalizeStems` doing what `finalizeBeams` does. |
| H4 | DEAD | `BeamsBuilder` `maxBeamsGapX`, `maxBorderSlopeGap`; `NoteHeadsBuilder.purgeOverlaps:1543`; `StemBuilder.trimWideChunk:1221`; `HeadStemsCleaner` 3 helpers; `OldBeamGroup` (migration only) | Dead/unused. |
| H5 | LOW | multi-rest default (§3.2) | Unlinked multirest count -> `multirestDefaultValue` 1 silently shrinks the score. |
| (xref) | | `SigReducer.ReductionAdapter` write-only sets | See J4. |

## I. Steps: curves / symbols / links — `steps-curves-symbols-links.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| I1 | MED | `SlursBuilder.java:258-260`; `SegmentsBuilder.java:174-176` | Catch `Throwable` + warn; CURVES "done" with partial slurs/segments. |
| I2 | MED | `CurvesBuilder.java:576-611` | `rookies.remove` while iterating by index skips the next element. |
| I3 | DEAD | `ArcRetriever.java:227-229` | Empty horizontal-line branch. |
| I4 | DEAD | `CurvesBuilder.java:1170-1184,1258-1264` | `lineBoxLength/In/DeltaIn/DeltaOut` never read. |
| I5 | LOW | `LeggedIntersBuilder.java:229-231` | Leftover `factory.dump` for system 1. |
| I6 | LOW | `ClumpPruner.java:67` | Wrong logger class. |
| I7 | LOW | `ClumpPruner.java:196-205,232` | `requireNonNull(mirror)` may throw (depends on `isSpaceClear` null handling). |
| I8 | LOW | `Curves.java:186` | Derefs `view` (null in batch) with a configured break point (debug-only). |
| I9 | LOW | `ResidualClefBuilder.java:439-450` | O(glyphs x all inters) perf sink in LINKS epilog. |
| I10 | DOC | `ResidualClefBuilder.java:113-117` | Mentions accordion recoveries absent from `LinksStep.doEpilog`. |
| I11 | DEAD | `SymbolsFilter.java:416-424` | `processArea` weak-saving commented out (documented TODO). |

## J. SIG / inters / relations — `sig-inters-and-relations.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| J1 | HIGH | `TaskHistory.java:60-73` | Stale redo entries after a new action. |
| J2 | HIGH | `InterController.java:2470-2472` | Undo/redo never mark sheet modified. |
| J3 | DEAD | `Check.java:60,121,236-238`; `CheckSuite.java:318-337`; `Checkable` | `Check.failure` unused; nothing implements `Checkable`; stale Javadocs (RED/YELLOW/GREEN, "stop at first red"). |
| J4 | LOW | `SigReducer.java:2046-2047,2602-2604` | `ReductionAdapter.deleted/reduced` write-only; `reduce()` return ignores adapter purges (benign today). |
| J5 | MED | `SIGraph.java:1266-1289` | `reduceExclusions` ignores `isFrozen()`; contradicts `Inter.freeze()` doc. |
| J6 | DEAD | `SameVoiceRelation`; `SigValue.java:409-465` | Never instantiated; absent from persisted relation refs (would vanish on save). |
| J7 | MED | `SIGraph.java:431-437` | `excludeSig` re-points inters at old sig (suspicious copy of `includeSig`); unverified (U6). |
| J8 | LOW | `AbstractInter.java:385,1094,526` | Unbox nullable `Double` grade. |
| J9 | LOW | `Link.java:47-52` | `byReverseGrade` casts every relation to `Support` (CCE). |
| J10 | LOW | `AbstractHorizontalInter`; `SIGraph.addEdge`; `SigListener` | Misnamed concrete class; break-point-only override; empty listeners. |

## K. Classifier / shapes — `classifier-and-shapes.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| K1 | MED | `BasicClassifier.java:140-143,462-466` | If user+default model loads fail: `network.norms == null` -> NPE on first evaluation (and random-noise net). |
| K2 | LOW | `ShapeClassifier.java:47-59` | Preload failure swallowed into an unread `Future`; silent until first use. |
| K3 | MED | `AbstractClassifier.java:156`; `Classifier.java:216` | `Condition.ALLOWED` declared/documented but `evaluate` only tests `CHECKED` (blacklist feature not applied). |
| K4 | LOW | `SampleRepository.java:1380-1409` | Font symbols built only if `samples.zip` exists. |
| K5 | DEAD | `BasicClassifier.java:423-447` | `loadNorms` null checks can never fire. |
| K6 | DOC | `BasicClassifier.java:9` | "pre-DL4J" doc; no DL4J remains. |

## L. Text / OCR — `text-ocr-tesseract.md`

> **Not a bug (FIXED in 5.12.0):** the lyric `TextRole` NPE (upstream #1124) is fixed at `TextBuilder.java:221-223`; only its residual sites are listed below.

| ID | Sev | Location | Summary |
|---|---|---|---|
| L1 | MED | `TextBuilder` `findBreak`; `mapLyricLines` (§8) | `Double.MIN_VALUE` -> null partition -> NPE path (residual #1124 sites). |
| L2 | MED | `TesseractOCR.recognize` (§9) | Uncaught `RuntimeException`s (`Invalid image`, `UnsatisfiedLinkError` wrapper) fail TEXTS instead of degrading to "no text". |
| L3 | MED | `Languages.java:427,537-541` | `Selector.defineLayout` adds a null checkbox for remote codes absent from `ISO639-3.xml` (e.g. `osd`, `equ` — remote presence unverified); dialog may throw (U7). |
| L4 | LOW | `TesseractOCR.java:167-188` | `getSupportedLanguages` leaks `TessBaseAPI` on throw; non-volatile cache fields. |
| L5 | LOW | `TextWord.java:345`; `WordScanner.java:140-142`; `TesseractOrder.java:886` | NPEs on degenerate OCR iterator output. |
| L6 | DEAD | `OcrUtil.getOcr` Javadoc ("or null"); `OneLetterWords` regexp; `hasVowel` | Unused/misdocumented. |

## M. Rhythm / measures / voices — `rhythm-measures-voices.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| M1 | DEAD | `score\TimeSignatureFixer.java` (whole class) | No caller; do not assume time sigs are auto-corrected. |
| M2 | LOW | `MeasuresBuilder.java:423`; `DrumSet.java:187` | Translation keys with stray space. |
| M3 | MED | `MeasuresBuilder.java:288,412` | `buildStaffBarlines` assumes equal group counts per staff; IOOBE risk (tablature). Unverified (U3). |
| M4 | DEAD | `MeasureStack.shorten`, `connectTiedVoices` (`MeasureFixer.java:351`); `StackRhythm.checkStavesAreFilled`; `SlotsRetriever.getMaxMergeDx`; `Voice.insertForward`; `ChordsMapper.processAll` call site | Empty/dead. |
| M5 | MED | `MeasureStack.java:722-752`; `TupletGenerator.java:268`; `PartwiseBuilder.java:1024` | `getCurrentTimeSignature` Javadoc claims cross-page; body is in-page only -> multi-rest on a page's first measures exports as **1 whole note**. |
| M6 | MED | `Measure.java:2084-2114` vs `2125-2161` | `splitAt` omits `repeatSigns` (`splitBefore` handles them); keys/timeSigs all go left. |
| M7 | LOW | `MeasureStack.java:370` | `afterReload` `part.getMeasures().get(im)` no bounds check. |
| M8 | LOW | `TupletGenerator.java:326-328` | Empty sublist yields `TUPLET_SIX`. |

## N. Score / MusicXML export — `score-and-musicxml-export.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| N1 | MED | `PartwiseBuilder.java:628` | Non-drum part with `id` = 10 (mod 16) gets MIDI channel 10 (GM percussion); also channel sharing beyond 16 parts. |
| N2 | LOW | `PartwiseBuilder.java:3017-3019` | `pageWidth` adds vertical margin instead of horizontal (harmless: both 80). |
| N3 | MED | `PartwiseBuilder.java:2738` | `octaveShiftNumbers.clear();` is inside a comment; map never reset. |
| N4 | LOW | `PartwiseBuilder.java:4073-4079` | `MeasurePrint` staff-layout `add` inside the `if`; first staff never gets one. |
| N5 | LOW | `ScoreExporter.export` (compressed) | `Mxl.Output` not closed in `finally`; partial zip left on exception. |
| N6 | LOW | `Score.getFirstOccurrence`; `PartCollation` (§2.2); `LogicalPart.valueOf` (§1.4) | Null unboxing / NPE. |
| N7 | LOW | `DrumSet.java:187` (+ `dumpDrumSet` default true §7.2) | Stray-space key; debug dump on by default. |
| (xref) | | `TimeSignatureFixer` dead; `getCurrentTimeSignature` | See M1, M5. |

## O. Swing UI — `ui-swing.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| O1 | LOW | `OmrFont.java:150-151,186-187` | `requireNonNull` re-tests `content` instead of `dim`/`bounds` (copy-paste). |
| O2 | MED | `WaitingTask.java:103-130` | `JDialog` built/shown on a `java.util.Timer` thread (off-EDT); `finished()` vs `timer.cancel()` race. |
| O3 | MED | `StubsController.java:282-289,712-723` | `loadSheet` returns null on failure; `checkStubStatus` derefs it -> NPE in the background task. |
| O4 | LOW | `MusicFont.java:127-131`; `MusicFamily.java:154-155` | `musicFamily.getBackup()` on possibly-null family (latent). |
| O5 | DEAD | `MainGui.java:286-290`; `MacApplication` | Mac menu hooks commented out; class dead. |
| O6 | LOW | `ShapeBoard.java:266,273` | Double `new CustomSet()`; first unconditional. |
| O7 | LOW | `MemoryMeter.java:99-101,203-224` | Non-daemon monitor thread; init exceptions `printStackTrace`d. |
| O8 | DOC | `GlyphsController.asyncAssignGlyph`; `BookParameters` Javadoc; `OmrGui.properties` `Application.version = ???` | Stubs / wrong image names / placeholder. |
| (xref) | | `TaskHistory.add`; `StepMenu.StepAction` null step; off-EDT modal `JOptionPane` in `doInBackground` | See J1, B3. |

## P. Utilities / math — `utilities-and-math.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| P1 | HIGH | `GeoUtil.java:116-131` | `iou` returns 1.0 for rects disjoint on both axes. |
| P2 | LOW | `Trimmable.java:106` | `beforeMarshal` NPE on a null `@Collection` field. |
| P3 | LOW | `Rational.java:362,390` | `plus/times` int overflow unchecked (`compareTo` is overflow-aware). |
| P4 | LOW | `LogUtil.java:111` | Minute-resolution log name + `append=false`: same-name books in one minute overwrite each other's log. |
| P5 | LOW | `LogGuiAppender.java:49,63` | Drops events silently when the 10 000-slot queue is full. |
| P6 | DEAD | `util\Zip`; `InstancesWatcher`; `NeuralNetwork.relu/reluDif`; `misc\Debug`/`ProjectEncoding`; `logback-elements.xml` `org.nd4j.*` loggers | Dead/vestigial. |
| (xref) | | `Jaxb.marshal(Path)`; `DoubleNAdapter` shared `NumberFormat` | See E3, E4. |

## Q. Gradle build / dependencies — `build-gradle-and-dependencies.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| Q1 | LOW | `app\build.gradle:527` | `debug` task self-assigns `mainClass`. |
| Q2 | LOW | `app\build.gradle` ProgramId generation | Regeneration keyed on `commit.properties`, not the generated file. |
| Q3 | MED | `app\build.gradle` font download | Unpinned `ttfonts.net` `JazzPerc.ttf`, no checksum (supply-chain / reproducibility). |
| Q4 | DOC | `docs\_config.yml` | 5.11 vs 5.12.0. |
| Q5 | LOW | `app\build.gradle`; `gradle.properties` | Redundant `jaxb-impl` (implementation + runtimeOnly); `file.encoding` set twice; `ext.mainClass` default is a class-name string. |
| Q6 | MED | `packaging\build.gradle:107-108` | Unverified (U3): jlinked JRE module list omits `java.prefs`/`java.logging`/`java.management`; may be pulled transitively. |

## R. Packaging / CI / release — `packaging-ci-and-release.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| R1 | MED | `packaging\build.gradle:79-81,93-95` | `collectJars`/`customJre` `onlyIf` folder-absent: reruns reuse stale jars/JRE (`+Build+.bat:47-49` deletes first). |
| R2 | LOW | `+Build+.bat:39`; `audiveris-commons.gradle:21` | `findstr` scrape of `project.version`; a reformat breaks the build. |
| R3 | MED | `app\build.gradle`; `packaging\build.gradle:207-214`; `+Build+.bat:76-83`; `XmlExportRegressionTest.java:130-135` | JVM options hand-duplicated in 3(+1) places; `-Xmx8G` is a real knob. |
| R4 | LOW | `flatpak\build.gradle:22-23,122`; `gradle.properties:31`; `.gitmodules` (empty) | `flathubDir` inconsistency; `flatpak\flathub` submodule absent. |
| R5 | DOC | `dev\flatpak\*`; `packaging\README.md:74-80`; `docs\README.md:151-153` | Stale flatpak docs/scripts; stale runner table; wrong `pdf-build.sh` arg doc. |
| R6 | LOW | `build-scoop.yml`; `publish-winget.yml:35` | Console MSI vs first-`.msi` ambiguity; scoop workflow fires on every release. |
| R7 | LOW | `.gitignore:1,91`; `draft-release.yml` | Mercurial `syntax: glob`; `gradle.properties` listed but tracked; WiX relied on from runner image. |

## S. Testing / regression — `testing-and-regression.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| S1 | MED | `XmlExportRegressionTest` `updateReference :1003-1015`; workflow artifact upload `:80-82` | CI `test_update` rewrites baselines in the runner and discards them on success. |
| S2 | LOW | `testBatchPrintWithoutOcr` vs `testAllReferenceConversions` | `STACK_TRACE` check only in one test. |
| S3 | LOW | `app\build.gradle:378-380` | Excludes `**/jaxb/basic|facade/**` path-based; a package rename re-enables them. |
| S4 | LOW | `AudiverisTest`, `ChordNameInterTest`, `MomentsExtractorTest`, `jaxb\` fixtures | Zero executed assertions. |
| S5 | LOW | `XmlExportRegressionTest.java:603,936` | `audiveris.jvmArgs` split on `,`; tests spawn `java` from the test JVM's `java.home`. |

## T. Plugins / extensibility — `plugins-and-extensibility.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| T1 | MED | `Plugin.java:101-106,139,169` | `args` is null when no `<arg>` children; `check()` (DEBUG) and `buildCli` (on click) NPE. |
| T2 | LOW | `Plugin.java:364` | `runPlugin` prints via `System.out`, invisible in GUI log. |
| T3 | DOC | `config-examples\plugins.xml` | Stale MuseScore 2 / Finale 2014 / PriMus paths. |

## U. Contributing / conventions — `contributing-and-conventions.md`

| ID | Sev | Location | Summary |
|---|---|---|---|
| U1 | MED | `+Build+.bat`, `+Update (from upstream)+.bat` | LF-only `.bat`s with heavy `goto :label`; cmd.exe may mis-resolve labels. Not reproduced; fix = `.gitattributes` `*.bat text eol=crlf`. |
| U2 | DOC | `project-structure.md:110-111`; `app\README.md:105`; `README`/`docs\README` | Min Java 24/21 vs actual 25 (`gradle.properties:9`). |
| U3 | DOC | `dev\jalopy\java-convention.xml` | Auto-formatter no longer runs; member order only mostly alphabetical. |
