# Audiveris — Steps LOAD / BINARY / SCALE / GRID / HEADERS (builder algorithms)

> **What this file is.** Scope: the **builder algorithms** behind the first five pipeline steps — `LOAD` (image in), `BINARY` (binarization + vertical `RunTable`), `SCALE` (`ScaleBuilder`: interline / line thickness / beam height), `GRID` (`GridBuilder` → `LinesRetriever` + `ClustersRetriever` + `BarsRetriever` + `PeakGraph` + `StaffProjector` + `StaffLineCleaner`: staff lines, skew, staves, bar lines, systems, parts, pages) and `HEADERS` (`HeaderBuilder` → `ClefBuilder` / `KeyBuilder` / `TimeBuilder` family, plus the weak-clef epilog). How staves, bar lines, systems, parts, the skew and the staff header (clef + key + time) are detected. Step dispatch/lifecycle is in `architecture-and-pipeline.md` (§4 table); this file goes one level down. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified for everything cited with `path:line`; algorithm internals that were skimmed, not traced, are listed in the footer and in `## UNCLEAR`. Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`. ⚠️ **Package layout vs the architecture file:** the clef / key / time builders are **siblings** of `header\`, not sub-packages — `omr\sheet\clef\`, `omr\sheet\key\`, `omr\sheet\time\` (the architecture file's "`header` 4 (+`clef` 3, `key` 7, `time` 7)" counts them under `header`; on disk they are `sheet\clef`, `sheet\key`, `sheet\time`, and `header\` holds only `HeadersStep`, `HeaderBuilder`, `StaffHeader`).

## 0. 60-second orientation

- **Data flow:** `Picture GRAY` → (BINARY) **vertical `RunTable`** (`Picture.TableKey.BINARY`) → (SCALE) `Scale` → (GRID) hLag/vLag → filaments → clusters → `Staff`s → bar-line peaks → `SystemInfo`s/`Part`s/`Page`s → (`StaffLineCleaner`) **NO_STAFF** image → (HEADERS) per-staff `StaffHeader{clef,key,time}`.
- **Everything downstream of SCALE is scale-parametrized:** every builder has an inner `Constants` (`Scale.Fraction` = multiples of interline; `Scale.LineFraction` = of line thickness; `Scale.AreaFraction` = of interline²) and a `Parameters` class that converts them to pixels once (`new Parameters(scale)`).
- **GRID call order** (`omr\sheet\grid\GridStep.java:92-107`): `new GridBuilder(sheet).buildInfo()` → `new StaffLineCleaner(sheet).process()` → `book.updateScores(stub)`. `GridBuilder.buildInfo` (`GridBuilder.java:108-170`): `linesRetriever.createBothLags()` → `retrieveLines()` → `addShortSections()` → `barsRetriever.process()` → `linesRetriever.refineStarts()` → `linesRetriever.completeLines()`.
- **HEADERS call order** (`omr\sheet\header\HeaderBuilder.java:275-303`): `computeHeaderStarts` → `ClefBuilder.Column.retrieveClefs` → `KeyColumn.retrieveKeys` → `HeaderTimeColumn.retrieveTime` → `selectClefs` → `purgeBarlines` → `freezeHeaders`; then **epilog** `HeadersStep.doEpilog` (`header\HeadersStep.java:76-127`) recovers weak clefs sheet-wide.
- ⭐ **Order of the three header detectors matters:** each only searches to the right of the previous one's end (`staff.getClefStop()` → key; `staff.getHeaderStop()` → time).
- ⭐ **Time-sig is the last, most fragile header item** (§9): candidates come only from the classifier (`TIME_*` shapes) and are then filtered by a **whitelist of supported rationals** (`AbstractTimeInter.isSupported`, §9.3).

## 1. LOAD — `omr\step\LoadStep`

`LoadStep.doit` (`LoadStep.java:69-92`): `stub.loadGrayImage()` → null ⇒ `StepException("no.image.loaded")`; else pixel-count check `w*h > Constants.maxPixelCount` (**20 000 000**, `:111-114`; `0` = no check) ⇒ `Memory.gc()` + `stub.decideOnRemoval(msg,false)` (may throw `StepException`; see architecture §2 "Invalid sheets"); finally `sheet.setImage(image, true)` (marks LOAD done). Tab = `GRAY_TAB` (`:98`). Nothing else — no deskew, no rotation, no resolution handling happens here (resolution is judged in SCALE, §3).

## 2. BINARY — `omr\step\BinaryStep`

- `doit` (`BinaryStep.java:84-101`): `runBinarizationFilter(sheet)` → `picture.disposeSource(GRAY)` → unless switch `keepGrayImages`, `picture.discardImage(ImageKey.GRAY)` (GRAY is gone from disk after BINARY by default ⇒ re-binarizing needs a `resetToGray` from the original input).
- `runBinarizationFilter` (`:112-138`): `desc = stub.getBinarizationFilter()` → `desc.getFilter(gray).filteredImage()` → `new RunTableFactory(Orientation.VERTICAL).createTable(binary)` → `picture.setTable(TableKey.BINARY, table, true)`. **The BINARY product is a vertical `RunTable`**, black = foreground; the `ByteProcessor` `SourceKey.BINARY` is rebuilt from it on demand (`Picture.java:~660-680`).
- **Filters** (`omr\image\FilterKind.java:35-36`): `GLOBAL` (`GlobalDescriptor`, default threshold **140**, `GlobalDescriptor.java:198-201`) or `ADAPTIVE` (`AdaptiveDescriptor`, `meanCoeff` **0.7**, `stdDevCoeff` **0.9**, `AdaptiveDescriptor.java:265-271`). Default **kind is `ADAPTIVE`** (`FilterDescriptor.java:152`), a per-book/sheet `Param` overridable from the GUI or `-option`.
- `hasGray` (`:158`) is dead code. `printWatch` constant only.

## 3. SCALE — `omr\sheet\ScaleBuilder` (`ScaleStep.doit` `ScaleStep.java:61-67` = `new ScaleBuilder(sheet).retrieveScale()` → `sheet.setScale`)

**Idea:** histogram the **vertical run lengths** of the BINARY table. Staff-line thickness = the dominant *black-run* length; interline = the dominant *combo* length (black+white / white+black); beam height = next black peak(s).

### 3.1 `doRetrieveScale` (`ScaleBuilder.java:336-410`)

1. User overrides: `stub.getInterlineSpecification()` ⇒ `interlineKey` (`:340-344`). If a `Scale` already exists on the sheet (user-set) it is returned untouched (`:368-371`).
2. `HistoKeeper` (`:566`) with `maxBlack = h * 0.08`, `maxWhite = h * 0.25` (`:586-587`, constants `:549-551`). `buildBlacks()` (`:608`): histogram of every black run ≤ `maxBlack`. `buildCombos()` (`:638`): for each column, for each (B1, W, B2) with `W ≤ maxWhite`, adds **both** `B1+W` and `W+B2` (so counts are doubled — harmless).
3. `retrieveInterlinePeaks()` (`:749-798`): `comboFinder.findPeaks(1, area*minDerivativeRatio(0.025), minGainRatio(0.03))`. None ⇒ **`sheet.getStub().invalidate()` + `StepException("No regularly spaced lines found")`**. Peak 0 = `comboPeak` (most frequent = main interline). Other peaks are **filtered against it**: ratio `max/min > maxSecondRatio` (**1.9**; comment says 2.0 gave a false second peak in a merged grand staff) ⇒ dropped; `< minSecondRatio` (**1.2**) ⇒ **merged** into `comboPeak` (mean of mains, widened `min/max`); a survivor becomes `comboPeak2` (the **second interline population**).
4. `retrieveLinePeak()` (`:824-882`): `checkBlack()` first (`:682`, black ratio `< 0.001` ⇒ `decideOnRemoval`), then black peaks; none ⇒ invalidate + `StepException("No significant black lines found")`. Several peaks: keep those ≥ `minCountRatio` (0.4) of the best; sort by key; if the 2nd peak key ≤ `comboPeak.main * maxLineRatio(0.5)` ⇒ **double line peak, merged** (`new Range(p0.min, p1.main, p1.max)`), else p1 is a **beam key** (`beamKey = p1.main`).
5. `checkResolution()` (`:172-184`, only when no `interlineKey`): `interline < minInterline` (**11 px**) or `> maxInterline` (**100 px**) ⇒ `decideOnRemoval(...)`. ⚠️ A low-res scan (<11 px interline) is rejected here, not upscaled.
6. `InterlineScale(comboPeak)` + optional small `InterlineScale(comboPeak2)`; `LineScale(blackPeak)`; `computeBeamKeys(true)`.

### 3.2 `computeBeamKeys` (`:199-303`) — the beam-height logic

- Specified beam (`stub.getBeamSpecification()`) wins (`:202-211`).
- Range sized on the **sheet's own interline** (`interlineKey` else `comboPeak.main`, `:215`): `minHeight = max(blackPeak.max, 0.45·I)`, `maxHeight = min(I − blackPeak.min/2, 0.95·I)` (`beamMinFraction/beamMaxFraction`, `:514-520`). Quorum = `1%` of black area (`getBeamQuorum` `:708`, `beamMinCountRatio`).
- A `beamKey` already found in `retrieveLinePeak` wins. Else a **guess** `beamGuess = minHeight + 0.25·(max−min)` (`beamRangeRatio`) is formed and the first local maximum of the black histogram in `[min,max]` is accepted as `beamKey` when `quorumRatio ≥ 1.0` **or** `≥ beamSubQuorumRatio` (**0.8**, sparse-sheet allowance) **or** `|peak − guess| ≤ beamMaxDiff` (2 px) (`:272-277`).
- A **second beam key** (`beamKey2`) is accepted only if a second interline exists, `qRatio ≥ 1` and the beam-thickness ratio is within `maxBeamProportionDeviation` (0.25) of the staff-size ratio (`:279-297`) — the thicker beam is attached to the **larger** interline (`:391-398`).
- Result: `BeamScale(beamKey,false)` (measured) or `BeamScale(beamGuess,true)` (guessed, flag `true`) — downstream code can tell measured from guessed.
- 🔎 Git: the sub-quorum/proportion/`mainInterline` logic is in commit `483c23efc` "Correctly identify thicker beams", which `git branch -r --contains` shows on `upstream/development` **and** `origin/reprise`.

### 3.3 Product

`new Scale(interlineScale, lineScale, beamScale, smallInterlineScale, smallBeamScale)` (`:409`). The "second interline" (`Scale.getSmallInterlineScale/getSmallInterline`) drives the **two-pass cluster search** in GRID (§4.4) and the per-staff `setSmall()` flag.

## 4. GRID — staves, skew (`LinesRetriever` + `ClustersRetriever`)

### 4.1 Lags and runs — `LinesRetriever.createBothLags` (`LinesRetriever.java:579-612`)

`LagManager.dispatchRuns(BINARY, longVertTable)` (`lag\LagManager.java:155-172`) removes from a copy of BINARY every **vertical run ≥ `1 + round(maxFore · ledgerThickness)`** into `longVertTable` and rebuilds a **horizontal** table from what is left (short vertical runs ⇒ horizontal runs). Horizontal runs `< params.minRunLength` (**0.25 interline**) go to `shortHoriTable`; the long ones build **hLag**; long vertical runs build **vLag**. Short horizontal sections are added to hLag later (`addShortSections` `:194-201`, called after `retrieveLines`).

### 4.2 `retrieveLines` (`:1819-1886`) — the staff-line pipeline

1. `FilamentFactory<StaffFilament>(…, HORIZONTAL, StaffFilament.class).retrieveFilaments(hLag.getEntities())` — merges long horizontal sections into filaments (`omr\glyph\FilamentFactory`, not read).
2. `purgeCurvedFilaments` (`:1361`): drop filaments with `LineUtil.rotation(start,stop,mid) > maxFilamentRotation` (**0.1 rad**); if `< 5` filaments remain ⇒ `decideOnRemoval("too.few.staff.filaments")`.
3. **`retrieveGlobalSlope`** (`:1769-1791`): mean slope of the longest `topRatioForSlope` (10 %) filaments; `|mean| < minSlope (0.0002)` ⇒ **0**. `sheet.setSkew(new Skew(globalSlope, sheet))` (`:1843`). ⭐ **This is how the sheet skew is detected** — it is *only* the staff-line slope; there is no separate deskew step, and the picture is never rotated (everything downstream is "deskewed on the fly" via `Skew.deskewed(...)`).
4. `purgeSlopedFilaments` (`:1418`): filaments whose slope differs from the sheet slope by `> maxSlopeDiff` (**0.025**); short filaments (< 4 interlines) get a one-sided allowance.
5. `clustersRetriever = new ClustersRetriever(sheet, 1, filaments)` → `discardedFilaments = buildInfo()` (§4.3). If a **small interline** exists and filaments were discarded ⇒ **second pass** `new ClustersRetriever(sheet, 2, secondFilaments)` on the leftovers (`:1855-1864`).
6. `rescueSlopedFilaments` (`:1480-1531`): long (≥ 8 interlines) sloped filaments within `maxRescuedSlopeDiff` (0.05) + discarded ones get a 3rd cluster pass; kept only if **multi-line clusters using ≥ 1 rescued filament** (handles photographed/curled pages).
7. `buildStaves` (`:220-295`) then `extendStaves` (`:840`).

🔎 Git: `rescueSlopedFilaments` ← `848bc2434` "Rescue a staff whose lines are purged as sloped"; `extendStaff/extendStaves` ← `5e889e3b1` "Follow staff lines that bend away near a staff end" — both are on `upstream/development` and `origin/reprise`.

### 4.3 `ClustersRetriever` — filaments → line clusters (`ClustersRetriever.java`)

- **Comb sampling** (`retrieveCombs` `:1082-1148`): vertical samples every `samplingDx` (1 interline) across the picture; at each column, filaments crossing it are sorted by ordinate; consecutive pairs whose `dy ∈ [interline.min − 0.05I, interline.max + 0.05I]` form a **`FilamentComb`** (a run of regularly spaced filaments). A comb of the "popular size" (5; 6 or 4 with tablature switches; +1 with `oneLineStaves`) is a vote for a staff.
- `buildInfo` (`:291-337`): **line count per pass** — pass 1: `{6}` if switch `sixStringTablatures`, `{4}` if `fourStringTablatures`, else `{5}`, plus `{1}` if `oneLineStaves`; pass 2: always `{5}` (`:297-318`). `checkConsistency` only for pass 1 on multi-interline sheets.
- `retrieveClusters` (`:1030-1073`): `createClusters` → `expandClusters` → `mergeClusters` → `trimClusters` (too many lines) → `destroyNonDesiredClusters` → `mergeClusterPairs` (horizontal merge) → [`destroyInconsistentClusters`] → `expandClusters` → `discardNonClusteredFilaments` → one-line clusters (`retrieveOneLineClusters` `:1183-1247`; discards singles within `clusterYMargin` (2 I) of a standard cluster, i.e. ledgers/chunks) → `removeMergedFilaments`.
- Tunables (`:1391-1445`): `maxExpandDx` 2 I, `maxExpandDy` 0.175 I, `maxMergeDx` 6 I (10 I single), `maxMergeDy` 0.4 I, `minClusterLengthRatio` 0.2 (tablature 0.5), `maxClusterDiffLengthRatio` 0.5.
- `byLayout` comparator (`:144-156`): clusters with **no abscissa overlap** sort by `x` (side-by-side), otherwise by **deskewed ordinate** — this ordering defines `Staff` IDs (top→bottom, left→right).

### 4.4 `buildStaves` (`LinesRetriever.java:220-295`)

Union of `clustersRetriever` + `smallClustersRetriever` + `rescueClustersRetriever` clusters → `purgeClusters` (`:1242-1287`: width `< minStaffLength` 30 I; sloped 1-line clusters on a flat sheet `> maxOneLineSlope` 0.001; "almost empty" 1-line clusters `< 0.3 ×` max true length) → sort `byLayout` → `purgeOneLineClustersRightIndented` → for each cluster a **`Staff`** is created by line count: **5 ⇒ `Staff`, 1 ⇒ `OneLineStaff`, else ⇒ `Tablature`** (`:279-283`); `left/right` = **median** of line start/end abscissae (`:261-270`, comment: unreliable for 1-line); `staff.setSmall()` if its interline equals the small-pass interline; `staffManager.detectShortStaves()` (side-by-side short staves).

### 4.5 After bars — `refineStarts`, `completeLines` (`:1615`, `:509-567`)

`refineStarts` (called **after** `BarsRetriever.process`): for staves with **no left bar line**, `StaffProjector.refineLeftEnd()` (blank-region based, §5.5) extends the left end and re-includes the intersected hLag sections into each line (`:1615-1656`). `completeLines`: `defineEndPoints` (precise line end points from the now-known staff abscissae; `retrieveEndPoints` `:1674-1764` extrapolates close ends and otherwise fits a `StaffPattern` probe with ±jitter) → `includeDiscardedFilaments` → `fillHoles` → thick then thin "sticker" sections (`dispatchHorizontalSections` `:649`, `canIncludeSection` `:396`, `canIncludeFilament` `:307`: thickness ≤ line max, gap ≤ 0.25 line, extension ≤ 1.2 line) → `polishCurvatures` → `fillHoles` → `includeStickers` → optional `LinesInspector` (**off by default**, `purgeCrossingChunks=false` `:1951`) → `fillHoles`.

### 4.6 `StaffLineCleaner` (`StaffLineCleaner.java:87-113`)

Per staff `staff.simplifyLines(sheet)` (`Staff.java:2213-2226`: transient `StaffFilament`s → persistent **`StaffLine`** glyph-backed objects) and remove the original sections from hLag; then `LagManager.rebuildHLag()` (`lag\LagManager.java:270-285`: rebuild hLag from the **NO_STAFF table**); then `SystemManager.populateSystems()` (`sheet\SystemManager.java:666-695`: system/staff areas → dispatch hLag/vLag sections to systems → `checkIndentations` → `allocatePages` → `reportResults`). **NO_STAFF image** = BINARY with each staff-line glyph's runs **painted white** (`Picture.buildNoStaffBuffer`, `sheet\Picture.java:271-297`; a line with no glyph logs `staff.no.glyph.for.line` and is skipped); it is lazily built, cached in a `WeakReference` (`Picture.java:694`) and is the source for **every** HEADERS builder and most later steps.

## 5. GRID — bar lines, systems, parts (`PeakGraph`, `StaffProjector`, `BarsRetriever`)

`BarsRetriever.process` (`BarsRetriever.java:2011-2090`) is a fixed 22-stage sequence:

| # | Stage | What |
|---|---|---|
| 1 | `peakGraph.buildSystems()` | per-staff projection peaks → alignment/connection graph → **systems** (§5.2) |
| 2 | `buildColumns` | within each system, group aligned peaks into `BarColumn`s |
| 3 | `detectStartColumns` (`:1248`) | choose the system's **start column** (right-most fully-connected column of the first group) |
| 4 | `purgePartialColumns`, `purgeTooLeft` (`:2407`) | drop columns/peaks left of start (gap `> maxBraceBarGap` 2 I) |
| 5 | `detectBracePortions`, `buildBraces`, `purgeLeftOfBraces` | brace recognition at staff starts (filament curvature, `maxBraceCurvature` 25 I) |
| 6 | `verifyLinesRoot` | lines must not start before first bar/bracket peak |
| 7 | `detectBracketEnds`, `detectBracketMiddles` | brackets (serif ROI 2×2 I) |
| 8 | `purgeLeftPeaks`, `purgeUnalignedBars` (`:2452`), `purgeExtendingPeaks` | on multi-staff systems, isolated (edge-less) peaks removed |
| 9 | `refineRightEnds` | `StaffProjector.refineRightEnd` per staff |
| 10 | `purgeCClefs` (`:2117`) | remove C-clef pairs mistaken for bars |
| 11 | `partitionWidths` | THIN vs THICK (`minThinThickDelta` 0.2 I) |
| 12 | `createInters` (`:799`) | `BarlineInter`/`BracketInter` per peak (glyph = peak filament) |
| 13 | `createConnectionInters`, `groupBarlines` | `BarConnectionInter`, `BarGroupRelation` (double bars: gap `≤ maxDoubleBarGap` 0.75 I, `groupBarPeaks` `:1725`) |
| 14 | `recordBars` | `staff.setBarlines(...)` |
| 15 | `createGroups` (`:642`) | `PartGroup`s: bracket / square / brace by peak shape and connection |
| 16 | `createParts` (`:943`) | `Part`s (below) |
| 17 | `contextualize` | contextual grades |

### 5.1 `StaffProjector` — one per staff (`StaffProjector.java`)

`process()` (`:1242-1260`): `computeProjection` → `computeLineThresholds` → `findAllBlanks` → `selectEndingBlanks` → `findPeaks`.
- **Projection** (`:429-477`): for each `x` in `[leftEnd−15I, rightEnd+15I]`, count black pixels **between first and last staff line** (`firstLine.yAt(x)` … `lastLine.yAt(x)−1`) in the **BINARY** source (staff lines *included* — lines contribute a constant baseline). One-line staves synthesize first/last line from `BarlineHeight` (`:434-439`, `getBarlineHeight` `:487`). `derivativeThreshold = 0.3 ×` mean of the top 5 absolute derivatives (`:463-475`; comment: 0.4 "too restrictive").
- **Thresholds** (`:390-412`): `blankThreshold = floor(0.5 · Σ line thickness)` (no-line regions), `linesThreshold = round(Σ thickness)`, `chunkThreshold = (n−1)·fore + 1.2 I`. Bar threshold `barThreshold = 2.5 I` of cumulated pixels (`:1711`).
- **Peaks** (`findPeaks` `:843-872`, `findPeaksInRange` `:889-956`): x-runs where projection `≥ barThreshold` are refined by `refinePeakSide` (`:1327-1387`) — side = extremum of the first derivative within `barRefineDx` (0.25 I), accepted if `|der| ≥ minDerivative`, with an **attached-chunk check** (`getChunk`) that discounts stems/heads (`chunkImpact`). `useOneLineHalfMode` (half-height first bar of a one-line staff).
- **Blanks / staff ends:** `Blank` = x-range where projection `< blankThreshold` (no staff line); wide blanks (≥ 2 I) limit the peak search range; `refineLeftEnd` (`:1401`) = stop right after the blank before the lines (staves with no left bar); `refineRightEnd` (`:1437-1491`) = last peak if beyond the lines end ⇒ staff end at peak (else at the blank); `checkLinesRoot` (`:320-350`) = if line "roots" precede the first peak by `> maxLeftExtremum` (1 I) the first peak is **not** a start bar (e.g. C-clef) and the staff left is set by the blank.
- `processMultiRestSide` (`:1273`) is reused by `MultipleRestsBuilder` (BEAMS) for multi-measure-rest serifs.

### 5.2 `PeakGraph.buildSystems` (`PeakGraph.java:272-321`)

`findBarPeaks` (`:812-833`; one-line staves with ≤ 1 peak are **removed**, `staffManager.removeStaff` renumbers IDs) → `buildBarSticks` (`:231`: a core `Filament` per peak via `BarFilamentBuilder`; peaks with none are removed; bracket lookup extension 2 I) → `detectCurvedPeaks` (brace portions/garbage, mean radius < `minBarCurvature` 10 I) → `findAllAlignments` (peaks in consecutive staves: **`checkAlignment` `:337-381`** — slope vs `−skew` within `maxAlignmentSlope` 0.06, width delta ≤ 0.6 I → `BarAlignment`) → `findConnections` (**`checkConnection` `:419-465`**: a vertical core between the two peaks, `gap ≤ 1.0 I`, `whiteRatio ≤ 0.25` ("Was 2.0 / 0.35" in comments) → `BarConnection` **replaces** the alignment edge) → `splitMergedGroups` (`:1282`, thick merged peaks split) → `purgeAlignments` (`:1197`: a peak keeps ≤ 1 in-edge and ≤ 1 out-edge; connections beat alignments, then best quality) → `createSystems(getSystemTops())` → `purgeCrossAlignments`.
- ⭐ **System detection = connected staves.** `getSystemTops` (`:1023-1080`): walking connections (ordered by top staff, then x), staff `bottom` inherits staff `top`'s system top; **first connection between two staves is ignored if it lies `> maxFirstConnectionXOffset` (2 I) right of the lower staff's left end** unless … (it is not that staff's last peak and the staves are right-connected, `areRightConnected`) (`:1043-1058`). Then `createSystems` (`:622-646`) makes a `SystemInfo` per distinct top. **No connection ⇒ every staff is its own system.**
- Zero systems ⇒ `sheet.getStub().invalidate()` + `StepException("No system found")` (`:307-311`).
- Systems are *not* split by whitespace gaps or by a recognised "system break" — only by lack of bar-line connection.

### 5.3 Start column & staff left end (`BarsRetriever.detectStartColumns`, `:1248-1357`)

Per system: walk **full** columns left→right; the gap to the previous must be `≤ maxBraceBarGap` (2 I) for the 2nd column, else `≤ maxDoubleBarGap` (0.75 I); the **last fully-connected** one is `startColumn`; the whole group is flagged `setStaffEnd(LEFT)` and each staff's left abscissa is set to the **first bar's `getStop()`** (`:1348-1352`). Guards: group's first bar must be within `maxLinesLeftToStartBar` (0.15 I) of the lines' left end (else the staff counts as "inside"; if ≥ half the staves are "inside" ⇒ **no start column**, `:1329-1334`), and `hasStandardBlank` (no big blank before the bar). No start column on a multi-staff system ⇒ `WARN "No startColumn found"`.

### 5.4 Groups and Parts (`createGroups` `:642-787`, `createParts` `:943-1002`, `createPart` `:869-919`)

- Peaks **left of the start peak** define groups by level: `isBracket` ⇒ bracket group (start at top-end, continue, stop at bottom-end); non-bracket with connection below but not above ⇒ **square** group start; a leading **brace peak** (`projector.getBracePeak()`) ⇒ brace group.
- **Parts:** by default **each staff = one Part**. Exception: a **"true" brace group** (`isTrueBraceGroup` `:1817`: braced staves ≤ 2 and bar-connected, `connectionMandatory`=true) ⇒ its staves share one Part; those groups are then removed from `system.getPartGroups()`. Constants: `forceSinglePart` (default **false**: force a 2-staff system without brace into one Part), `forceSeparateParts` (false). `createPart` has a "dirty hack" guard (`:878-889`) against creating a Part twice for the same staff (returns **null** ⇒ callers ignore it). A 2-staff Part whose **gutter** < `minSeparateStaffGutter` (2.5 I) is flagged **`part.setMerged(true)`** (an 11-line grand staff drawn as 2 staves, `:900-916`).
- Then `GridStep` ⇒ `book.updateScores`; `SystemManager.populateSystems` ⇒ `allocatePages` (new Page when a system is **indented**, `checkIndentation` `SystemManager.java:192-217`: left `x` (deskewed) ≥ `minIndentation` right of a vertical neighbor, **only if switch `indentations` is on**; side-by-side systems: only the left-most one).

### 5.5 `Staff` end abscissae (what HEADERS consumes)

`Staff.getAbscissa(LEFT/RIGHT)` — set by `BarsRetriever` (start column / `refineRightEnd`), refined by `refineStarts`. `StaffHeader.start` (§6) is derived from these.

## 6. HEADERS — `HeadersStep` / `HeaderBuilder` (`omr\sheet\header\`)

`HeadersStep extends AbstractSystemStep<Void>` (`HeadersStep.java:48`): `doSystem` = `new HeaderBuilder(system).processHeader()` (`:133-138`); `doEpilog` = weak-clef recovery (§7.3). Per-system, so parallel-capable (architecture §3.2).

`HeaderBuilder.processHeader` (`HeaderBuilder.java:275-303`):
1. **`computeHeaderStarts`** (`:141-187`) per non-tablature staff: if **no left barline** ⇒ `new StaffHeader(staff.getAbscissa(LEFT))` and a **dummy `BarlineInter` (`Shape.DUMMY_BARLINE`)** is added at the lines' left end; else follow `BarGroupRelation` edges from the left bar to the **right-most bar of the starting group**, `start = lastBar.getCenterRight().x + 1`.
2. `clefColumn.retrieveClefs()` → `setSystemClefStop(offset)`; `keyColumn.retrieveKeys(maxHeaderWidth)` → `setSystemKeyStop`; `timeColumn.retrieveTime()` → `setSystemTimeStop`. Each `setSystem*Stop(off)` (`:339-388`, identical triplicate) sets `header.stop = header.start + off` on **all** staves when `off > 0` (the header is the same width across the system). `maxHeaderWidth` = **15 I** (`:398-400`).
3. `clefColumn.selectClefs()`, `purgeBarlines` (`:311-331`: delete any barline whose center is within `(start, stop)` and is not a LEFT staff end), `freezeHeaders` (`:195-208`: `StaffHeader.freeze()` + left barline `freeze()` — frozen inters are protected from later reduction/deletion).

`StaffHeader` (`header\StaffHeader.java`): persistent `start`, `stop`, `clef`, `key`, `time` (`@XmlIDREF`); transient `clefRange/keyRange/timeRange` (`Range{browseStart, browseStop, start?, stop?}`); `getActualStop` (from time/key/clef bounds).

## 7. Clef — `omr\sheet\clef\ClefBuilder`

### 7.1 Search (`findClefs` `:196-226`, `getBestMap` `:301-329`, `getOuterRect` `:363-398`)

- **Browse range** = `[headerStart, headerStart + maxClefEnd 4.5 I]` (`setBrowseStart` `:583-587`; **uses the sheet's large interline**, `Parameters` `:848-855`). **Outer ROI** vertically spans `aboveStaff` 3.0 I … `belowStaff` 3.25 I but **clipped at the mid-gutter with a neighbouring staff** (`:374-391`). **Inner ROI** = outer shrunk (`xCoreMargin` 0.2 I, `yCoreMargin` 0.5 I).
- Parts come from the **NO_STAFF** pixels of the ROI via `RunTableFactory(VERTICAL)` + `GlyphFactory.buildGlyphs` (`getParts` `:409-429`), pruned by weight (`minPartWeight` 0.01 I²) and — first pass — by intersection with the inner ROI; **at most 8 parts** (`maxPartCount`, heaviest kept) because the combination cost is exponential (`purgeParts` `:471-487`).
- `GlyphCluster.decompose()` tries part combinations (graph-connected within `maxPartGap` 0.75 I); `ClefAdapter.evaluateGlyph` (`:620-653`) runs `ShapeClassifier.evaluate(glyph, staff.getSpecificInterline(), rank ≤ 3, minGrade = Grades.clefMinGrade/intrinsicRatio)`; allowed shapes **`F_CLEF, G_CLEF, G_CLEF_8VA, G_CLEF_8VB, C_CLEF, PERCUSSION_CLEF`** (`HEADER_CLEF_SHAPES` `:112-118`; **only `PERCUSSION_CLEF` on a drum / one-line staff**, `:639`). One best `ClefInter` **per `ClefKind`** (`ClefInter.kindOf(center, shape, staff)` derives kind incl. which line a C/F clef sits on).
- 1st pass = outer+inner; if empty, **2nd pass inner only**. If a user-inserted `ClefInter` lies in the outer rect it is used as-is (`:203-209`).
- `purgeClefs` (`:434-459`): if the best clef's grade beats a lower clef's grade **boosted by the maximum possible key contribution** (`ClefKeyRelation.maxContributionForClef`), the lower ones are dropped (no key can rescue them).
- **Register only if `bestGrade ≥ minRegisteredGrade`** (**0.65**, `:223, :802-804`). Rationale in the comment: the header is erased before symbol reading, so a "clef" mis-found on the first note column would delete that music.
- `registerClefs` (`:497-540`): inter bounds forced to the **font-symbol theoretical bounds** translated by the glyph/symbol **centroid dx** (compensates unerased staff-line stubs, `:517-525`); best clef ⇒ `staff.setClefStop(end)`; `sig.insertExclusions(clefList, OVERLAP)` (competing kinds exclude each other until `selectClef`).
- `selectClef` (`:548-573`): competing clefs (`staff.getCompetingClefs(range.getStop())`) ranked by **contextual grade** (which now includes key support relations) ⇒ best is `staff.getHeader().clef`; the rest are `remove()`d.
- Column (`:676-743`): per non-tablature staff a `ClefBuilder`; `maxClefOffset` = max `(clefStop − headerStart)`; **a staff with no clef logs `WARN "Staff#N no recognized header clef."`** (`:724`) unless one-line.

### 7.2 Constants quick table (`:752-805`)

`maxClefEnd` 4.5 I · `aboveStaff` 3.0 I · `belowStaff` 3.25 I · `beltMargin` 0.15 I · `maxPartCount` 8 · `minPartWeight` 0.01 I² · `maxPartGap` 0.75 I · `maxGlyphHeight` 9.0 I · `minGlyphWeight` 1.0 I² · `maxEvalRank` 3 · `minRegisteredGrade` 0.65. Classifier floor `Grades.clefMinGrade` = **0.03** (`omr\glyph\Grades.java:157-159`).

### 7.3 Weak-clef cross-system recovery (`HeadersStep.doEpilog` `:76-127` + `ClefBuilder.findWeakClef` `:243-270`)

After **all** systems finished `doSystem`:
1. Build `kinds[staffCount][staffRank] → Set<ClefKind>` from every system's **registered** header clefs (`:81-95`). A staff is matched **by its rank among the staves of systems with the same number of staves**.
2. For each staff whose `header != null && header.clef == null` (non-tablature, non-one-line) and whose `(staffCount, rank)` has known kinds: `new ClefBuilder(staff)` with `setBrowseStart(staff.getHeaderStart())` → `findWeakClef(known)` (re-runs the two-pass search, takes the **single best-graded candidate**, **accepts it only if its kind ∈ `known`**, ignoring `minRegisteredGrade`) → `registerClefs` + `selectClef` → `clef.freeze()` + INFO `"Staff#N weak header clef … kept, as on other systems"`.
3. Design intent (Javadoc `:231-241`): a treble clef with an octave mark beside a part name can grade low; a staff that prints no clef shows none clearly anywhere, so it gets none. Only the best candidate is considered so a *clef change* is not forced back to the other systems' clef.
- 🔎 Git: this is the upstream PR #1110 path (`f04b34d51`, per `architecture-and-pipeline.md` U8); `minRegisteredGrade` ← `3652aec1b` "Keep a header clef only when it really is one" — on `upstream/development` and `origin/reprise`.
- ⛔ **Limitation:** the epilog runs **after** key/time were already retrieved with `header.stop` computed from the *absent* clef; `registerClefs` updates `staff.setClefStop`, but `HeaderBuilder.setSystem*Stop` is not re-run, so `header.stop`/key area may be mis-positioned relative to the recovered clef (see UNCLEAR U3).

## 8. Key — `omr\sheet\key\` (`KeyColumn` ⇒ `KeyBuilder` ⇒ `ShapeBuilder`, `KeyExtractor`, `KeyRoi`, `KeySlice`, `KeyPeak`)

### 8.1 System level — `KeyColumn.retrieveKeys` (`KeyColumn.java:407-461`)

One `KeyBuilder` per non-tablature staff, `measureStart = staff.getHeaderStart()`, `browseStart = clefStop+1` (else `headerStop+1`) — comment: clefStop "not very reliable". Each builder `process()`es **in isolation**, then if `system.isMultiStaff()`: **`checkSystemSlices`** (`:147-210`) ⇒ failure destroys **all** keys in the system and returns 0 ("no key in system"). Else `finalizeKey()` per builder; returns the max `keyStop − measureStart`.
- **Assumptions** (Javadoc `:50-67`): key slices are x-aligned across staves; sharp- and flat-keys may mix in a system but **not** within a part; item count may vary across staves but not within a part.
- `getGlobalOffsets` (`:291-365`): collects each staff's slice start offsets, runs **EM clustering** (`Clustering.EM`, Gaussians seeded with the per-index means, σ=1.0) ⇒ theoretical offset per slice index. `getGlobalIndex(offset)` maps a slice to the nearest theoretical index within `maxSliceDist` (0.5 I).
- **Part replication** (`:162-203`): for each multi-staff Part the **best** `KeyInter` (by `getBestGrade()`) is replicated to the other staves (`KeyBuilder.checkReplicate`); results `OK/NO_CLEF/NO_REPLICATE/SHRINK/DESTROY` — `SHRINK` drops the last global offset and retries; `DESTROY` aborts the whole column.

### 8.2 Staff level — `KeyBuilder` (one per staff, two `ShapeBuilder`s: SHARP and FLAT)

Constructor (`KeyBuilder.java:211-238`): `browseStop = staff.getBrowseStop(browseStart, measureStart + globalWidth)` (stops **before the first "good" bar line that has a `BarConnectionRelation`**, `Staff.java:789-819`); `browseRect` = from first line to last line of staff, **−2 I above, +1 I below** (`getBrowseRect` `:457-473`; "embraces any key under any clef"); `projection = extractor.getProjection(...)` (NO_STAFF pixels); `HiLoPeakFinder("Key", projection, …)`.

`process()` (`:603-616`): `retrieveHiLoPeaks` (`:621-633`: `findPeaks(maxSpaceCumul+1, minPeakDerivative 0.35 I, minGainRatio 0.2)`) → each `ShapeBuilder.process(hiloPeaks)` → `selectBestClef`.

`ShapeBuilder.process` (`:2169-2224`), per hypothesis (sharp, flat):
1. `browseArea` — walk x across the browse range; **spaces** (`cumul ≤ maxSpaceCumul` 0.4 I) end the key area (a first space `> maxFirstSpaceWidth` 2.1 I ⇒ **no key**; inner space `> maxInnerSpace` 0.7 I ends it); each hilo peak → `createPeak` (`:1780-1837`): peak must have `height ≤ maxPeakCumul` (**4.25 I**), `width ≤ maxPeakWidth` (**0.45 I**), be **stem-like** (`isStemLike` `:2120`: `extractor.hasStem(rect, coreStemLength 2.0 I, minBlackRatio 0.75)`), dx from previous ≤ `maxPeakDx` (1.5 I), first-peak offset from `browseStart` ≤ `maxFirstPeakOffset` (2.3 I). A violation `shrinkStop`s the range (end of key).
2. `refineAreaStart`, `mergePeaks` (peaks ≤ 1 px apart), `purgeLightPeaks` (peaks lighter than `peakAreaQuorum` 0.5 × mean and with a close neighbor).
3. **`inferSignature`** (`:2028-2106`): mean *short* inter-peak interval `< minFlatDelta` (0.45 I) ⇒ only valid as SHARP; `> maxSharpDelta` (0.7 I) ⇒ only as FLAT; else decided by **heading** (`firstPeak.min − range.start > maxFlatHeading` 0.2 I ⇒ sharp only). Sharps need an **even** peak count (odd ⇒ last peak discarded — "TODO: why the last?" `:2076`), `peakCount/2 ≤ 7`; flats `peakCount ≤ 7`. A single peak ⇒ flat (if heading ok).
4. `refineSignature` (`:2359-2394`: trailing-length checks `minFlatTrail` 0.7 I / `minSharpTrail` 0.2 I; `|sig| > 2` ⇒ `checkPeakDeltas` regular spacing), `computeStarts` (`:1684-1722`; sharps: one slice per 2 peaks, flats: one per peak), `allocateSlices`.
5. `extractor.retrieveComponents` (`KeyExtractor.java:491-527`): `retrieveCandidates` (`:438-478`) = connected-component graph of NO_STAFF parts in the key area → `GlyphCluster.decompose` with `MultipleAdapter` evaluating each compound glyph with the classifier at **`sheet.getInterline()`** and `Grades.keyAlterMinGrade1` (0.1) restricted to the hypothesis shape; best candidate per slice (by `roi.sliceOf(centroid.x)`) ⇒ `KeyAlterInter`. Leftover **empty slices** get forced slice-only extraction (`extractEmptySlices`, phase-2 grade `keyAlterMinGrade2` 0.01).
6. `checkWithClefs` (`:1494`): alter pitches vs the pitch sequences of each competing clef (only **sharp-in-tenor-clef** differs, Javadoc `:88-89`); no compatible clef ⇒ `destroy()` this hypothesis; compatible ⇒ clef/key support relations are inserted and contextual grades decide the clef. A 1-item key additionally needs `checkTrailingSpace` (`:1446`; ≥ `minTrailingSpace` 0.25 I of near-empty space — to separate a lone flat/sharp from an accidental glued to a note).
7. `getBestKeyInter` picks the better of sharp/flat by `KeyInter.getBestGrade()`; `finalizeKey` (`:403-414`): `adjustPitches`, `ShapeBuilder.finalizeKey` (assign `staff.getHeader().key`, `staff.setKeyStop`), destroy the other hypothesis.
- Grade floors: `Grades.keySigMinGrade` 0.01, `keyAlterMinGrade1` 0.1, `keyAlterMinGrade2` 0.01 (`Grades.java:149-167`).

## 9. Time signature — `omr\sheet\time\` (⚠️ known Reprise pain point: 12/8 two-numeral sigs)

### 9.1 Class model

`TimeBuilder` (abstract; per staff) ⇐ `HeaderTimeBuilder` (header, **the only time code HEADERS runs**) / `BasicTimeBuilder` (outside header; created by `BasicTimeColumn` from `InterFactory.lateChecks`, `omr\sheet\symbol\InterFactory.java:746-747` — LINKS-era, **not** HEADERS). `TimeColumn` (abstract; per system) ⇐ `HeaderTimeColumn` / `BasicTimeColumn`. Lists on each builder: **`wholes`** (a single glyph: `COMMON_TIME`, `CUT_TIME`, or a predefined combo like `TIME_SIX_EIGHT`), **`nums`** (top half), **`dens`** (bottom half) (`TimeBuilder.java:101-108`).

### 9.2 Header detection flow (`HeaderTimeColumn` ⇒ `TimeColumn.retrieveTime` `TimeColumn.java:349-382`)

1. One `HeaderTimeBuilder` per non-tablature staff; **browse start = `staff.getHeaderStop()`** (`HeaderTimeColumn.java:92-97`, i.e. just right of clef+key).
2. `HeaderTimeBuilder` constructor (`:116-135`): `range.browseStart`; `roi = sheet.clamp(getRoi())`; `projection = getProjection()` (NO_STAFF pixel count per x within the ROI).
3. **ROI** (`getRoi` `:359-368`): `x ∈ [start, staff.getBrowseStop(start, start + roiWidth 4.0 I − 1)]` (stops before the first good, connected barline); `y` from first-line to last-line ordinates. ⛔ `bottom = Math.max(staff.getLastLine().yAt(stop), staff.getLastLine().yAt(stop))` (`:364`) — **the same expression twice** (the first should almost certainly be `yAt(start)`); harmless on a flat sheet, off by the skew drop on a skewed one.
4. **`browseProjection`** (`:176-204`): spaces = x-runs where cumul `≤ maxSpaceCumul` (0.4 I); needs **≥ 2 spaces**; the first space must end within `maxFirstSpaceWidth` (**2.5 I**) of the ROI start (comment: too small ⇒ whole time-sig missed); `range.start = first.stop`, `range.stop = last space .start`. No range ⇒ no candidates.
5. `findCandidates` (`:272-282`): only if `range.hasStart() && range.getWidth() ≥ minTimeWidth` (1.0 I): `processWhole()`, `processHalf(NUM)`, `processHalf(DEN)`.
   - `processWhole` (`:495-525`): rect = full ROI height (minus `yMargin` 0.10 I); parts from NO_STAFF (`getParts` `:292`: glyphs ≥ `minPartWeight` 0.01 I²); `GlyphCluster(WholeAdapter).decompose()`.
   - `processHalf` (`:450-486`): **NUM rect = top half** of the ROI, **DEN rect = bottom half** (`top = roi.y + (half==NUM ? 0 : roi.height − roi.height/2)`, height `roi.height/2`); `HalfAdapter`.
   - Adapters (`:569-624`, `:702-755`): `ShapeClassifier.evaluate(glyph, staff.getSpecificInterline(), maxEvalRank 3, Grades.timeMinGrade/intrinsicRatio)` (`timeMinGrade` **0.1**). Allowed: whole ⇒ `ShapeSet.WholeTimes`; half ⇒ `ShapeSet.PartialTimes`. `bestMap` keyed by **Shape** — **one best candidate per shape** per kind. WholeAdapter **`break`s at the first non-whole shape in the ranked evals** (`:742-746`). Cluster size limits: `isTooLarge` ⇒ width `> maxTimeWidth` (**2.0 I**) (`:688`); `isTooLight` whole `< 1.0 I²`, half `< 0.75 I²`; part gap `maxPartGap` 1.0 I.
   - Half inters via `TimeNumberInter.create(glyph, shape, grade, staff)` (`TimeNumberInter.java:142-165`): **side from the centroid pitch** (`pitch < 0` ⇒ TOP else BOTTOM); rejected unless `1.0 ≤ |pitch| ≤ max` (`isPitchValid` `:173-179`, constants `:189-195`).
6. `filterCandidates` (`TimeBuilder.java:237-293`): every (num, den) pair with `|dx between centers| ≤ maxHalvesDx` (1.0 I) is tested with `AbstractTimeInter.isSupported(new TimeRational(top, bottom))` — **supported ⇒ `TimeTopBottomRelation` support edge; unsupported ⇒ `Exclusion(INCOMPATIBLE)`**. Any half with no `TimeTopBottomRelation` partner is **deleted**. Then contextual grades, then `settleConflicts` (`:338-373`): any overlapping non-ensemble inter with grade `≤` the time candidate is removed; otherwise **the time candidate is removed** (header veto rule `canVeto`, below). Success only if `wholes` or `nums` non-empty.
7. `TimeColumn.checkConsistency` (`:125-199`): `getValueVectors` (`:272-327`) builds, for each `TimeValue`, one candidate **per staff** (wholes by value; num/den pairs materialized as `TimePairInter.createAdded(num, den)`); a value survives **only if present in every non-tablature staff of the system**; grade = **mean of staff grades** (comment "TODO: use contextual?"); the best value wins; each staff gets `createTimeSig(bestVector[staff])` and `discardOthers()`. Fails ⇒ `-1` ⇒ no time sig for the system. Then `discardNeighbors` (`:210-243`).
8. `HeaderTimeBuilder.createTimeSig` (`:255-266`): `staff.setTimeStop(end)` and `staff.getHeader().time = inter`. `HeaderTimeColumn.retrieveTime` returns max `(timeStop − headerStart)`.
- `canVeto` (`:242-249`, **"Copied from PR #1013 of manolo"**): a **barline never vetoes** a header time candidate in a **non-indented** system (a vertical stroke picked up over a time sig would otherwise outgrade and delete it before `HeaderBuilder.purgeBarlines` runs); in an *indented* system a barline vetoes only if it is **grouped** (`BarGroupRelation`).

### 9.3 The supported-rational whitelist — **the main structural limitation**

`AbstractTimeInter.defaultTimes` (`AbstractTimeInter.java:79-93`): **2/2, 3/2, 2/4, 3/4, 4/4, 5/4, 6/4, 3/8, 6/8, 9/8, 12/8** only. Optional extras from constant `AbstractTimeInter.Constants.optionalTimes` (default **`"6/4, 7/8"`**, `:474-476`; overridable `-constant`). `isSupported` (`:392-395`) = `defaultTimes ∪ optionalTimes`. **Anything else is excluded as `INCOMPATIBLE`** — e.g. 1/4, 4/2, 4/8, 5/8, 2/8, and **every x/16** (`TIME_SIXTEEN` exists as a half shape but no `/16` rational is whitelisted). `7/4` is **commented out** (`:88`). Whole-glyph shapes exist for 4/4, 2/2, 2/4, 3/4, 5/4, 6/4, 3/8, 6/8, **12/8** plus `COMMON_TIME`/`CUT_TIME` (`ShapeSet.WholeTimes` `:113-124`); **9/8 and 3/2 have no whole shape**, so they can only come from a **num + den pair**. `PartialTimes` (`ShapeSet.java:78-88`) = `TIME_TWO..TIME_NINE`, **`TIME_TWELVE`**, `TIME_SIXTEEN` (**no `TIME_ONE`**, no 10/11/…).

### 9.4 How 12/8 can be produced and where it can break (observations, not fixes)

12/8 reaches the staff header by either (a) **whole** `TIME_TWELVE_EIGHT` (glyph = both numerals; cluster width ≤ 2.0 I) or (b) **pair** `TIME_TWELVE` (NUM) + `TIME_EIGHT` (DEN) → `TimeRational(12,8)` which *is* whitelisted. Failure points, in pipeline order:
1. **Browse start too far right/left** — time search starts at `staff.getHeaderStop()`; if the key search over-ran (a `1`-stroke taken as a flat peak, see U1) or the clef stop is wrong, the first-space test (`maxFirstSpaceWidth` 2.5 I) can fail ⇒ **no range ⇒ no candidates at all**.
2. **`browseProjection` needs two spaces** (before and after) — a time sig **glued** to the first measure's notes, or with no clear gap before the first note, leaves one space ⇒ aborted (`:181-185`).
3. **Two-digit numeral = two glyph parts** ("1" + "2"); they only become `TIME_TWELVE` if `GlyphCluster` combines them within `maxPartGap` (1.0 I) **and** the compound's width is `≤ maxTimeWidth` (2.0 I) **and** weight `≥ minHalfTimeWeight` (0.75 I²) **and** the classifier ranks `TIME_TWELVE` in its **top 3** above `timeMinGrade` 0.1. Because `PartialTimes` has **no `TIME_ONE`**, a lone "1" part is never a valid half candidate itself (fine) but also no fallback exists if the compound is misclassified (e.g. as `TIME_SEVEN`/`TIME_TWO`).
4. **Half split line:** halves are searched in the **top and bottom halves of the ROI split at the staff's middle**, and the side is assigned from the **glyph centroid pitch** (`TimeNumberInter.create`). A numeral taller than half the staff, or the "12" and "8" vertically displaced (large/odd fonts), can fall in the wrong half or fail `isPitchValid`.
5. **Alignment:** `|dx(num center − den center)| ≤ 1.0 I` (`maxHalvesDx`). A wide "12" over a narrow "8" is fine only if centered; mis-centering (italic/handwritten) ⇒ no `TimeTopBottomRelation` ⇒ **both halves deleted** (`:265-273`).
6. **`bestMap` is per-shape:** if both a `TIME_TWELVE` and e.g. a `TIME_TWO` hypothesis exist for the top half, both stay as separate `nums`; `getValueVectors` then builds all num×den combinations and picks by mean grade — a low-grade `TIME_TWELVE` can lose to a spurious supported value (e.g. 2/8? no — unsupported; but 6/8 or 3/8 are supported).
7. **System consistency:** the chosen value must exist in **every** staff of the system (`checkConsistency`); if one staff's time sig is missed (grade floor/ROI/overlap) the whole system gets **no time sig**, and the staff-level `settleConflicts` also deletes the time candidate if any overlapping inter grades higher.
8. **Interline:** header builders use the staff-specific interline for classifier scale but `Parameters` mixes sheet-large (`roiWidth`, `maxFirstSpaceWidth`, `maxInnerSpace`) and staff-specific values (`TimeBuilder.java:498-518`); on mixed-size sheets small staves use large-staff ROI widths.

Details (1)–(8) are code-derived; **which of them actually fires on the user's 12/8 scores has not been run** — see UNCLEAR U1/U2.

## Cross-subsystem dependencies

- → `steps-stems-beams-heads-ledgers.md`: consumes `Staff` lines, `StaffHeader.stop` (`Staff.getHeaderStop()` is the left bound for stem/head search), NO_STAFF image, `Scale` (incl. beam key/guess flag), systems' hLag/vLag sections; `MultipleRestsBuilder` calls `StaffProjector.processMultiRestSide`.
- → `steps-curves-symbols-links.md`: `InterFactory.lateChecks` builds `BasicTimeColumn` (post-header time sigs); `ResidualClefBuilder` (omr\sheet\clef, LINKS epilog) recovers *non-header* clef changes — it lives in the same package as `ClefBuilder` but is **not** part of HEADERS.
- → `sig-inters-and-relations.md`: `BarlineInter`, `BracketInter`, `BarConnectionInter/Relation`, `BarGroupRelation`, `ClefInter`, `KeyInter/KeyAlterInter`, `AbstractTimeInter/TimeWholeInter/TimePairInter/TimeNumberInter`, `TimeTopBottomRelation`, `ClefKeyRelation`, `Exclusion`; `Inter.freeze()` semantics.
- → `book-sheet-model.md`: `Scale`, `Skew`, `Staff`, `StaffLine`, `Part`, `PartGroup`, `SystemInfo`, `Page/PageRef`, `StaffHeader` persistence (`@XmlIDREF`), `SystemManager.allocatePages`, `StaffManager`.
- → `image-run-lag-glyph.md`: `Picture` sources (`BINARY`, `NO_STAFF`), `RunTable`/`RunTableFactory`, `Lag`/`Section`, `FilamentFactory`, `GlyphCluster`, `GlyphFactory`, `HiLoPeakFinder`/`IntegerFunction`.
- → `classifier-and-shapes.md`: `ShapeClassifier.evaluate` (clef/key/time), `Shape`, `ShapeSet.WholeTimes/PartialTimes`, `Grades` (min-grade constants).
- → `constants-and-params.md`: all `Scale.Fraction`/`LineFraction`/`AreaFraction` constants above; processing switches `sixStringTablatures`, `fourStringTablatures`, `oneLineStaves`, `indentations`, `keepGrayImages`, `smallHeads`, `bracedToConnectedPartBelow` (fork); `BarlineHeight`, interline/beam specifications.
- → `rhythm-measures-voices.md`: header time sig feeds measure-stack rhythm checks; `BarlineInter`/`StaffBarline` from GRID feed `MeasuresBuilder`.
- → `text-ocr-tesseract.md`: none directly — but part names/lyrics glued to staff starts are what make `maxLinesLeftToStartBar` / clef-weak cases fire.

## Non-obvious gotchas

- ⭐ **Skew is only the staff-line slope** (`LinesRetriever.retrieveGlobalSlope`, `:1769`); the image is never deskewed; `|slope| < 0.0002` is snapped to **0** (which also changes behavior: `purgeClusters` only runs the strict 1-line slope test when `globalSlope == 0`, `:1256`).
- ⭐ **Systems = bar-line-connected staves.** Staves with no connecting bar line are separate systems; a single missed connection (`maxConnectionGap` 1.0 I / `whiteRatio` 0.25, tightened from 2.0 / 0.35) splits a system.
- ⭐ **One part per staff by default.** A brace is needed (and `isTrueBraceGroup`) to make a 2-staff Part; otherwise each staff = Part (`forceSinglePart` default false). Grand-staff vs "two separate parts" is decided here, in GRID.
- ⭐ **`isTrueBraceGroup` (`BarsRetriever.java:1828`) rejects a brace that is *also* bar-connected below** (the `!isPartConnected(lastStaff, BOTTOM)` clause): a detected 2-staff manual grand-staff brace is thrown away whenever a full-height barline runs from the lower manual into the pedal (standard organ engraving), scattering the manuals into separate 1-staff parts. **Fork patch:** the processing switch `bracedToConnectedPartBelow` (default **false**, FQN `org.audiveris.omr.sheet.ProcessingSwitches.bracedToConnectedPartBelow`) makes an internally bar-connected 2-staff brace authoritative even when connected below. When OFF, behavior is byte-identical to upstream. Only activates for a brace that is `internal && isPartConnected(lastStaff, BOTTOM)`, so ordinary grand staves (piano, not connected below) are unaffected. It does NOT fix systems where the brace glyph itself was never detected (a separate brace-detection fault). Reprise enables it on organ import via `-constant …bracedToConnectedPartBelow=true`.
- ⭐ **`StaffHeader.stop` is a *system-wide* max** (`setSystem*Stop`), not per staff; header builders for key/time browse from it.
- ⭐ **Frozen header inters.** `HeaderBuilder.freezeHeaders` freezes clef/key/time **and the left barline**; later reduction won't delete them — also means a *wrong* header inter survives until the user deletes it manually.
- ⭐ **NO_STAFF is built from `StaffLine` glyph runs** — if a line lost its glyph, that line is not erased (WARN `staff.no.glyph.for.line`), and clef/key/time pixel extraction sees stray line ink.
- ⭐ `BinaryStep` throws away the GRAY image by default (`keepGrayImages` off) — resetting to GRAY later re-loads from the original input.
- ⭐ Many "Was X" comments in constants (`PeakGraph` connection gap/white ratio, `StaffProjector` `chunkThreshold` 0.45→1.2, `minDerivativeRatio` 0.4→0.3, `maxLeftExtremum` 0.15→1.0) mark values already **retuned**; don't assume Audiveris docs' older numbers.
- ⛔ **`GridBuilder.buildInfo` swallows everything but `StepException`** (`GridBuilder.java:163-164`: `catch (Throwable) { logger.warn(...) }`): an NPE/IndexOutOfBounds mid-GRID is logged and the step still ends "done", with partially-built staves/systems — downstream steps then run on incomplete data.
- ⛔ **`HeaderTimeBuilder.getRoi` bottom bug** (`HeaderTimeBuilder.java:364`): `Math.max(x, x)` of the same `yAt(stop)`; should compare `yAt(start)` and `yAt(stop)`. (Hand-back #1)
- ⛔ **`KeyBuilder.getBrowseRect` loop ignores its index** (`KeyBuilder.java:463-466`): `for (x = xMin..xMax)` computes `yAt(xMin)` every iteration (O(width) wasted, and the key ROI height ignores skew across the header). (Hand-back #2)
- ⛔ **`KeyExtractor` classifies at the sheet interline** (`KeyExtractor.java:~625`: `classifier.evaluate(glyph, sheet.getInterline(), …)`) while `ClefBuilder`/`TimeBuilder` use `staff.getSpecificInterline()` — wrong glyph scale for **small** staves on mixed-size sheets. (Hand-back #3; verify `Classifier.evaluate` semantics before concluding)
- ⛔ **`BasicTimeColumn.purgeUnaligned` NPE/IOOBE:** `lines.get(0)` (`BasicTimeColumn.java:156`) with no empty check (reachable only if no staff contributes a candidate). **`BasicTimeBuilder.cleanup()` throws `UnsupportedOperationException`** (`BasicTimeBuilder.java:58-62`; currently unreached because `BasicTimeColumn.cleanup` removes inters itself). (Hand-back #4)
- ⛔ **`HeaderTimeColumn.lookupTime` has no caller** in `src\main` (dead) — and `HeaderTimeBuilder.lookupTime` likewise. `BinaryStep.hasGray` dead (also noted in architecture file).
- ⛔ **`BarsRetriever.createPart` returns `null`** when the staff is already covered (`:884-886`); callers ignore the result — fine today, a latent NPE if a caller starts using it.
- ⛔ **`StaffProjector.checkLinesRoot` / `inferSignature` TODOs are real heuristics:** `KeyBuilder.inferSignature` drops the **last** peak on an odd sharp count without justification (`:2076` "TODO: why the last?"); `TimeColumn.checkConsistency` averages **intrinsic** grades (`:155` "TODO: use contextual?").
- Minor: `HeaderBuilder.setSystemClefStop/KeyStop/TimeStop` are three identical methods; `ScaleBuilder` first-peak merge uses the arithmetic mean of mains (`:786-789`) so a merged interline is not necessarily a real run length.

## UNCLEAR — needs verification

- **U1.** **Does a time numeral's "1" get taken as a flat by `KeyBuilder` when there is no key sig?** Code-level reasoning only: a `1` stroke of "12" is ~2 I tall and stem-like (`isStemLike`, core 2.0 I / 75 % black), its projection cumul (≤ 4.25 I with the "8" below) passes `maxPeakCumul`, its width is ≤ 0.45 I, and it can sit within `maxFirstPeakOffset` (2.3 I) of `browseStart` with heading ≤ `maxFlatHeading` — i.e. it satisfies every `createPeak` test; it would then need to survive slice classification (`FLAT` grade ≥ 0.1), `checkWithClefs` pitch compatibility and `checkTrailingSpace`. **Not tested on real 12/8 input.** Reproduce with the user's 12/8 score and VIP/`vipStaves` (`KeyBuilder` constant) + debug logging.
- **U2.** For the user's failing 12/8 cases, **which of §9.4 (1)–(8) fires** — needs a run with `HeaderTimeBuilder`/`TimeColumn` debug logs (`Staff#N lacking spaces around time sig`, `too large space before time sig`, `WHOLE/NUM/DEN … trials:`).
- **U3.** After the HEADERS epilog recovers a clef (`HeadersStep.doEpilog`), are `header.stop`, key search (`KeyBuilder` ran with no clef) and time search (`getHeaderStop`) ever re-run? Code read shows they are not; whether this causes visible errors (e.g. key/time start inside the recovered clef) is unmeasured.
- **U4.** `LinesRetriever` internals **not traced**: `includeSections` (`:1055`), `includeStickers` (`:1141`), `fillHoles` (`:859`), `includeDiscardedFilaments` (`:982`), `getAllStickers` (`:884`), `purgeOneLineClustersRightIndented` (`:1290`); `ClustersRetriever` `createClusters`/`expandCluster(s)`/`mergeClusters`/`mergeClusterPairs`/`trimClusters`/`followCombsNetwork`/`isConsistent`; `StaffFilament`, `LineCluster`, `FilamentComb`, `StaffPattern`, `BarFilamentBuilder/Factory`, `BarColumn`, `BarAlignment/Connection`, `StaffPeak`, `PartGroup`, `Target*` (dewarping targets — `TargetPage/TargetStaff/TargetSystem/TargetLine` are used by the UI "Target" view, not read here).
- **U5.** `BarsRetriever` brace/bracket machinery (`detectBracePortions` `:1046`, `buildBraces` `:317`, `lookForBracePeak` `:1854`, `detectBracketEnds/Middles` `:1113/:1180`, `getSerif` `:1591`, `isTrueBraceGroup` `:1817`) was read for intent only.
- **U6.** `PeakGraph.findAllAlignments/findConnections/splitPeak/getPeaksToSplit` bodies not traced (alignment search window per staff pair).
- **U7.** `KeyBuilder.ShapeBuilder` bodies not traced: `browseArea` `:1121`, `checkPeakDeltas` `:1199`, `checkReplicate` `:1262`, `checkWithClefs` `:1494`, `computeKeyGrade/computePitchedGrades` `:1582/:1627`, `adjustPitches` `:1015`, `fillMissingAlters` `:1887`; `KeyRoi`, `KeySlice`, `KeyPeak`, `KeyExtractor.MultipleAdapter/SingleAdapter/extractAlter/hasStem/getInk`.
- **U8.** `FilterDescriptor.Default` resolution order per book/sheet vs global (`FilterDescriptor.java:150-250`) and `GlobalFilter`/`AdaptiveFilter` pixel math (`omr\image\*Filter`) not read.
- **U9.** `Skew.deskewed` math and the `Picture.getSource(MEDIAN/GAUSSIAN)` chain were located, not read.
- **U10.** Provenance: only the four commits named in §3.2/§4.2/§7.3 were checked (`git branch -r --contains`). **No claim** is made about which other constants/logic in these files are fork-only vs upstream — run `git log -S`/`git blame` per item.
- **U11.** Behavior when `decideOnRemoval` is called from SCALE/GRID on a **single-sheet book** ("ignored" per architecture §2): whether SCALE then continues with a null `comboPeak` (NPE in `checkResolution`) was not traced; `retrieveInterlinePeaks` itself invalidates + throws before that point.

---
*Authoring basis:* read in full — `omr\step\LoadStep`, `BinaryStep`, `ScaleStep`; `omr\sheet\ScaleBuilder`; `omr\sheet\grid\GridStep`, `GridBuilder`, `StaffLineCleaner`; `omr\sheet\header\HeadersStep`, `HeaderBuilder`, `StaffHeader` (to `Range`); `omr\sheet\clef\ClefBuilder`; `omr\sheet\time\TimeBuilder`, `TimeColumn`, `HeaderTimeColumn`, `HeaderTimeBuilder`, `BasicTimeBuilder`, `BasicTimeColumn`; `omr\sheet\key\KeyColumn`. Read in the relevant part — `LinesRetriever` (retrieveLines, createBothLags, buildStaves, extendStaff head, purge*/rescue*, refineStarts, retrieveEndPoints, completeLines, canInclude*, Constants, LinesInspector); `ClustersRetriever` (Javadoc, buildInfo, retrieveClusters, retrieveCombs, retrieveOneLineClusters, Constants); `BarsRetriever` (Javadoc, process, detectStartColumns, purgeCClefs, createGroups, createInters, createPart(s), groupBarPeaks, purgeTooLeft/UnalignedBars, Constants); `PeakGraph` (buildSystems, buildBarSticks, checkAlignment, checkConnection, createSystems, findBarPeaks, getSystemTops, purge*, splitMergedGroups, Constants); `StaffProjector` (Javadoc, process, computeProjection/LineThresholds, findPeaks*, refinePeakSide, refineLeft/RightEnd, checkLinesRoot, Constants); `KeyBuilder` (Javadoc, ctor, process, getBrowseRect, selectBestClef, finalizeKey, Constants, ShapeBuilder.inferSignature/computeStarts/createPeak/process/refineSignature); `KeyExtractor` (retrieveCandidates/Components, AbstractKeyAdapter); `AbstractTimeInter` (defaultTimes, isSupported, optionalTimes); `TimeNumberInter.create`; `ShapeSet` time sets; `Grades`; `Staff` (getBrowseStop, header accessors, getTime*, simplifyLines); `Picture` (NO_STAFF build); `LagManager` (dispatchRuns, rebuildHLag); `SystemManager` (populateSystems, checkIndentation); `StaffManager.removeStaff/detectShortStaves`; `AdaptiveDescriptor`/`GlobalDescriptor`/`FilterKind`/`FilterDescriptor` (constants only). Git checks: `git log -S` + `git branch -r --contains` on 4 commits. **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
