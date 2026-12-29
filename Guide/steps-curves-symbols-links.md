# Audiveris — Steps CURVES / SYMBOLS / LINKS (builder algorithms)

> **What this file is.** Scope: the **builder algorithms** behind the symbol-recognition + relation-linking phase that turns glyphs into a connected SIG — `CURVES` (`omr\sheet\curve\*`: `Curves` → `Skeleton`, `JunctionRetriever`, `ArcRetriever`, `SlursBuilder`/`CurvesBuilder`, `ClumpPruner`/`SlurLinker`, `ChordSplitter`, `SegmentsBuilder`, `WedgesBuilder`, `EndingsBuilder`, `RehearsalsBuilder`), `SYMBOLS` (`omr\sheet\symbol\*`: `SymbolsFilter` prolog, `SymbolsBuilder`, `InterFactory`, `DotFactory`, rest chords, `lateChecks`) and `LINKS` (`LinksStep`: `MeasureFiller`, `SymbolsLinker`, `SigReducer.reduceLinks`, `BeamHeadCleaner`, epilog `ResidualClefBuilder` + staff-tie check). Step dispatch/lifecycle is in `architecture-and-pipeline.md` (§4 table); inter/relation classes are in `sig-inters-and-relations.md`. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified for everything cited with `path:line`; things skimmed or not read are listed in the footer and `## UNCLEAR`. Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`. Note package placement: `InterFactory`/`DotFactory`/`SymbolsFilter` are in `omr\sheet\symbol\` (not `sig\inter\`); `ChordsBuilder` is `omr\sheet\note\ChordsBuilder`; `MeasureFiller` is `omr\sheet\rhythm\`; `BeamHeadCleaner`/`SigReducer` are `omr\sig\`; `ResidualClefBuilder` is `omr\sheet\clef\`.

## 0. 60-second orientation

- **Order** (`architecture-and-pipeline.md` §4): … `MEASURES` → `CHORDS` → **`CURVES`** (whole-sheet, *not* parallel) → **`SYMBOLS`** (∥ per system) → **`LINKS`** (∥ per system) → `RHYTHMS`. So when CURVES runs, bar lines, measures, head chords, stems, beams and text already exist; slurs link to *head chords*.
- **CURVES** (`CurvesStep.java:51-55` → `Curves.buildCurves` `Curves.java:126-167`): skeletonize BINARY → junctions → arcs → slurs → straight segments → wedges → endings → rehearsals. One shared skeleton, sheet-wide.
- **SYMBOLS** (`SymbolsStep.java:95-137`): prolog `SymbolsFilter.process` (erase good inters from NO_STAFF, keep weak ones as *optional glyphs*) → per system `SymbolsBuilder.buildSymbols` (cluster glyphs → classifier → `InterFactory.create`) → `ChordsBuilder.buildRestChords` → `InterFactory.lateChecks`.
- **LINKS** (`LinksStep.java:125-163`): `MeasureFiller` → `SymbolsLinker.process` → `SigReducer.reduceLinks` → `TremoloInter.aggregate` → `MeasureFiller` again → `InterCleaner` → `BeamHeadCleaner` → optional `clearFreeGlyphs` (default off). Epilog (`:102-120`): `ResidualClefBuilder` sheet-wide, then `SlurInter.checkStaffTie` for every slur.
- ⭐ **Classifier-made symbols are *candidates*** (grade = `Grades.intrinsicRatio` 0.8 × eval grade, `InterFactory.java:256`); several can overlap and are resolved by exclusions + contextual grades in `SigReducer`. Nothing in SYMBOLS is final.
- ⭐ **Mid-staff two-numeral time changes are not built automatically** (§9): only whole-glyph time shapes survive outside the header.
- ⭐ Fork-added behaviour here (all verified on `upstream/development` too via `git branch -r --contains`): `ResidualClefBuilder` (`ea53c6ee5`, `226f2d1a9`, `59e942eaa`), `purgeAlongLines` (`35614d3a6`), `bridgesBeams` (`56f1cf30d`), `ONE_LETTER_AMID_PUNCTUATION` (`ec3bb3476`).

## 1. CURVES — `Curves` platform and `Skeleton`

`new Curves(sheet)` builds the skeleton immediately in the ctor (`Curves.java:99-116`); `buildCurves` then runs the builders in this fixed order (`:126-167`): `JunctionRetriever.scanImage` → `new SlursBuilder(this)` (created *before* arc scan because `ArcRetriever.determineShape` calls `slursBuilder.computeModel`) → `ArcRetriever.scanImage` → `slursBuilder.buildSlurs` → `SegmentsBuilder.buildSegments` → `WedgesBuilder.buildWedges` → `EndingsBuilder.buildEndings` → `RehearsalsBuilder.buildRehearsals`. Wedges consume segments (removed from `curves.getSegments()`, `WedgesBuilder.java:127-128`); endings then iterate the leftovers; rehearsals work on a *copy* (`RehearsalsBuilder.java:112`).

### 1.1 `Skeleton.buildSkeleton` (`Skeleton.java:254-305`)

1. `BINARY` ByteProcessor **(with staff lines — NOT NO_STAFF)** duplicated + `skeletonize()` (ImageJ).
2. `CurvesCleaner` (`:536`, a `PageCleaner`) erases **non-crossable** inters: `ShapeSet.Heads`, `ShapeSet.Beams`, `LYRICS`, `TEXT` (`:270-275`); then **crossable** ones: thick/thin bar lines, connectors, `LEDGER`, `STEM` (`:278-285`). Erased inters are remembered per system (`nonCrossables`, `crossables`) for later crossing checks. `useHeader` (default true) erases each system header (`eraseSystemHeader`, margin 2 I).
3. `eraseDistantRegions` (`:562-640`): keep only staff rect grown by `maxDxFromStaff` 1 I × `maxDyFromStaff` 10 I, the gaps between consecutive staves whole, and above the first staff the *median* inter-staff gap; everything else painted white.
4. `threshold(127)`.
- **Pixel colour codes** are the state machine (`Skeleton.java:90-102`): `HIDDEN` 230, `PROCESSED` 180(+`ArcShape.ordinal()`), `ARC` 140, `JUNCTION` 80(+grade ≤10), `JUNCTION_PROCESSED` 90. `isProcessed(pix)` = 180..189 (`:472`); `ArcShape.values()[pix − PROCESSED]` is how a pivot neighbour's shape is recovered (`CurvesBuilder.java:1099`). ⛔ Adding an `ArcShape` constant beyond 9 values would collide with `JUNCTION`/`ARC` codes — currently 6.
- Headings 0..8 with `dxs/dys/scans` tables (`:122-141`); `scans[lastDir]` is the neighbour visit order that gives the "keep going straight" bias.

### 1.2 `JunctionRetriever` (`JunctionRetriever.java:90-161`)

Scans x,y from 1: a foreground or already-junction pixel with **> 2** 8-neighbours becomes `JUNCTION + vicinity.getGrade()`; `sideGrade` (`:173`) suppresses a junction side-adjacent to a better-graded one (it is reset to `ARC`). Everything else → `ARC`.

### 1.3 `ArcRetriever` (`ArcRetriever.java`)

- `scanImage` (`:454-480`): every `ARC` pixel starts `scanArc`; every unprocessed junction → `scanJunction` (all 8 headings; touching junctions get a point-less **void arc** in `skeleton.voidArcsMap`, `:510-517`). `arcsEnds` sorted by abscissa (`:479`) — later range scans `break` on `end.x > xMax`.
- `walkAlong` (`:558-599`): follows `ARC` pixels; **vertical-run test**: if the BINARY vertical run at the pixel is longer than `maxRunLength` (0.6 I) an artificial `JUNCTION` is planted and the arc stops (a long vertical part cannot belong to a slur unless near vertical) — and the symmetrical end-of-long-run handling (`:581-595`).
- `determineShape` (`:181-247`) → `ArcShape`: `< arcMinQuorum` (1.75 I) points ⇒ `SHORT`; `isStaffArc` (`:274`): ≥ `minStaffArcLength` 0.5 I and within `minStaffLineDistance` 0.15 I of the closest line ⇒ `STAFF_ARC` (≤ `maxStaffArcLength` 5 I) else `IRRELEVANT`; 3 colinear points (`sin² ≤ (sin 4°)²`) + mean distance ≤ 0.1 I ⇒ vertical ⇒ `IRRELEVANT`, else `LINE`; else `slursBuilder.computeModel(points,false)` is a `CircleModel` ⇒ `SLUR`; else `IRRELEVANT`. An **empty `if` (horizontal line)** at `:227-229` is dead.
- `ArcShape` flags (`ArcShape.java:34-59`): `SHORT`(slur+wedge) `SLUR`(slur) `LINE`(slur+wedge) `STAFF_ARC`(slur) `IRRELEVANT`(neither). Only `isSlurRelevant` arcs enter `skeleton.arcsMap` (keyed by **both** end points) and `arcsEnds`; the rest are `hide`n (pixels → `HIDDEN`, `:255`).
- Each shape's ordinal is also *stored in the end pixels* (`storeShape` `:532-543`).

### 1.4 `CurvesBuilder` — generic curve growing (`CurvesBuilder.java`)

Abstract base of `SlursBuilder` and `SegmentsBuilder`. **`buildCurve(seedArc)`** (`:198-245`): trunk = curve from the seed (+ its model) → for `rev ∈ {false(right), true(left)}`: `extend(trunk, clump)` then `weed(clump)` → cross-product of left×right clump members → `createInter` → `pruneClump`. **Both sides must be non-empty** (the trunk itself is always in each clump).
- **`extend`** (`:515-620`): breadth-first over "rookie" extensions. Per extension: if its end has a junction (**pivot**) ⇒ `scanPivot` (arcs leaving the pivot, `:1061-1136`); else ⇒ `scanGap` (`:1017-1049`: arcs whose end lies in the extension area `lookupArea` of length `gapBoxLength` 1 I; remove those whose straight line hits a *non-crossable* erased inter (`filterReachableArcs` `:633`); `isGapAcceptable` = largest white hole in the BINARY along the line ≤ `gapMaxLength` 0.25 I (`:889-921`, via `CurveGap`; adjacency within 1 px accepted)). Competing paths reaching the same pivot keep the better-graded one (`:585-610`). Hard cap `maxExtensionRookies` **50** ⇒ log "giving up" and `break` (`:565-569`).
- `bridgesBeams()` (default false; **`SegmentsBuilder` true** `SegmentsBuilder.java:148-152`): `findArcsPastBeams` (`:720`) also looks across an erased beam on the curve direction — a volta bracket touching beams.
- `CurveGap` (`CurveGap.java`): rather-horizontal vs rather-vertical gap area ±1 px (`MARGIN`) around the line; `computeVector` marks pixels with BINARY value **0** (black) as 1; `getLargestGap` = longest run of 0s.
- `Curve.retrieveGlyph` (`Curve.java:496-543`): builds the curve glyph from **BINARY vertical runs** containing the curve points whose run ends stay within `maxRunDistance` (0.25 I for slurs); needs ≥ `minRunRatio` (0.75) × curve width runs, else null (⇒ no inter).
- Debug: `Curves.checkBreak` + constant `breakPointCoordinates`; `view` is null unless GUI + `displayCurves`, so a configured break point in batch would NPE (`Curves.java:186`) — debug-only.

## 2. Slurs — `SlursBuilder`, `SlurInfo`, `ClumpPruner`, `SlurLinker`

- **Seeds** (`getSeedArcs` `SlursBuilder.java:606`): arcs ≥ `arcMinSeedLength` 0.5 I, sorted by decreasing length. Pass 1: unassigned arcs of shape `SLUR`. Pass 2: all other unassigned arcs, with `maxLength = arc.getLength()` so extension never adds an arc longer than the seed (`:225-239`, `addArc :143`).
- **Models**: `computeModel` (`:400-467`): rough `Circle(p0,p1,p_mid)`; radius < `minCircleRadius` 0.4 I (seed 0.3 I) or arc angle > `maxArcAngleHigh` 190° ⇒ null; fitted circle used only if radius within `similarRadiusRatio` 25 % of rough, else the rough one; mean distance > `maxArcsDistance` 0.15 I ⇒ null. `SlurInfo` keeps a global model + two **side (osculating) models** over the last `sideModelLength` 6 I points (`SlurInfo.java:125-154`): `CircleModel` if valid else `LineModel` — long slurs are ellipse-like. `SlurInfo.getCurve` (`:174-227`) merges left/right circle Béziers with an affinity ratio so the middle fits.
- **`addArc`** (`:137-209`): arc projection on the side-model end vector ≥ `minProjection` (−1 I); `arcDistance` ≤ `maxExtDistance` 0.45 I; new side model must not flip concavity (`ccw` sign) vs the slur model.
- **Grades** (`computeImpacts` `:274-394`): distance impact (side models; ≤ `maxSlurDistance` 0.1 I), arc angle between `maxArcAngleLow` 170° and `High` 190°; full evaluation also needs angle from vertical ≥ 10° (full at 25°), width ≥ 0.7 I (full 1.5 I), height ≥ 0.07 I (full 1.0 I). Inter = `SlurInter(slur, impacts)` kept only if grade ≥ `SlurInter.getMinGrade()` = `AbstractInter.getMinGrade` → `Grades.minInterGrade` = 0.8 × 0.1 = **0.08** (`AbstractInter.java:1679`, `Grades.java:86`) and a glyph was found (`createInter :496-510`).
- **`weed`** (per side clump, `:1102-1151`): intrinsic impacts → `purgeIdenticalEndings` (same end point ⇒ best grade) → `purgeStaffLines` (end within `maxStaffLineDy` 0.2 I of a line **and** ending as `STAFF_ARC` part, or incidence < `maxIncidence` 15° ⇒ deleted; a null closest staff ⇒ keep, `:923-926`) → `purgeAlongLines` (`:854-893`: middle half of the points within `min(maxStaffLineDy, line thickness)` of a line ⇒ it is staff-line residue) → `purgeShortests` (segment² < (0.5)² × longest²) → keep only grade ≥ longest's grade.
- **`ClumpPruner.prune`** (`ClumpPruner.java:138-218`): per clump (all candidates sharing a start), lookup areas via `SlurLinker.defineAreaPair`; for each system intersecting both sides, `ClumpLinker.selectSlur` picks the candidate with best **head-chord links** (non-orphans first, `selectAmong` by weighted euclidean distance / point count `:506-512`; orphans only as fallback). Winner: *tie decision happens here too* (same integer pitch, same staff, space clear, trying mirror heads, `:185-207`) — "ties will be (re-)checked at end of LINKS". `doLink` adds `SlurHeadRelation` edges (`:278`). Only the selected slur is added to the SIG (`SlursBuilder.pruneClump :757-767`: `assign()` its arcs, `pageSlurs.add`).
- **`SlurLinker`**: head areas differ for "horizontal" (slope ≤ `slopeSeparator` or wide) vs "vertical" slurs (`defineAreaPair :197-307`, `isHorizontal :362`); `selectBestHead` requires the head reference point on the concave side (`dotProduct(ref−end, bisUnit) > 0`, `:616`); a chord cannot link both ends (closer target wins, `:466-474`); mirror-chord conflicts resolved by stem direction / other-staff direction / fewest beams (`:476-541`); **orphan** slur allowed only if rather horizontal (`maxOrphanSlope`), closest staff exists and is not tablature, ends in the part's first (left) / last (right) measure, and within `maxOrphanDx` of `staff.getHeaderStop()` (left) or staff end (right) (`canBeOrphan :130-180`). Manual slurs skip the orphan test (`:564`).
- **After all clumps** (`buildSlurs :217-261`): `handleTieCollisions` (`:676-752`; ≥ 2 ties on one chord side from ≥ 2 distinct origin chords ⇒ `ChordSplitter.split`, skipped if the leading note has a mirror — "TODO what to do???" `:742`), `dispatchToParts` (`:518`; `slur.crosses.parts` warning), `page.connectOrphanSlurs()` per page (purges the ones that cannot connect), `handleCollisions` (info only, `:629-664`).
- **`ChordSplitter`** (`ChordSplitter.java`): partitions heads by tie origin, extracts sub-stems of ≥ `minSubStemLength` (`getSubStems :202-249`) joined by `StemAlignmentRelation`, else the root stem is shared by sub-chords.
- `GlyphSlurInfo` = degenerate `SlurInfo` for a **manual** slur built from a glyph (`KeyPointsBuilder`).

## 3. Segments, wedges, endings, rehearsals

- **`SegmentsBuilder`** (`SegmentsBuilder.java`): `LineModel` curves; seeds = arcs ≥ `arcMinSeedLength` that are `isWedgeRelevant` (`SHORT`/`LINE`), slope ≤ `maxWedgeSlope`, and with **both ends outside every staff height** (`staff.distanceTo(end) > 0`; `OneLineStaff` ignored) (`:252-300`); the `assigned` flag set by slurs is reset first (`:259`). Unlike slurs, seeds are *not* skipped when assigned, hence `purgeDuplicates` (same start+stop) (`:310`). `weed` keeps the longest X-range curve (`:362-370`); `pruneClump` is empty. Each accepted segment → `SegmentInter` into `curves.getSegments()` (not yet in any SIG).
- **`WedgesBuilder.buildWedges`** (`:101-139`): two passes (`rev` = closed-left = crescendo `CRESCENDO`; right ⇒ `DIMINUENDO`), segments sorted by left/right abscissa; pair s1,s2 whose closed ends are within `closedMaxDx` 0.2 I × `closedMaxDy` 0.5 I, open ends ≥ `openMinDyLow` 0.5 I apart and aligned within 20° of vertical, min width ≥ 2 I; grade ≥ `WedgeInter.getMinGrade()`. The inter goes in the SIG of the staff closest to the reference point (`:239-240`); glyph = compound of both segment glyphs.
- **`EndingsBuilder`** (`:112-338`): segment of length ≥ `minLengthLow` 6 I, slope ≤ 0.02 vs skew, staff **at or below** (`getStaffAtOrBelow`) with vertical gap ≥ 2.5 I, length ≥ 0.8 (first measure of system 0.6) × related measure width (**needs `Measure`s ⇒ relies on MEASURES having run**), left/right **legs** via `lookupLeg` (vertical `StraightFilament`s from `system.getVerticalSections()` via `FilamentFactory`), rejected as a box side by `closesBox` (`:356`: leg bottoms joined, or rising legs both sides). Bar lines inside the segment (`getMiddleBars`, `maxBarShift`) split it into several `EndingInter`s joined by `NoExclusion`. `grabSentences` links left-corner text (role `EndingNumber` if value equals ending number else `EndingText`). `ending.searchLinks` → `EndingBarRelation`; **abnormal unless a LEFT-side bar link exists** (`:501-514`) ⇒ later purged by `SigReducer.checkAbnormals`.
- **`RehearsalsBuilder`** (`:249-317`): two stacked horizontal segments above the first staff of the lowest overlapping system (`systems.get(size-1)`), left+right legs, then **local OCR** (`BlockScanner.scanBuffer` + `TextBuilder.processBuffer`) of the enclosure interior with the box ink erased; exactly one text line ⇒ `RehearsalInter` + `WordInter`s (`Containment`) and added to its `Measure`. Needs Tesseract (see `text-ocr-tesseract.md`).
- `LeggedIntersBuilder` (`:104-235`): leg search box `±maxLegXGap` 0.5 I, `legYMargin` 0.25 I, leg ≥ `minLegLow` 1 I, stem-thickness × 1.4 filaments. Constants `lineBox*` in `CurvesBuilder` are **never used** (dead).

## 4. SYMBOLS prolog — `SymbolsFilter` (`SymbolsFilter.java:188-216`)

Starts from the **NO_STAFF** source; `SymbolsCleaner` (`:270`) erases (`eraseInters :330-407`): tablature areas, each staff header area (margin 0.5 I), then partitions the system's inters:
- **frozen** (header) and **`LyricItemInter`** ⇒ strong (erased);
- `WordInter` with `value.length() ≤ maxSymbolLength` (3) **or** one letter amid punctuation (`^\W*\p{L}\W*$`, e.g. a segno read as "./S/." — `:94-95`, `:365-375`) is *skipped* (left in the image as symbol material); longer words erased;
- ensemble members handled via the ensemble, except beams and words; sentences via words;
- `canHide` (`:304`): stems erased only if contextual grade ≥ `minStemContextualGrade` 0.7; heads ≥ `minHeadContextualGrade` 0.6; others per `PageCleaner.canHide`. **Not hideable ⇒ "weak"**: erased too, but their pixels are kept as **optional glyphs** (`processGlyph :434`, heads via template foreground pixels `visit(HeadInter) :488`) and re-offered to `SymbolsBuilder`, so weak notes can compete as parts of bigger symbols.
- Result: `buffer.threshold(127)` → vertical `RunTable` → `GlyphFactory.buildGlyphs(..., SYMBOL)` → each glyph registered in the glyph index, group `SYMBOL`, added to **every system containing its centroid** (`dispatchPageSymbols :157-171`). The `processArea` weak-saving block is commented out (`:416-424`) — area-based weak inters (beams, barlines, brackets) are erased without optionals ("TODO" `:266`).

## 5. SYMBOLS — `SymbolsBuilder` (`SymbolsBuilder.java`)

Per system (`buildSymbols :155-181`): `retrieveFineBoxes` (a `smallChordMargin` 1 I box right of each `SmallChordInter`, for small flags) → `getSymbolsGlyphs` (SYMBOL-group glyphs + optionals with weight ≥ `minWeight` 0.03 I², or ≥ `minFineWeight` 0.006 I² if hitting a fine box) → `Glyphs.buildLinks(glyphs, maxGap 0.8 I)` graph → `processClusters` (`:318-359`): connected sets; size 1 ⇒ `evaluateGlyph` if `classifier.isBigEnough`; size > 1 ⇒ capped to the `maxPartCount` **7** heaviest parts then `GlyphCluster(SymbolAdapter).decompose()` — every connected subset becomes a compound glyph (`isTooLarge`: width > 4 I, height > 10 I unless left of system; `isTooLight` via classifier).
- `evaluateGlyph` (`:191-237`): needs a closest staff (just an indication); `classifier.evaluate(glyph, system, maxEvaluationCount **2**, Grades.symbolMinGrade **0.15**, Condition.CHECKED)`; each eval → `factory.create`; competing inters from the same glyph get `Exclusion(OVERLAP)`. Per-eval exceptions are caught and logged (`:233`) — one bad shape never aborts the system.
- ⭐ Combinatorial: cost grows with parts per cluster (cap 7) — the reason mid-staff clefs get fragmented (see §10).

## 6. `InterFactory.doCreate` — shape → inter (`InterFactory.java:251-573`)

| Shape family | Result | Notes |
|---|---|---|
| `CLUTTER` | null | |
| `OTTAVA/QUINDICESIMA/VENTIDUESIMA` | `OctaveShiftInter.create` | ⭐ **fork change (`5039ecf9b`)**: grand-staff-aware staff pick (`selectStaff` — staff the sign sits above/below, not just ordinate-closest) + dashed-line extent scan (`detectDashEnd`, NO_STAFF band scan) so the line embraces the right chords → a complete start **and** stop in export. Upstream was "staff very questionable" + fixed placeholder length (orphan start, no stop). |
| `DOT_set` | null, `dotFactory.instantDotChecks` | §7 |
| `REPEAT_*_BAR(S)` | `MeasureRepeatInter.create` | |
| clefs `G/F/C/PERCUSSION` | `ClefInter.createValid` | |
| `KEY_*` | `new KeyInter(grade, shape)` | whole-key symbol |
| `TIME_TWO..TIME_TWELVE, TIME_SIXTEEN` | `NumberInter.create` | **general number, not time** (see §9); `TIME_ONE`/`ZERO` commented out `:320-321` |
| `COMMON_TIME, CUT_TIME, TIME_FOUR_FOUR…TIME_TWELVE_EIGHT` (11) | `TimeWholeInter.create` | |
| `FLAG_*`, `SMALL_FLAG*` | `AbstractFlagInter.createValidAdded(…, systemStems)` | |
| rests `LONG..ONE_128TH` | `RestInter.createValid(…, systemHeadChords)` | |
| `TUPLET_THREE/SIX` | `TupletInter.createValid(…, systemChords)` | |
| `FLAT/NATURAL/SHARP/DOUBLE_*` | `AlterInter.create` + `setLinks(systemHeads)` | null on tablature |
| articulations | switch `articulations` | |
| `CODA/SEGNO/DAL_SEGNO/DA_CAPO` | `MarkerInter` + `linkWithStaffBarline` | |
| `FERMATA*`, `CAESURA/BREATH_MARK` | `FermataInter`/`AbstractPauseInter` `createValidAdded` | |
| `DYNAMICS_*`, `CRESCENDO/DIMINUENDO` (glyph shapes), `PEDAL_*` | direct `new` | |
| `GRACE_NOTE*`, `TR/TURN*/MORDENT*`, `ARPEGGIATO`, `BOW_*` | `…createValidAdded` | |
| `TREMOLO_*` / `DIGIT_*` / `PLUCK_*` / `ROMAN_*` / `PLAYING_*` | switches `tremolos` / `fingerings` / `pluckings` / `frets` / `drumNotation` (+ unpitched staff) | |
| default | null (debug log) | |

`create` adds the inter to the SIG if the factory method did not (`:219-221`). `createManual`/`doCreateManual` (`:808-1045`) is the GUI-drop twin (grade 1.0, `setManual(true)`).

## 7. Dots — `DotFactory`

`DOT_set` evaluations are *deferred*: `instantDotChecks` (`DotFactory.java:516-534`) rejects a dot closer than `minDyFromLine` 0.3 I to a line/concrete ledger (`checkDistanceToConcreteLine :175-231`; free dots outside the staff with no ledger nearby are OK), records a `GlyphDot`, and immediately tries **repeat dot** (`instantCheckRepeat :424`: pitch check, needs a nearby bar line link → `RepeatDotInter` + bar relation) and **staccato** (`instantCheckStaccato :480`, switch `articulations`). `lateDotChecks` (called from `InterFactory.lateChecks`, after rests exist): `lateAugmentationChecks` phase 1 (`lateNoteAugmentationCheck :619`: head link + shared-head links + rest links ⇒ `AugmentationDotInter`) and phase 2 (second dot: `lateDotAugmentationCheck :571`, double dots chained on first dots); `lateRepeatChecks` (`:651`: pair repeat dots, delete unpaired, `checkStackRepeats :264` — if dot count ≥ staff count on a stack side, everything overlapping repeat dots is deleted; virtual dots from `StaffBarline` shape count). `filterMirrorHeads` is dead ("NO LONGER USED" `:353`).

## 8. Rest chords and `lateChecks`

- `ChordsBuilder.buildRestChords` (`note\ChordsBuilder.java:170-180`): **one `RestChordInter` per `RestInter`**, staff = closest, `addMember(rest)`. Runs *after* symbols so rests exist; head chords were made earlier in CHORDS.
- `InterFactory.lateChecks` (`:784-794`): `dotFactory.lateDotChecks()` → `handleComplexDynamics` (longer dynamics like "mf" swallow shorter ones via `DynamicsInter.swallowShorterDynamics`, `:656-689`) → `handleTimes`.
- `handleTimes` (`:700-776`): collects `TimeWholeInter`/`TimeCustomInter`/`TimeNumberInter`, **drops those left of `staff.getHeaderStop()`**, dispatches the rest into stacks, builds a **`BasicTimeColumn`** per stack with ≥ 1 candidate and `retrieveTime()`; if validated (≠ −1), any overlapping non-ensemble neighbour with *lower* grade than a time inter is `remove()`d at once (`:749-773`). (Header times: `steps-grid-headers.md` §9.)

## 9. Numbers → time / measure counts (and the 12/8 mid-staff hole)

- Classifier shapes `TIME_TWO`…`TIME_TWELVE`,`TIME_SIXTEEN` become **`NumberInter`** (`InterFactory.java:322-334`), a temporary "integer" (`NumberInter.java:66-69`).
- `TimeNumberInter` (the half of a split time sig) is created automatically in **only one place**: `HeaderTimeBuilder.java:609` (`TimeNumberInter.create`) — plus manual GUI drops (`NumberInter.preAdd :344-404`) and `NumberInter.linkAndConvert :168-225` which converts a `NumberInter` to a `TimeNumberInter` **only if its search link partner is already a `TimeNumberInter`** (`:202`).
- `SymbolsLinker.linkNumbers` (`SymbolsLinker.java:224-236`): `nb.linkAndConvert(); nb.remove();` — **"Even if not linked!"**. A `NumberInter` linking to a `MultipleRestInter`/`MeasureRepeatInter` becomes a `MeasureCountInter` (multi-digit counts, e.g. 41, are re-assembled by re-classifying neighbouring glyphs, `measureCount :242-315`, digit glyph gap `maxDigitGap`); otherwise it is deleted.
- ⭐ **Consequence (code-derived, not run):** outside the header, a two-glyph time signature (e.g. "12" over "8" after a barline) yields two `NumberInter`s with **no `TimeNumberInter` partner**, so both are removed in LINKS and `handleTimes` never sees a pair. Only **whole-glyph** shapes (`TimeWholeInter`: `COMMON_TIME`, `CUT_TIME`, 4/4, 2/2, 2/4, 3/4, 5/4, 6/4, 3/8, 6/8, **12/8**) or manual entry survive mid-staff. `BasicTimeColumn`'s num/den path therefore only runs for header-derived leftovers or manual `TimeNumberInter`s. Header whitelist/limitations: `steps-grid-headers.md` §9.3.
- `SigReducer.checkTimeNumbers` (`SigReducer.java:1356-1378`): any `TimeNumberInter` without a `TimeTopBottomRelation` is removed; `checkTimeSignatures` (`:1388-1442`): inserts `INCOMPATIBLE` exclusion between a time sig and every note since the previous bar line (a time sig must precede notes of its measure).

## 10. LINKS

### 10.1 `LinksStep.doSystem` (`LinksStep.java:125-163`)

1. `MeasureFiller.process` (`rhythm\MeasureFiller.java:73-91`): dispatch `ClefInter` + `KeyInter` of the SIG into `measure.addInter` via stack/part (**only these two classes**, `FILLING_CLASSES :48`). Called **twice** (before and after reduction) and again from `ResidualClefBuilder`.
2. **`SymbolsLinker.process`** (`:359-374`), fixed order: `linkDynamics` (`dynamics.linkWithChord`) → `linkTexts` (`sentence.link(system)`) → `linkPedals` (no chord above ⇒ `setAbnormal(true)`) → `linkWedges` (`searchLinks`, left+right) → `linkFermatas` (barline first, else chord, **else the fermata is removed**) → `linkGraces` (right-most small chord of a beam group; indirect via grace-head ← slur ← chord-head first, else proximity `searchLinks`; `ChordGraceRelation`) → `linkAugmentationDots` (`chord.countDots`, may discard dots) → `linkTuplets` (`TupletsBuilder.linkStackTuplets` per stack) → `linkOctaveShifts` → `linkNumbers` (§9) → `KeyInter.lookupCandidates(system)` (mid-staff key changes, explicitly *before* abnormal alters are removed `:372`). Each loop body is try/catch-logged (`error.in.for`).
3. **`SigReducer(system, true).reduceLinks()`** (`SigReducer.java:2220`) → `reduce(AdapterForLinks)` (`:2022-2082`): overlap exclusions (`detectOverlaps`, header inters skipped) → `checkFrozens` (= `analyzeFrozenInters`: delete anything excluded with a frozen inter, `:395-420`) → contextualize → `prolog` (`analyzeChords`, "still needed because of cue beams") → loop until no change: `contextualizeAndPurge` (low contextual grade deleted) → `checkSlurOnTuplet` (slur ≤ `maxTupletSlurWidth` 3 I whose box shifted above/below intersects a good tuplet is deleted, `:1229`) → `checkConsistencies` repeated while modifs > 0 → `sig.reduceExclusions()` → late consistencies. **`AdapterForLinks.checkConsistencies`** (`:2511-2546`): `checkAbnormals` (remove `isAbnormal && !canStayAbnormal && !manual`) → `checkRomans` → `checkStemEndingHeads` → `checkHeads` → `checkDoubleAlters` (needs `AlterHeadRelation`) → `checkTimeNumbers` + `checkTimeSignatures` → `checkArticulations` (one per shape per chord) → `checkAugmentationDots`/`AugmentedHeads`/`AugmentedRests`/`AugmentedDots` → `checkIsolatedAlters` → `checkMeasureCounts` (count needs `MultipleRestCountRelation` or `MeasureRepeatCountRelation`). Foundations variant (`AdapterForFoundations`) is the REDUCTION step's.
4. `TremoloInter.aggregate(system)` → `MeasureFiller` → `InterCleaner.purgeContainers` (part lyric lists) → **`BeamHeadCleaner`**: removes **all `BeamHeadRelation` edges** (`BeamHeadCleaner.java:70-76`) — "now useless". `removeFreeGlyphs` constant default false.

### 10.2 Epilog (sheet-wide, after every system finished) — `LinksStep.java:102-120`

1. **`ResidualClefBuilder.process`** (`clef\ResidualClefBuilder.java:175-202`): per system, zones = each staff's area bounds grown ±2 I vertically, starting at `staff.getHeaderStop()`. Candidate glyphs: any glyph-index entity with weight ≥ 0.005 I², w and h ≤ `maxClefWidth` 4 I, intersecting a zone, **not yet `examined`** (sheet-wide set so a glyph in two systems' margins is tried once), and either **unclaimed** (no inter uses it, `findClaimingInter` scans *every system's every inter*) or claimed only by a weak `STEM`/`NOTEHEAD_VOID` of grade ≤ `weakClaimGradeCeiling` 0.65 (`:462-476`). Candidates grouped by `Glyphs.buildLinks(…, 0.8 I)`; each connected cluster is merged with `GlyphFactory.buildGlyph` (weight/box measured on the compound, not summed) and must satisfy weight 0.5..6.0 I², w 0.6..4 I, h 1.5..5 I, a closest staff must exist; staff = nearest by `doubleDistanceTo`. Classifier `evaluate(compound, system, depth 5, minGrade **0.35**, CHECKED)`; **first clef-family shape** (`G_CLEF, G_CLEF_SMALL, F_CLEF, F_CLEF_SMALL` only — **no C clef, no 8va/8vb**) → `ClefInter.createValid`; on success evict the weak claimants it reclaimed, `addVertex`, log. Impacted systems get a fresh `MeasureFiller` so `Measure.getClefBefore` sees it.
2. **Tie check**: `SlurInter.checkStaffTie(systemHeadChords)` for every slur (`SlurInter.java:437-452`): tie ⇔ both heads exist, same staff, `areTieCompatible`, `isSpaceClear`. Runs *after* the clef recovery so head pitch is clef-correct. Cross-system ties are PAGE's job (`checkCrossTie :405`).

## 11. Inventory

| Class (`omr\sheet\curve\`) | Role |
|---|---|
| `Curves`, `CurvesStep` | platform / step; builder order |
| `Skeleton` (+`CurvesCleaner`) | skeleton buffer, pixel codes, erased inters, distant-region erase |
| `JunctionRetriever`, `ArcRetriever`, `Arc`, `ArcShape`, `ArcView` | junctions, arcs, arc shape, oriented view |
| `CurvesBuilder` (abstract) | curve growing (extend/gap/pivot) |
| `SlursBuilder`, `SlurInfo`, `GlyphSlurInfo`, `CircleModel`, `LineModel`, `Model` | slur candidates + models |
| `ClumpPruner`, `SlurLinker`, `SlurHeadLink` | clump selection, head links |
| `ChordSplitter` | split chord on conflicting ties |
| `SegmentsBuilder`, `SegmentInfo`, `Curve`, `CurveGap` | straight segments, glyph retrieval, gap check |
| `WedgesBuilder`, `EndingsBuilder`, `RehearsalsBuilder`, `LeggedIntersBuilder` | wedge/ending/rehearsal inters |

| Class (`omr\sheet\symbol\`) | Role |
|---|---|
| `SymbolsStep`, `SymbolsFilter`, `SymbolsBuilder` | step, prolog, glyph→inter search |
| `InterFactory`, `DotFactory` | shape→inter, dot interpretation |
| `LinksStep`, `SymbolsLinker`, `InterCleaner` | links, relation linking, container purge |

| Key constants | Value |
|---|---|
| `Grades.symbolMinGrade` / `intrinsicRatio` / `minInterGrade` | 0.15 / 0.8 / 0.8×0.1 |
| `SymbolsBuilder` `maxPartCount`/`maxEvaluationCount`/`maxGap` | 7 / 2 / 0.8 I |
| `ResidualClefBuilder` `residualClefMinGrade`/`candidateSearchDepth` | 0.35 / 5 |
| `Skeleton` `maxDyFromStaff`/`maxDxFromStaff` | 10 I / 1 I |
| `CurvesBuilder` `gapMaxLength`/`maxExtensionRookies` | 0.25 I / 50 |

## Cross-subsystem dependencies

- ← `steps-grid-headers.md`: `Staff.getHeaderStop()` (orphan-slur bound, residual clef zone start, `handleTimes` header filter), `Skew`, NO_STAFF image (SYMBOLS), BINARY vertical table (curve glyphs); header time/key/clef inters are *frozen* and treated as strong here.
- ← `steps-stems-beams-heads-ledgers.md`: head chords (`HeadChordInter`), stems (crossable), beams/heads (non-crossable), small chords (fine boxes), `BeamHeadRelation` (cleared in LINKS), `ResidualBeamBuilder` (cited in the clef builder as its model).
- → `sig-inters-and-relations.md`: `SlurInter`, `SlurHeadRelation`, `WedgeInter`, `EndingInter`/`EndingBarRelation`, `RehearsalInter`, `NumberInter`/`TimeNumberInter`/`MeasureCountInter`, `AugmentationDotInter`, `RepeatDotInter`, `Exclusion`/`NoExclusion`, `ChordGraceRelation`, `AbstractInter.getMinGrade`.
- → `classifier-and-shapes.md`: `ShapeClassifier.evaluate(glyph, system, count, minGrade, conditions)`, `Condition.CHECKED`, `isBigEnough`, `ShapeSet.Heads/Beams`, `Grades`.
- → `image-run-lag-glyph.md`: `RunTable`, `GlyphFactory`, `GlyphCluster.decompose`, `Glyphs.buildLinks`, `FilamentFactory<StraightFilament>`, glyph index (`registerOriginal`).
- → `text-ocr-tesseract.md`: `RehearsalsBuilder` runs Tesseract locally (`BlockScanner`/`TextBuilder`); `SymbolsFilter` keeps short words; `LinksStep.impact` re-links lyrics/sentences; `EndingsBuilder.grabSentences`.
- → `rhythm-measures-voices.md`: `MeasureFiller`, `Measure.getClefBefore`, rest chords, augmentation dots, tuplets; `Page.connectOrphanSlurs`, `checkCrossTie` (PAGE).
- → `constants-and-params.md`: every `Scale.Fraction` above; processing switches `articulations`, `tremolos`, `fingerings`, `pluckings`, `frets`, `drumNotation`.
- → `testing-and-regression.md`: all these steps are exercised only through full-sheet runs (no unit tests read here).

## Non-obvious gotchas

- ⭐ **The skeleton is of BINARY with staff lines**, then non-crossable inters are erased; slurs cross staff lines on purpose, so staff-line residue handling (`STAFF_ARC`, `purgeStaffLines`, `purgeAlongLines`) is essential.
- ⭐ **Slurs are chosen per clump by head-chord links**, not by grade alone; a slur with no chord to link (and not a legal orphan) never reaches the SIG.
- ⭐ `SlurInter` min grade is only **0.08** — slur quality is enforced by geometry impacts and links, not the grade floor.
- ⭐ Weak notes are *re-offered* to the symbol search as optional glyphs, which is why a bad head can both exist and be a part of a clef/flag candidate.
- ⭐ **`NumberInter` is always deleted in LINKS** (converted or not) — a missing mid-staff time/measure count is silent (§9).
- ⭐ `ResidualClefBuilder` can only recover **G/F clefs (normal/small)** and runs after `SigReducer.reduceLinks`, so it never gets contextual-grade vetting; its 0.35 grade floor was set from a real false positive (quarter rest as G clef at 0.084, `:486-499`).
- ⭐ `MeasureFiller` is idempotent-looking but `Measure.addInter` is called three times for the same inters across LINKS (check dedupe in `Measure` — UNCLEAR U6).
- ⛔ **Whole step swallows errors:** `SlursBuilder.buildSlurs` (`:258-260`) and `SegmentsBuilder.buildSegments` (`:174-176`) catch `Throwable` and only `warn`; CURVES then reports "done" with partial slurs/segments (same pattern as `GridBuilder`). (Hand-back #1)
- ⛔ `CurvesBuilder.extend` removes from `rookies` while iterating by index (`:576-611` `rookies.remove(rookie)` inside `for (int i…)`): the element after a removed one is skipped for pivot competition that pass. Possible missed pruning; unproven impact. (Hand-back #2)
- ⛔ `ArcRetriever.determineShape` horizontal-line branch is empty (`:227-229`) — dead code left from an unfinished check. (Hand-back #3, minor)
- ⛔ `CurvesBuilder` constants `lineBoxLength/In/DeltaIn/DeltaOut` + their `Parameters` fields are never read (`:1170-1184`, `:1258-1264`). (minor)
- ⛔ `LeggedIntersBuilder.legFilaments` has `if (system.getId() == 1) factory.dump("LeggedIntersBuilder factory")` (`:229-231`) — leftover debug executed for every leg lookup on system 1 (effect depends on `FilamentFactory.dump`, not read). (Hand-back #4)
- ⛔ `ClumpPruner` logger is created with `ClumpLinker.class` (`ClumpPruner.java:67`, inner class) — log lines carry the wrong logger name. (cosmetic)
- ⛔ `ClumpPruner.switchMirrorHead` `requireNonNull(mirror)` (`:232`) can throw if `isSpaceClear(leftMirror…)` is true with a null mirror (`:196-205` evaluates `isSpaceClear` on a possibly-null mirror first) — depends on `isSpaceClear` null handling (UNCLEAR U3).
- ⛔ `Curves.checkBreak` dereferences `view` (null in batch) when a break point is configured (`Curves.java:186`) — debug-only.
- ⛔ `ResidualClefBuilder.findClaimingInter` is O(glyphs × all inters of all systems) (`:439-450`, called per candidate glyph); on big sheets this is a latent performance sink in LINKS epilog. (Hand-back #5)
- ⛔ `ResidualClefBuilder` javadoc says it runs "for the same reason the accordion-registration residual recoveries there do" (`:113-117`), but `LinksStep.doEpilog` contains no such recoveries — stale comment or the accordion code lives elsewhere (UNCLEAR U5).
- ⛔ `SymbolsFilter` `processArea` weak-saving is commented out (`:416-424`) — weak area inters are never offered as optionals (documented TODO).
- ⛔ `SigReducer.AdapterForLinks.checkConsistencies` modifies state and relies on `deleted` set of the adapter (`ReductionAdapter.deleted`, `:2602`) — a *new adapter per `reduce` call* is required; `reduceLinks` does `new AdapterForLinks()` each time (OK today).

## UNCLEAR — needs verification

- **U1.** Whether the mid-staff two-glyph time-signature loss (§9) is real in practice: derived from `linkAndConvert :202` + `linkNumbers :231` + the only `TimeNumberInter.create` caller `HeaderTimeBuilder.java:609`. **Needs a run** on a score with a mid-staff 12/8 (or 3/4→6/8) change; also check whether `BasicTimeColumn` is reachable with `TimeNumberInter`s from any other path (`KeyInter.lookupCandidates`-style lookups were not read).
- **U2.** Exact `SlurInter` impact weights and `SlurInter.Impacts` formula (`sig\inter\SlurInter.java` constants) not read; only the call sites and `Grades.minInterGrade`.
- **U3.** `SlurInter.isSpaceClear` / `areTieCompatible` bodies not read (tie criteria, null-mirror behaviour).
- **U4.** `Page.connectOrphanSlurs` (orphan purge/merge across systems) not read.
- **U5.** Where (if anywhere) the "accordion-registration residual recoveries" mentioned in `ResidualClefBuilder` javadoc live; `ResidualBeamBuilder` (`sheet\beam`) not read.
- **U6.** `Measure.addInter` duplicate handling for repeated `MeasureFiller` runs.
- **U7.** Not read: `GlyphCluster.decompose` internals, `ShapeClassifier.evaluate` conditions (`CHECKED`), `PageCleaner.canHide`, `TupletsBuilder`, `KeyInter.lookupCandidates`, `BasicTimeColumn` (read in `steps-grid-headers.md` only), `TremoloInter.aggregate`, `MultipleRestInter`/`MeasureCountInter.lookupLinks`, `FermataInter.linkWith*`, `DynamicsInter.linkWithChord`, `OctaveShiftInter/WedgeInter.searchLinks`, `AlterInter.setLinks`, `RestInter.createValid`, `AbstractFlagInter.createValidAdded` validity rules, `KeyPointsBuilder`, `FilamentFactory.dump`.
- **U8.** Rest-chord creation is unconditional per rest — whether a rest later deleted in reduction leaves its `RestChordInter` orphaned (members removal cascade) was not traced.
- **U9.** Provenance beyond the four commits named in §0 (`git branch -r --contains`) is **not** claimed; run `git log -S`/`git blame` per item. `purgeStaffLines`'s null-staff guard (`:923-926`) and `ArcRetriever.isStaffArc` null-staff guard (`:285-288`) look like later fixes but were not checked.

---
*Authoring basis:* read in full — `omr\sheet\curve\` `Curves`, `CurvesStep`, `Skeleton`, `JunctionRetriever`, `ArcRetriever`, `ArcShape`, `CurvesBuilder`, `SlursBuilder`, `SegmentsBuilder`, `WedgesBuilder`, `EndingsBuilder`, `RehearsalsBuilder`, `ClumpPruner`, `CurveGap` (Horizontal part); `omr\sheet\symbol\` `SymbolsStep`, `LinksStep`, `SymbolsFilter`, `SymbolsBuilder`, `InterFactory`, `DotFactory`, `SymbolsLinker`, `InterCleaner`; `omr\sheet\clef\ResidualClefBuilder`; `omr\sheet\rhythm\MeasureFiller`; `omr\sig\BeamHeadCleaner`; `omr\sheet\note\ChordsBuilder.buildRestChords`. Read in the relevant part — `SlurLinker` (javadoc, defineAreaPair, lookup, lookupLinkPair, selectBestHead, canBeOrphan; constants not read), `LeggedIntersBuilder` (lookup methods, legFilaments), `ChordSplitter` (javadoc, getAllPartitions, getSubStems), `SlurInfo` (side models, getCurve), `GlyphSlurInfo`, `Curve.retrieveGlyph`, `NumberInter` (linkAndConvert, measureCount, preAdd, searchLinks), `SigReducer` (reduce, reduceLinks, AdapterForLinks/Foundations, checkAbnormals/Articulations/Augmentation*/DoubleAlters/MeasureCounts/Romans/SlurOnTuplet/TimeNumbers/TimeSignatures, analyzeFrozenInters, Constants), `SlurInter` (checkCrossTie, checkStaffTie), `Grades` (symbol/time/minInter/intrinsic), `AbstractInter.getMinGrade`. Git checks: `git log --follow` on `ResidualClefBuilder`; `git log -S` + `git branch -r --contains` for commits `ea53c6ee5`, `35614d3a6`, `56f1cf30d`, `ec3bb3476` (all on `origin/development`, `origin/reprise`, `upstream/development`). **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
