# Audiveris — SIG, Inters, Relations, Grading, Reduction and the Edit Model

> **What this file is.** Scope: the **Symbol Interpretation Graph (SIG)**, Audiveris's central "competing interpretations" design — `omr\sig\SIGraph` (one jgrapht graph per `SystemInfo`), the **`Inter` hierarchy** (`omr\sig\inter\*`, 97 files), the **`Relation` catalog** (`omr\sig\relation\*`, 68 files), the **grade model** (`GradeImpacts`, `GradeUtil`, intrinsic vs contextual, `Grades`), **`SigReducer`** (how Exclusion + grades resolve conflicts: `reduceFoundations` vs `reduceLinks`), `InterIndex`/`SigValue` (ids, persistence), the **`omr\check\*`** Check/CheckSuite grading framework, and the **`omr\sig\ui\*` edit model** (`InterController`, `UITask`/`UITaskList`/`TaskHistory`; its *shape* only — Swing widgets such as `ShapeBoard`/`InterBoard`/menus are in `ui-swing.md`). How inters compete and how the graph is reduced to a final interpretation. Step dispatch is in `architecture-and-pipeline.md`; builders that *create* inters are in the `steps-*` files. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified for everything cited with `path:line`; items skimmed but not traced are in the footer and `## UNCLEAR`. Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`. Java style in this codebase: `name (args)` with a space before the paren, Allman braces, `//-----//` method banners, `//~ Section ---//` dividers.

## 0. 60-second orientation

- **One SIG per `SystemInfo`** (`SystemInfo.getSig()`; `SigListener` attached at `SystemInfo.java:229/:371`). Vertices = `Inter`, edges = `Relation` (directed multigraph: `DefaultListenableGraph<Inter,Relation>` over `DirectedMultigraph`, `SIGraph.java:80-102`). An inter never belongs to two SIGs; cross-system things (slur extensions) use `ConnectionTask`, not edges.
- **Competition model.** The symbol/note builders *over-generate* candidate inters (several shapes on the same ink, several stems per head …). Two inters that physically overlap, or are logically incompatible, get an **`Exclusion`** edge. Inters that corroborate each other get a **`Support`** edge (head↔stem, beam↔stem …). Parent/child aggregation is **`Containment`**.
- **Two grades.** *Intrinsic* `grade` ∈ [0, **0.8**] (`Grades.intrinsicRatio` = 0.8 leaves headroom) from the classifier / impacts / check suite; *contextual* `ctxGrade` = intrinsic boosted by supports (`GradeUtil.contextual`). `getBestGrade()` = contextual if computed else intrinsic.
- **Reduction = greedy.** `SigReducer.reduce`: detect overlaps → `contextualize` → purge inters with ctx grade `< 0.5` → structural consistency checks → `SIGraph.reduceExclusions` (repeatedly delete the *weaker end of the strongest exclusion*) → repeat until nothing changes. Run **twice per system**: `reduceFoundations` (REDUCTION step) and `reduceLinks` (LINKS step).
- ⭐ **Contextual grade is single-pass, non-recursive**: a partner contributes its **intrinsic** grade, never its contextual one (`SIGraph.java:268-271`). Removing an inter forces recomputation only for its direct support partners (`:1282-1301`).
- ⭐ **`minContextualGrade` = 0.5 is NOT scaled by `intrinsicRatio`** while intrinsic grades max out at 0.8: an unsupported inter needs intrinsic ≥ 0.5 to survive a purge (§3.4).
- ⭐ **Frozen inters** (`Inter.freeze()`; header clef/key/time + left barline) are skipped by `deleteWeakInters` and (LINKS only) win every exclusion via `analyzeFrozenInters`.
- **Edits** (GUI): every user action = one `UITaskList` of atomic `UITask`s, run in a background `CtrlTask`, recorded in `TaskHistory` for undo/redo, then impacted steps re-run (§8).

## 1. SIGraph — `omr\sig\SIGraph.java` (1596 lines)

| Area | Method (line) | Behavior |
|---|---|---|
| Vertex add | `addVertex` `:160` | `id==0` ⇒ `InterIndex.register` (allocate id) else `insert`; then `inter.setSig(this)` + `inter.added()` (clears `removed`). |
| Vertex remove | `removeVertex` `:1342` | **Throws `IllegalStateException` unless `inter.isRemoved()`** ("use `inter.remove()`"); removes from `InterIndex`; snapshots then removes every incident edge (comment `:1356`: a relation removal can cascade onto another edge of the same vertex), then `super.removeVertex`. |
| Edge add/remove | inherited | `Relation.added/removed(GraphEdgeChangeEvent)` hooks fire through `SigListener` (`SigListener.java:66-95`) **only when `source.getSig() == sig`** (guards cross-SIG moves, `excludeSig/includeSig`). `Containment.added/removed` ⇒ `ensemble.invalidateCache()`; `HeadStemRelation.added` fills `headSide`/`extensionPoint` and may adopt the stem into the head's chord if any end is manual (`HeadStemRelation.java:134-181`). |
| Exclusion insert | `insertExclusion` `:868` | Source = lower id, target = higher id. Returns the existing `Exclusion` if any; **returns `null` if a `Support` already exists in either direction**; else new `Exclusion(cause)`. |
| Support insert | `insertSupport` `:950` | Same id-ordering. **Returns `null` if an `Exclusion` exists**; returns existing same-class support; else reflectively `supportClass.getDeclaredConstructor().newInstance()` (so every `Support` needs a public no-arg ctor). |
| Mutual exclusion | `insertExclusions(Collection,cause)` `:915` | All pairs; list may contain `null` entries (skipped). Note the returned list can contain `null`s (from `insertExclusion` returning null). |
| Lookup | `inters(Class/Shape/Staff/Predicate…)` `:1001-1090`, `intersectedInters(Rectangle)` `:1101`, `containedInters`, `containingInters(Point)` | All skip `isRemoved()` except `containedInters/containingInters` (no removed check). `getRelations(inter, classes…)` `:726` returns empty if `inter.isRemoved()`. |
| Closure | `getClosureOf(seeds, relationClasses…)` `:468` | Recursive DFS across the given relation classes (recursion depth = chain length). |
| Grades | `computeContextualGrade(Inter)` `:216`, `contextualize()` `:354` | §3. |
| Purge | `deleteWeakInters()` `:385` | §3.4. |
| Reduce | `reduceExclusions()` `:1215` / `(Collection)` `:1239` | §5.2. |
| Persistence | `SigValue.JaxbAdapter`, `afterReload` `:190`, `upgradeInters` `:1449` | §7. |
| Merge/split | `includeSig/excludeSig` `:838/:428` | Move all vertices+edges between SIGs (system merge). `excludeSig` re-points inters at the *old* sig before removing — see UNCLEAR U6. |

`getPartitions(focus, inters)` (`:589`): returns every **maximal conflict-free subset** of `inters`. Sorts the list by reverse grade (**mutates the caller's list**), builds for each inter the set of *later* inters it is excluded with, then enumerates with a `Sequence` (`int[]` of -1 forbidden / 0 unselected / 1 selected, `:1511-1530`): for each position, selected; if it has concurrents, fork a copy with it *unselected* and forbid the concurrents in the selected branch. ⚠️ **Exponential** in the number of mutually exclusive partners (2^k partitions). Special hack (`:619-633`, "TODO … should be removed"): when `focus` is a `HeadInter`, **all stems among the partners are treated as concurrent with one another**.

## 2. The grade model

### 2.1 `Grades` (`omr\glyph\Grades.java`)

| Constant | Value | Meaning |
|---|---|---|
| `intrinsicRatio` | **0.8** (`:106`) | multiplier on every raw intrinsic grade |
| `minInterGrade` | `0.8 × 0.1` = **0.08** (`:86`) | min to create/keep an inter |
| `goodInterGrade` | `0.8 × 0.5` = **0.40** (`:89`) | "good" (`Inter.isGood()` ⇒ `grade ≥ 0.40`) |
| `minContextualGrade` | **0.5** (`:117`, not scaled) | purge threshold in `deleteWeakInters` |
| `goodRelationGrade` | 0.5 · `goodBeamGrade` 0.35 · `ratherGoodHeadGrade` 0.3 · `goodBarConnectorGrade` 0.65 | specific "good" thresholds |
| classifier floors | `symbolMinGrade` 0.15, `clefMinGrade` 0.03, `timeMinGrade` 0.1, `keyAlterMinGrade1/2` 0.1/0.01, `keySigMinGrade` 0.01, `validationMinGrade` 0.80 | see `classifier-and-shapes.md` |

### 2.2 Intrinsic grade sources

- **Classifier symbols:** `InterFactory.doCreate` (`sheet\symbol\InterFactory.java:256`) `grade = Grades.intrinsicRatio * eval.grade`; big `switch (shape)` maps each `Shape` to its `Inter` class (`:262+`). Heads/stems/beams/ledgers/bars/curves/text do **not** go through it (javadoc `:233-244`).
- **Geometric builders:** `GradeImpacts` subclasses (`omr\sig\GradeImpacts.java`): named, weighted impact values in [0,1] (`setImpact` clamps, `:207`); `computeGrade` (`:102-120`) = `getIntrinsicRatio() × (Π impactᵢ^weightᵢ)^(1/Σweight)` — a **weighted geometric mean**; **any impact == 0 ⇒ grade 0**. `grade` is cached (`-1` sentinel). Subclasses: `AbstractBeamInter.Impacts` (`wdth,minH,maxH,core,belt,jit` weights 0.5,1,1,2,2,2, `:1233-1257`), `HeadInter.Impacts` (single `dist`), `SlurInter`, `WedgeInter`, `EndingInter`, `SegmentInter`, `AbstractStaffVerticalInter` (bar/bracket), `BarAlignment/BarConnection` (grid), `SuiteImpacts` (check framework, §9), and for relations `SupportImpacts` (**intrinsic ratio forced to 1**, `SupportImpacts.java:60`, "a relation has no contextual grade") + `AbstractConnection.InImpacts/OutImpacts`.
- `AbstractInter` has two ctors: `(glyph,bounds,shape,Double grade)` and `(…,GradeImpacts)` (grade = `impacts.getGrade()`, impacts kept for the GUI, `AbstractInter.java:224-257`).
- Mutators: `increase(ratio)` ⇒ `increaseGrade` (`:1694`: only if `grade < 0.8`, moves toward 0.8 by `ratio × (0.8−grade)`); `decrease(ratio)` ⇒ `grade *= (1−ratio)` (`:383`; unboxes a nullable `Double`).

### 2.3 Relation grade → support ratio

`Support.grade` (default 1.0, `Support.java:77`) = geometric quality of the junction. For each side: **`ratio = 1 + coeff × grade`** (`getSourceRatio/getTargetRatio` `:152/:176`, both `final`; `getSourceCoeff/getTargetCoeff` default **0** ⇒ ratio 1 ⇒ no boost). Per-class coefficients in §4. `Support.getMinGrade()` = constant 0.1.

`AbstractConnection` (`relation\AbstractConnection.java`): stores `dx` (+ gap / − overlap, in interline fractions, `Double3Adapter`) and `dy`; `setInOutGaps` builds `InImpacts{xInGap,yGap}` (weights 1,1) or `OutImpacts{xOutGap,yGap}` (weights 2,1) with `impact = (max − gap)/max` and sets `grade = impacts.getGrade()`. Subclasses supply `getXOutGapMax/getYGapMax(profile)` (and `getXInGapMax` — the base throws `UnsupportedOperationException`, so a connection that can have `dx<0` **must** override it).

### 2.4 Contextual grade (`SIGraph.computeContextualGrade` `:216-291`, `GradeUtil.contextual` `GradeUtil.java:81`)

```
for each Support s on inter:  partner = other end; ratio = my-side ratio of s
    keep only ratio > 1 and partner.grade != null:   contrib(partner) = partner.GRADE(intrinsic) × (ratio − 1)
partitions = getPartitions(inter, partners)          // mutually-excluded partners cannot both count
cg = max over partitions of  contextual(grade, Σ contrib)
contextual(g, c) = (1 + c)·g / (1 + c·g)             // c=0 ⇒ g ; c→∞ ⇒ 1
```
No supports ⇒ `cg = inter.grade` (`:219`). Result stored with `setContextualGrade`. `inter.grade == null` ⇒ `cg = 0`. ⭐ Because `NoExclusion extends Support` with coeffs 0 it never contributes but **does** block `insertExclusion` and satisfy `noSupport()` (used for mirrored stems/beams).

## 3. Reduction — `omr\sig\SigReducer.java` (2640 lines)

Entered from `ReductionStep.doSystem` (`step\ReductionStep.java:159`: `new SigReducer(system, true).reduceFoundations()`, then `refineStemHeadEnd/TailEnd`) and `LinksStep.doSystem` (`sheet\symbol\LinksStep.java:141`: `new SigReducer(system, true).reduceLinks()`). `purgeWeaks` is `true` at both call sites.

### 3.1 `reduce(adapter)` (`SigReducer.java:2022-2082`) — the algorithm

1. `getHeadersInters()` (`staff.getHeaderInters()`: clef, key + key alters, time + members, `Staff.java:1077`) are **excluded** from overlap detection; so are removed and **implicit** inters; disabled classes `BeamGroupInter, LedgerInter, SentenceInter, WedgeInter` (`:138-152`). Sort by abscissa, `detectOverlaps` (§3.2).
2. `adapter.checkFrozens()` (LINKS only: `analyzeFrozenInters` — delete everything exclusive with a frozen inter; two frozen in conflict ⇒ `logger.error`, `:395-420`).
3. `sig.contextualize()`; `adapter.prolog()`.
4. **Epoch loop** `do { … } while (!reduced.isEmpty() || !deleted.isEmpty())`:
   a. `contextualizeAndPurge()` (`:1453`: `contextualize` then `deleteWeakInters` if `purgeWeaks`); `adapter.checkSlurs()`;
   b. `while (adapter.checkConsistencies() > 0)` (each check method returns a modification count; each is followed by `contextualizeAndPurge`);
   c. **`sig.reduceExclusions()`** (§3.3);
   d. `while (adapter.checkLateConsistencies() > 0)`.

### 3.2 `detectOverlaps` (`:1475-1549`) — "This method is key!"

For each `left` (sorted by abscissa) vs every later `right` whose box can still reach it: skip mirrors (`HeadInter.getMirror()` chord/notes), skip `compatible(left,right)||compatible(right,left)` (`:2385`: AbstractBeam may overlap *anything beam-compatible*, Slur may overlap Flag/Alter/Barline/StaffBarline, Stem may overlap Slur/Wedge); require `GeoUtil.iou(boxes) ≥ minIou` (**0.05**); then precise `left.overlaps(right) && right.overlaps(left)` (`AbstractInter.overlaps` `:1156`: core-bounds test → ensemble members → glyph∩glyph [slur uses *touching*, fermata uses bounds] → area → bounds); special Word-vs-`StringSymbolInter` with same text ⇒ `word.decrease(0.5)`; finally `excludeOverlap`: **skips stem-vs-standard-size-head** (they legitimately touch), else `insertExclusion(…, OVERLAP)` only if `noSupport(left,right)`.

### 3.3 `SIGraph.reduceExclusions` (`SIGraph.java:1239-1308`)

Loop: among all current exclusions pick the one whose **stronger end has the highest `getBestGrade()`**; delete its **weaker end** (`scp < tcp ? source : target` — **ties delete the target = higher id**); remove it via `inter.remove()` (extensive: cascades through ensembles, §6.3); recompute contextual grade for the inters that had a support with the removed one (`involvedInters(getSupports(weaker))`); count ensembles that died with it; drop the used exclusion; repeat until none left. Exclusions whose edge vanished are dropped from the *caller's collection* (`it.remove()` / `exclusions.remove`) — mutates the argument (`LedgersBuilder.java:661` passes its own set). ⛔ **No `isFrozen()` guard** here (see Non-obvious gotchas); frozen only wins in LINKS via `analyzeFrozenInters` or by never being excluded (header inters are exempt from overlap exclusions).

### 3.4 `deleteWeakInters` (`SIGraph.java:385-418`)

Deletes every vertex with `contextualGrade < 0.5` **except**: frozen, `Shape.LEDGER` ("deleted when no head is left"), and `BarConnectorInter.isVouchedByBars()` ("stands as long as the two bar lines it connects do", commit `8a0bb42d5`, on `upstream/development` + `origin/reprise`). Uses `getContextualGrade()` unboxed — assumes `contextualize()` just ran.

### 3.5 The two adapters

| | `AdapterForFoundations` (`:2442`) → REDUCTION | `AdapterForLinks` (`:2507`) → LINKS |
|---|---|---|
| `prolog` | `rescueWholeNotes()`, `analyzeChords()` | `analyzeChords()` ("still needed because of cue beams") |
| `checkFrozens` | none (default no-op) | `analyzeFrozenInters()` |
| `checkSlurs` | none | `checkSlurOnTuplet()` (drop small slur around a tuplet; `maxTupletSlurWidth` 3 I) |
| `checkConsistencies` (each followed by purge) | `checkHooksHaveStem`, `checkBeamsHaveBothStems`, `checkStemEndingHeads`, `checkHeads`, `checkLedgers`, `checkStems` | `checkAbnormals`, `checkRomans`, `checkStemEndingHeads`, `checkHeads`, `checkDoubleAlters`, `checkTimeNumbers`+`checkTimeSignatures`, `checkArticulations`/`AugmentationDots`/`AugmentedHeads`/`AugmentedRests`/`AugmentedDots`, `checkIsolatedAlters`, `checkMeasureCounts` |
| `checkLateConsistencies` | `analyzeChords()` + `reduceExclusions` + purge; **always returns 0** | none |

Order matters (comment `:2452`): beams/hooks lacking stems go first "so that they no longer decide the direction of their stems when heads are checked".

### 3.6 Notable checks

- `analyzeChords` (`:220`): for each **good** stem (sorted by reverse grade, `break` at first non-good): exclude stem↔any intersected non-linked head; exclusions between *small vs standard* heads and between heads of **different durations** (`INCOMPATIBLE`); heads of the same duration get `HeadHeadRelation` **support** unless `isSameNote` (same staff+pitch ⇒ `OVERLAP` exclusion, commit `a8a008df8`); small beams exclude non-small heads; standard beams exclude small oval heads unless `BeamLinker.allowSmallHeadOnStandardBeam()`.
- `rescueWholeNotes` (`:815`, commit `2820aa36b`): stem-less heads whose ink is a whole note are re-classified (`reclassifyAsWhole`, grade = ink check, `wholeHeadGrade` 0.6) **before** the weak purge, because a whole note first reads as a stem head with a poor grade; picks the best-centered candidate per ink.
- `checkHeads/checkHeadSide/pruneStemHeads/stemHasSingleHeadEnd/lookupHead` — head on the wrong side of its stem: re-look one/two steps further on the other side, else cut the `HeadStemRelation` (and insert an OVERLAP exclusion if `isInvading()`).
- `relinkHeads` (`:2275`, commit `54dd5420e`): when a *false beam* is removed, re-evaluate its stem's head links toward the farther end instead of deleting the stem with its heads.
- `fixAllSharedLedgers/fixSharedLedger/purgeStaffLedgers` (`:1601+`): a ledger column shared by two staves goes to the staff vertically farther from the best head (`ledgerVerticalMarginRatio` 0.33).
- `checkTimeSignatures`: exclusion if a note lies between measure start and the time signature.
- Dead code: large commented-out blocks (`analyzeHeadStems`, `stemHasHeadAtEnd`, `checkStemsLengths`).

## 4. The `Relation` catalog — `omr\sig\relation\*` (68 files)

Naming rule (`Relation.java:47-54`): `FooBarRelation` = source `FooInter`, target `BarInter`. `Relation` (abstract, `Cloneable`): persistent attribute `manual`; abstract `isSingleSource()` ("seen from a target, at most one source") / `isSingleTarget()`; hooks `added/removed(GraphEdgeChangeEvent)`; `isForbidden(src,tgt)`; `preLink(InterPair)` ⇒ extra `UITask`s for manual linking; `duplicate()` = `clone`. `Relations` = static helpers (`nameOf`, `relations(edges,predicate)`). `Link` = *potential* relation seen from an inter (`partner`, `relation`, `outgoing`; `applyTo` adds the edge only if **no relation of the same class already exists** between the pair, `Link.java:95-107`; `byReverseGrade` **casts to `Support`** — only valid for support links).

**Single-source/target semantics are enforced only in the GUI** (`InterController.removeConflictingRelations` `:1966`, §8.3) — the graph itself accepts any multiplicity.

### 4.1 Bases and structural kinds

| Class | Extends | Role |
|---|---|---|
| `Relation` | — | abstract root |
| `Support` | `Relation` | abstract; `grade`, `impacts`, source/target coeff ⇒ contextual boost. XML root `support` |
| `AbstractConnection` | `Support` | geometric connection with `dx`,`dy`, In/Out impacts |
| `AbstractStemConnection` | `AbstractConnection` | stem-based connections (head/beam/flag/tremolo/rest-serif); stem portion + extension point |
| `Rhythm` | `Relation` | abstract marker for user-imposed voice/time constraints |
| **`Exclusion`** | `Relation` | `cause` ∈ `OVERLAP` (physical) / `INCOMPATIBLE` (logical); both single flags false |
| **`NoExclusion`** | `Support` | "these two overlap but must not exclude each other" (mirrored stems/beams); coeffs 0 |
| **`Containment`** | `Relation` | ensemble → member; **single-source** (a member has one ensemble — yet see `TimeNumberInter` note in §6.3), multi-target; hooks invalidate the ensemble's cached bounds/members |
| `Link`, `Relations`, `SupportImpacts`, `BeamPortion`, `StemPortion` | helpers/enums | not edges |

### 4.2 Concrete relations (all `@XmlRootElement`; coefficient = default of the constant; "src/tgt coeff" = boost ratio coefficient for that end; 1S/1T = isSingleSource/isSingleTarget)

| Relation (src → tgt) | Kind | Coeff src / tgt | 1S/1T | Notes |
|---|---|---|---|---|
| `HeadStemRelation` head→stem | stem-conn | 4×`consistency` / 10 | F/T | `headSide`, `consistency` (head size vs stem length, default 1.0), `getStemPortion`, `isInvading`, `checkRelation(...)` factory used by `HeadLinker` and `SigReducer.relinkHeads` |
| `BeamStemRelation` beam→stem | stem-conn | 4 / 3 (CENTER) or 10 (side portions) | F/F | `beamPortion` (LEFT/CENTER/RIGHT) |
| `FlagStemRelation` flag→stem | stem-conn | 3 / 3 | F/T | |
| `TremoloStemRelation` tremolo→stem | stem-conn | 0 / 0 | T/T | |
| `MultipleRestSerifRelation` serif→multi-rest | stem-conn | 0 / 0 | T/F | |
| `BeamHeadRelation` beam→head | Support | 0 / 0.75 (1.0 `onBeamSide`) | F/F | removed wholesale at end of LINKS (`BeamHeadCleaner`) |
| `BeamBeamRelation` beam→beam | Support | 3 / 3 | F/F | beams of one group |
| `BeamRestRelation` beam→rest | Support | 0 / 0 | n/a | geometric link |
| `HeadHeadRelation` head→head | Support | 0.75 / 0.75 | F/F | same-duration heads on one stem |
| `AlterHeadRelation` alter→head | conn | 3 / 0 | T/T | accidental |
| `AugmentationRelation` dot→note/rest/dot | conn | 3 / 0 | T/T | `reduceAugmentations` keeps best |
| `DoubleDotRelation` dot2→dot1 | conn | 5 / 0 | T/T | |
| `SlurHeadRelation` slur→head | Support | 5 / 0 | multi/multi (GUI special-cases per side) | |
| `BarConnectionRelation` bar→bar | Support | 5 / 5 | T/T | |
| `BarGroupRelation` bar→bar | Relation | — | F/F | double/multi bars |
| `RepeatDotBarRelation` repeat-dot→bar | conn | 5 / 0 | F/T | |
| `RepeatDotPairRelation` dot→dot | Support | 5 / 5 | T/T | |
| `RepeatCountRelation` | Support | 0 / 0 | T/T | `Nx` count by repeat bar |
| `EndingBarRelation` ending→bar | conn | (const 3) | F/F | LEFT/RIGHT side |
| `EndingSentenceRelation` ending→text | Support | 0 / 0 | T/? | |
| `ClefKeyRelation` clef→key | Support | 5 / 5 | T/T | `maxContributionForClef` used by `ClefBuilder.purgeClefs` |
| `KeyAltersRelation` key→alters | Support | 5 / 5 | F/F | |
| `TimeTopBottomRelation` top→bottom time number | Support | 5 / 5 | T/T | supported rationals ⇒ support, else Exclusion (see steps-grid-headers §9) |
| `ChordStemRelation` chord→stem | Relation | — | T/T | |
| `ChordArticulationRelation` | conn | 0 / 2.5 | T/T | |
| `ChordDynamicsRelation` | Support | 0 / 2.5 | T/T | |
| `ChordOrnamentRelation` | conn | 0 / 0.5 | T/F | |
| `ChordPauseRelation` | conn | 0 / 3 | T/T | breath mark / caesura |
| `ChordArpeggiatoRelation` | Support | 0.5 / 0 | ?/T | |
| `ChordBowRelation` | conn | 0 / 0.5 | T/T | |
| `ChordGraceRelation` | conn | const 0.5 | T/T | |
| `ChordTupletRelation` | Support | 0 / 0.66 | F/T | |
| `ChordWedgeRelation` | Support | 0 / 0 | ?/T | GUI: single source *per side* |
| `ChordPedalRelation`, `ChordNameRelation`, `ChordSentenceRelation` | Support | 0 / 0 | T/T | |
| `ChordSyllableRelation` | Support | 0 / 0.5 | ?/? | lyrics |
| `FermataChordRelation` | Support | 5 / 2 | T/T | |
| `FermataBarRelation` | Support | 5 / 0 | F/T | |
| `MarkerBarRelation` | Support | 3 / 0 | T/T | |
| `OctaveShiftChordRelation` | Support | 0 / 0 | ?/? | |
| `HeadFingeringRelation` | conn | 0 / 2.0 | T/T | |
| `HeadPluckingRelation` | conn | 0 / 2.0 | T/T | |
| `HeadPlayingRelation` | conn | 0 / 0.5 | T/T | drum |
| `MultipleRestCountRelation` | Support | 0 / 5 | T/T | |
| `MeasureRepeatCountRelation` | Support | 0 / 0 | T/T | |
| `StemAlignmentRelation` stem↔stem | Support | 0 / 0 | F/F | |
| `TremoloWholeRelation` | conn | 0 / 0 | T/T | |
| `MirrorRelation` | Support | 0 / 0 | T/T | the two halves of a shared head/stem/chord |
| `SameTimeRelation`, `SeparateTimeRelation`, `SeparateVoiceRelation`, `NextInVoiceRelation` | Rhythm | — | F/F (NextInVoice T/T) | user constraints, created only in `ChordListMenu.java:337/358/431/452` |
| `SameVoiceRelation` | Rhythm | — | F/F | ⛔ **never instantiated** and **missing from `SigValue`** (U4) |

## 5. The `Inter` hierarchy — `omr\sig\inter\*` (97 files)

### 5.1 Contract (`Inter` interface `:84`, `AbstractInter`)

`Inter extends Entity, VisitableInter, AttachmentHolder`. `AbstractInter extends AbstractEntity` (id as `@XmlID`, shared id space, VIP flag). **Persistent fields** (`AbstractInter.java:127-179`): `shape`, `glyph` (`@XmlIDREF`), `grade`, `ctx-grade`, `abnormal`, `frozen`, `implicit`, `manual`, `bounds`; staff written as id (`getStaffId`, resolved via `Staff.StaffHolder`). **Transient:** `part`, `sig`, `area`, `impacts` (so GUI grade details vanish after reload), `removed`, `attachments`, `coreBounds`.

| Flag | Meaning |
|---|---|
| `manual` | user-created; `checkAbnormals` never deletes manual inters; `Relation.manual` likewise |
| `implicit` | engine-created non-drawn (e.g. implicit rests/hidden stems); **skipped by overlap detection** (`overlaps` returns false) |
| `abnormal` | engine detected an anomaly (e.g. head w/o stem when it needs one); `checkAbnormals` removes unless `canStayAbnormal()` (only `MultipleRestInter`) |
| `frozen` | protected from engine deletion (`freeze()` also freezes ensemble members) |
| `removed` | transient tombstone set by `remove()` **before** the vertex is dropped; `added()` clears it (undo of a removal re-adds the same object) |

Naming convention for factories (`AbstractInter.java:99-107`): `create` / `createValid` / `createAdded` / `createValidAdded`.

Key methods: `getBestGrade`, `isGood` (`grade ≥ 0.40`), `isContextuallyGood`, `overlaps`/`isSameAs`, `getBounds` (lazily caches glyph bounds into `bounds`), `getCoreBounds`, `getAllEnsembles` (incoming `Containment` sources; **returns an immutable empty set** when none), `searchLinks(system)` / `searchUnlinks` (potential relations for GUI add/edit), `preAdd`/`preEdit`/`preRemove` (hooks returning extra `UITask`s — the polymorphic edit entry points), `getEditor`/`getTracker`, `deriveFrom(ShapeSymbol…)` (ghost geometry for DnD), `upgradeOldStuff(versions)` (migration, default `false`), `accept(InterVisitor)` (`InterVisitor` has 36 `visit` methods; many inters fall back through `AbstractInterVisitor`).

### 5.2 `remove()` semantics (`AbstractInter.java:1272-1335`)

`remove()` = `remove(true)`: set `removed`; if `extensive`: for each incoming `Containment`, if this was the **last member** of its ensemble ⇒ `ens.remove(false)`; if this *is* an ensemble ⇒ remove every member **not also contained by another ensemble** (`TimeNumberInter` can be in several); then `sig.removeVertex(this)`. The GUI path uses `remove(false)` (`RemovalTask`) because `RemovalScenario` already expanded ensembles/members explicitly.

### 5.3 Ensembles (`InterEnsemble`, `EnsembleHelper`)

Membership is **graph structure**, not a field: `EnsembleHelper.getMembers` = targets of outgoing `Containment` edges (sorted by caller's comparator); `addMember` adds a `Containment` edge if absent; `removeMember` removes the edge. Ensembles: `AbstractChordInter` (`HeadChordInter`, `RestChordInter`, `SmallChordInter`, `GraceChordInter`), `BeamGroupInter`, `KeyInter`, `SentenceInter` (+`LyricLineInter`, `MetronomeInter`, `RehearsalInter`), `StaffBarlineInter`, `TimePairInter`. `Inters.membersFirst` comparator orders members before their ensembles (used by removal and by `InterService.getMostRelevant`). `linkOldMembers` (`@Deprecated`) converts the old nested-members persistence.

### 5.4 Catalog by family

| Family | Class (extends) | Role |
|---|---|---|
| **Heads / notes** | `AbstractPitchedInter` (AbstractInter) | pitch position carrier (0 = mid line, + downward) — base of `AlterInter`, `ClefInter`, `KeyInter`, `RepeatDotInter`, `AbstractNoteInter` |
| | `AbstractNoteInter` (Pitched) | base of heads and rests |
| | `HeadInter` (Note) | note head (template-matched; all head shapes incl. whole/breve); `Impacts{dist}`; `getMirror()` for shared heads; inner `Tracker`, `Editor`; **abnormal when a stem head has no stem** |
| | `RestInter` (Note) | rest |
| | `CompoundNoteInter` (AbstractInter) | transient head+stem for GUI drops, never put in SIG |
| | `AugmentationDotInter` | dot augmenting note/rest/dot |
| **Chords** | `AbstractChordInter` (InterEnsemble) | notes on one stem & time slot in a part; voice, `getMeasure`, rhythm data |
| | `HeadChordInter` | heads + optional stem (`ChordStemRelation`) |
| | `SmallChordInter` (HeadChord) | small heads; `GraceChordInter` (SmallChord) = (slashed) acciaccatura/appoggiatura, with `HiddenHeadInter`/`HiddenStemInter` inner classes (persisted) |
| | `RestChordInter` | one rest |
| **Stems** | `StemInter` (AbstractVertical) | stem; `computeExtendedLine`, `computeDirection`, `getFreeLength`, `refineHeadEnd/TailEnd`, `getMedian` |
| | `AbstractVerticalInter` | base of stem, arpeggiato, `AbstractStaffVerticalInter` (bar, bracket), `VerticalSerifInter` |
| **Beams** | `AbstractHorizontalInter` (non-abstract class!) → `AbstractBeamInter` → `BeamInter`, `BeamHookInter`, `SmallBeamInter` | median line + height; `Impacts`; `MultipleRestInter` also extends `AbstractHorizontalInter` |
| | `BeamGroupInter` (InterEnsemble) | beams that share stems; `checkBeamGroups` (REDUCTION epilog), `includeBeam`; disabled in overlap detection |
| **Flags** | `AbstractFlagInter` → `FlagInter`, `SmallFlagInter` | one or several flags (grace flags for small) |
| **Ledgers** | `LedgerInter` | ledger line; deleted when no head/ledger remains (exempt from weak purge) |
| **Clefs** | `ClefInter` (Pitched) + `ClefKind` | clef shape+line; frozen after HEADERS |
| **Keys** | `KeyInter` (Pitched, Ensemble), `KeyAlterInter` (AlterInter) | key signature and its alters (`KeyAltersRelation`) |
| **Times** | `AbstractTimeInter` (`defaultTimes` whitelist, `isSupported`) → `TimeWholeInter` (single symbol), `TimePairInter` (Ensemble of 2 `TimeNumberInter`), `TimeCustomInter` (user-populated); `AbstractNumberInter` → `TimeNumberInter`, `MeasureCountInter`, `NumberInter` (temporary, resolved by DnD context) | see `steps-grid-headers.md` §9 |
| **Bars / brackets** | `AbstractStaffVerticalInter` → `BarlineInter`, `BracketInter`; `AbstractVerticalConnectorInter` → `BarConnectorInter`, `BracketConnectorInter`; `StaffBarlineInter` (final class, Ensemble of `BarlineInter`s, logical barline for one staff); `BraceInter`; `RepeatDotInter` | one `BarlineInter` **per staff**, joined by connector inters |
| **Slurs/ties** | `SlurInter` | slur or tie; `SlurHeadRelation` L/R; cross-system `setExtension(side)`; `checkStaffTie`; `Impacts` |
| **Articulation / technique** | `ArticulationInter`, `OrnamentInter` (+`TremoloInter`), `FermataInter` (+ deprecated `FermataArcInter`/`FermataDotInter`), `ArpeggiatoInter`, `AbstractPauseInter` → `BreathMarkInter`, `CaesuraInter`, `FingeringInter`, `FretInter`, `PluckingInter`, `PlayingInter`, `BowInter` (AbstractDirection), `TechnicalHelper` | fingering/fret/plucking/dynamics implement `StringSymbolInter` (a symbol that can be mistaken for text — drives the Word-vs-symbol rule in `detectOverlaps`) |
| **Dynamics / direction** | `DynamicsInter` (StringSymbol), `AbstractDirectionInter` → `PedalInter`, `WedgeInter`, `BowInter`; `OctaveShiftInter`; `SegmentInter` (line segment inside wedge/ending); `EndingInter`; `MarkerInter` (coda/segno/D.C./D.S.) | |
| **Multi-measure / repeats** | `MultipleRestInter` (+`VerticalSerifInter`, `MeasureCountInter`), `MeasureRepeatInter`, `SimileMarkInter` (legacy, kept only to convert old `.omr`) | |
| **Tuplets** | `TupletInter` | no staff at creation (between staves) |
| **Text** | `WordInter` (implements OCR `Word`) → `ChordNameInter`, `LyricItemInter`, `MusicWordInter` → `BeatUnitInter`; `SentenceInter` (Ensemble of words; role) → `LyricLineInter`, `MetronomeInter`, `RehearsalInter` | text-role/OCR details in `text-ocr-tesseract.md`; edit tasks in §8 |
| **Misc** | `ClutterInter` (training samples), `Inters` (comparators + utilities: `byAbscissa/byReverseGrade/byBestGrade/membersFirst/…`, `computeMeanContextualGrade`), `InterPair`/`InterPairPredicate`, `InterVisitor`/`AbstractInterVisitor`/`VisitableInter` | |

## 6. Ids, index, persistence

### 6.1 `InterIndex` (`omr\sig\InterIndex.java`) — `BasicIndex<Inter>`

Sheet-level (all systems). **The id counter is `sheet.getPersistentIdGenerator()` — the same `AtomicInteger` the `GlyphIndex` weak index uses** (`GlyphIndex.java:256`, `InterIndex.java:83`), so inter ids and persistent-glyph ids come from one sequence. `register` assigns a new id only when `id == 0`; `insert` throws `IllegalArgumentException("Entity has no ID")` on id 0; `remove` drops by id. `publish(inter)` posts an `EntityListEvent` via `SwingUtilities.invokeLater`, **skips removed inters** ("would lead to invalid ID"). VIP: constant `vipInters` (comma-separated ids) + `inter.setVip(true)` ⇒ extra `logger.info("VIP …")` lines throughout the SIG code. Entity service (`InterService`) only when `OMR.gui != null`.

### 6.2 `SigValue` (`omr\sig\SigValue.java`, 501 lines) — the JAXB shape of a SIG

`@XmlRootElement("sig")`: `<inters>` (`@XmlElementRefs` listing every **concrete** inter class — 72 entries, alphabetical, "No abstract!") + `<relations>` of `RelationValue{source id, target id, relation}` (58 `@XmlElementRef`s). `SIGraph` itself is `@XmlJavaTypeAdapter(SigValue.JaxbAdapter)`: marshal copies vertices/edges; unmarshal creates a hollow `SIGraph(sigValue)`; `afterReload(system)` later calls `populateSig` (insert inters into index, then resolve relations by id — an exception on one relation is `logger.error`d and **that relation is dropped**, `:310-318`), then `Staff.StaffHolder` replacement, then `upgradeInters()` (per-inter `upgradeOldStuff` using `Versions.getUpgrades(sheet version)`; sets `stub.setUpgraded(true)`).

⭐ **Adding a new Inter or Relation class requires editing `SigValue`** (both lists), plus `InterVisitor` (if it needs dispatch) and `InterFactory` (if classifier-created). Forgetting `SigValue` silently loses the class on save/load. (Marshalling also logs `inter.referencing.a.non.registered.glyph` / `marshalling.inter.with.no.sig` from `AbstractInter.beforeMarshal`.) Format details in `persistence-omr-format.md`.

### 6.3 Where relations/exclusions come from (producers)

`insertExclusion(s)`/`insertSupport` callers: `BeamsBuilder`, `ClefBuilder`, `LedgersBuilder`, `ChordsBuilder`, `NoteHeadsBuilder`, `HeadStemsCleaner`, `SymbolsBuilder`, `TimeBuilder`, `BeamGroupInter`, and 10 sites in `SigReducer`. Raw `addEdge`: `PeakGraph`/`BarsRetriever` (bars), `StemsRetriever`/`HeadLinker`/`BeamLinker` (stem links), `ChordsBuilder`, `ChordSplitter`, `KeyBuilder`, `DotFactory`, `SymbolsLinker`, `EndingsBuilder`, `SlotsRetriever`/`TupletGenerator`, …

## 7. The check framework — `omr\check\*` (9 files)

Purpose: score a **candidate** (stem seed, ledger stick) as a weighted product of simple measurements, and show the breakdown in a GUI board. **Used only by `StemChecker` (`sheet\stem`) and `LedgersBuilder`** (+ `StemSeedsStep`/`LedgersStep` boards); the SIG's other inter grades use bespoke `GradeImpacts`.

- `Check<C>` (abstract): `name`, `description`, `low`/`high` (`NamedDouble`, configurable constants), `covariant` (higher better) / contravariant, `Failure`. `getValue(C)` abstract; **`pass`** (`Check.java:244`): linear map of the value onto a grade in [0,1] between `low` and `high` (covariant: `<low` ⇒ 0, `≥high` ⇒ 1; contravariant mirrored); an exception ⇒ grade 0 + warn.
- `CheckSuite<C>`: ordered checks with **weights**: `w>0` normal, **`0` = pure constraint** (zero grade kills the suite but doesn't enter the mean), **`-1` = run for side-effects only, no grade impact** (`CheckSuite.java:39-47`, used by `StemChecker.SeedCheckSuite` for `CleanCheck` at BEAM_SIDE profile, `StemChecker.java:668`). Thresholds default `Grades.minInterGrade`/`goodInterGrade`. `pass`: `grade = Π gradeᵢ^wᵢ`, `final = grade^(1/Σw) × intrinsicRatio` (`:340`) — same weighted geometric mean as `GradeImpacts`. `getImpacts(checkable)` ⇒ `SuiteImpacts.newInstance` (names/weights arrays + per-check grades, then `setGrade`), `null` on exception.
- Examples: `StemChecker.SeedCheckSuite` weights `Slope 1, Straight 1, Length 2, Clean 2|-1, Black 1, BlackRatio 1, Gap 5` (`:661-672`); `LedgersBuilder.LedgerSuite` `MinThickness 0.5, MaxThickness 0, MinLength 4, Convexity 2, Straight 1, LeftPitch 0.5, RightPitch 0.5` (`:875-881`), one suite per interline (`suites.getSuite(interline)`).
- GUI: `CheckBoard<C>` (a `Board` that applies a suite to the selected object, `applySuite`, hides itself on null), `CheckPanel<C>` (grid of per-check value/grade; green/orange/red colors; header "Grade [0 .. 0.8]"). Deep UI → `ui-swing.md`.
- `Failure(comment)` — constants like `new Failure("Stem-TooShort")`.

## 8. The edit model — `omr\sig\ui\*` (53 files; shape only)

### 8.1 Layers

```
GUI event (menu / DnD / editor / key) ──► InterController.<action>()        [@UIThread, sheet-level, sheet.getInterController()]
    └─ new CtrlTask(opKind, name, options){ build(); publish(); firstImpactedStep() }.execute()   [SwingWorker-like, background]
         ├─ build():   seq ← UITaskList of UITasks  (inter.preAdd/preEdit/preRemove, RemovalScenario, removeConflictingRelations …)
         ├─ perform:   UNDO ⇒ seq.performUndo() (REVERSE order) ; DO and REDO ⇒ seq.performDo()   (InterController.java:2449-2453)
         ├─ publish(): InterIndex/GlyphIndex selection events
         ├─ epilog():  DO ⇒ stub.setModified(true); then for steps firstImpactedStep()..latestStep ⇒ step.impact(seq, opKind)
         └─ succeeded() [EDT]: DO && !cancelled && !NO_HISTORY ⇒ history.add(seq); refreshUI()
```

- `UITask` (`UITask.java`): `actionName`, `sheet`, `sig`; abstract `performDo()` / `performUndo()` (**redo = performDo again**, there is no `performRedo`); `OpKind {DO, UNDO, REDO}`.
- `UITaskList`: ordered tasks + `Option` set (`NO_HISTORY`, `VALIDATED` = user already confirmed) + `cancelled`; `getInters(classes…)`, `getRelations(classes…)`.
- `TaskHistory` (package-private): `List<UITaskList>` + `cursor` ("sequence just done"); `toUndo` returns `sequences[cursor--]`, `toRedo` returns `sequences[++cursor]`; `clearHistory()` on the controller.
- `CtrlTask.firstImpactedStep` (`:2494`): collects the classes of inter/relation/`SystemMergeTask` in the sequence; first `OmrStep` (enum order) whose `isImpactedBy(class)` is true. Steps with non-empty `impactingClasses`: `MeasuresStep` (`StaffBarlineInter`), `RhythmsStep`, `PageStep`, `LinksStep`/`TextsStep` (words/sentences/lyrics). `impact(seq, opKind)` re-runs the minimal stack/page/chord processing.

### 8.2 Task catalog

| Task | Base | `performDo` / `performUndo` |
|---|---|---|
| `InterTask` | `UITask` | abstract; holds `inter`, `initialBounds`, `links` (copy) |
| `AdditionTask(sig, inter, bounds, links)` | InterTask | `setBounds`; `sig.addVertex`; `link.applyTo(inter)` each / `inter.remove()` — ⚠️ iterates `links` unguarded (null ⇒ NPE if constructed with null links) |
| `RemovalTask(inter[,links])` | InterTask | snapshot `inter.getLinks()` if null, `inter.remove(false)` / re-add vertex + re-apply saved links |
| `EditingTask(editor, links, unlinks)` | InterTask | `editor.finalDoit()`, apply links (drop those that fail), remove unlinks, publish / inverse using `editor.undo()` |
| `LinkTask`/`UnlinkTask` | `RelationTask` | `sig.addEdge`/`removeEdge` (+ publish) |
| `ConnectionTask.ConnectTask/DisconnectTask` | `UITask` | `SlurInter.setExtension(RIGHT/LEFT)` across **systems** (only `Kind.SLUR_CONNECTION` exists) |
| `TieTask`, `ChordVoiceIdTask`, `NumberValueTask`, `TimeValueTask`, `WordValueTask`, `WordAttributesTask`, `SentenceRoleTask`, `SentenceAttributesTask` | InterTask | value/attribute swaps with old/new for undo |
| `GlyphsAdditionTask` / `GlyphsRemovalTask` | `UITask` | glyph index changes accompanying inter removal/addition (`rebuildGlyphs`) |
| `StackTask`, `PageTask` | `UITask` | on-demand rhythm reprocess (`reprocessStackRhythm/PageRhythm`, `NO_HISTORY`) |
| `SystemMergeTask`, `SystemIndentTask` | `UITask` | merge two systems; toggle "starts a new movement" flag |

`RemovalScenario` (`:48`): for each requested inter, `inter.preRemove(cancel)` (polymorphic: may add related inters or ask for confirmation unless `VALIDATED`); ensembles are expanded to ensemble + members, a *member* puts its ensemble on a `watched` list; at the end any watched ensemble left with no members is removed too; tasks emitted **ensembles first** (sorted `membersFirst` reversed) then plain inters.

### 8.3 `InterController` API (2691 lines; each public method builds one `CtrlTask`)

`addInter` (`:232`; for a head replacing a head it salvages `AugmentationRelation`/`SlurHeadRelation`/chord, runs `removeCompetitors` = delete any inter on the same glyph, then `inter.preAdd`), `removeInters`, `editInter` / `editObject`, `link` / `linkMultiple` / `unlink` / `connect`, `assignGlyph`, `addText`, `buildKey`, `changeNumber/Time/Word/Sentence/Metronome/VoiceId…`, `mergeChords`, `splitChord`, `mergeSystem`, `toggleIndentation`, `toggleTie`, `reprocessPageRhythm/StackRhythm`, `undo` (an active `ObjectEditor` swallows the undo: it just cancels the editing, `:2316-2331`), `redo`, `canUndo/canRedo`, `clearHistory`. Staff for a new inter: `determineStaff` (link-based, then proximity; constants `useStaffLink`, `useStaffProximity`, `gutterRatio` 0.33, else prompt) + `StaffSelection`.

`removeConflictingRelations` (`:1966`) is where the **single-source/single-target flags are enforced for manual links**: for `isSingleSource` all existing same-class edges *into* the target are unlinked; for `isSingleTarget` all same-class edges *out of* the source (unless the source is new), with special cases for `SlurHeadRelation` (per L/R side + disconnect slur extension), `ChordWedgeRelation` (per side) and an augmentation dot allowed on both mirrored heads.

### 8.4 Editing/DnD objects (shape only)

`InterEditor` (extends `ObjectEditor`): handles + `InterTracker`; lifecycle `doit()` (clears the glyph link: "inter has moved, link to its glyph is no longer valid", `InterEditor.java:170-182`; updates ensemble bounds) → `endProcess()` ⇒ `InterController.editInter` if `hasMoved` → `Inter.preEdit` builds `EditingTask` (+ subclass extras, e.g. `HeadInter` adds `AdditionTask`s for needed ledgers); `undo()` restores `originalGlyph`. `DefaultEditor` (one global move handle), `HorizontalEditor`. `InterDnd` (ghost dragged from `ShapeBoard`, may cross systems until dropped), `InterTracker` (live rendering of ghost + dynamic links). Boards/menus: `InterBoard`, `ShapeBoard` (2034 lines), `ShapeShortcuts` (2-key shape shortcuts), `InterMenu/InterListMenu/ChordListMenu/GlyphListMenu`, `RelationVector`/`RelationAction` — see `ui-swing.md`. `InterService` = `EntityService<Inter>` (selection; `getMostRelevant` = `membersFirst`-sorted first; purges removed inters from its basket).

## Cross-subsystem dependencies

- → `architecture-and-pipeline.md`: REDUCTION / LINKS steps call `SigReducer`; `OmrStep.impact/isImpactedBy` routing; shared `Sheet.getPersistentIdGenerator`.
- → `steps-stems-beams-heads-ledgers.md`: builders create `HeadInter/StemInter/BeamInter/LedgerInter`, `HeadStemRelation/BeamStemRelation` etc. and the first exclusions; `StemChecker`/`LedgersBuilder` use the check framework; `BeamLinker.allowSmallHeadOnStandardBeam`.
- → `steps-curves-symbols-links.md`: `InterFactory.doCreate` (classifier → inter), `SymbolsBuilder`, `SymbolsLinker` (adds Chord*/Fermata*/… support relations), `DotFactory`, `ResidualClefBuilder`/`ResidualBeamBuilder`, `BasicTimeColumn`.
- → `steps-grid-headers.md`: bar/bracket/clef/key/time inters, `ClefKeyRelation`, `TimeTopBottomRelation`, frozen header inters, `Staff.getHeaderInters`.
- → `classifier-and-shapes.md`: `Shape`, `Evaluation.grade`, `Grades`.
- → `rhythm-measures-voices.md`: `AbstractChordInter`, `Rhythm` relations (`SameTime/SeparateTime/NextInVoice/SeparateVoice`), `RhythmsStep`/`MeasuresStep` impact.
- → `persistence-omr-format.md`: `SigValue`, `Double3Adapter`, `@XmlIDREF` glyph/staff references, `upgradeOldStuff`.
- → `score-and-musicxml-export.md`: exporters walk inters via `InterVisitor` / chord & note accessors (not covered here).
- → `text-ocr-tesseract.md`: `WordInter`/`SentenceInter`/`LyricLineInter`/`ChordNameInter` roles.
- → `ui-swing.md`: all `sig\ui` widgets, `CheckBoard/CheckPanel`, `Board`, selection services.
- → `constants-and-params.md`: `Grades`, `SigReducer`/relation `Constants` (every coefficient above is a `ConstantSet` entry overridable by `-constant`).
- → `book-sheet-model.md`: `SystemInfo.getSig`, `Staff`, `Part`, `Page`, `SheetStub.setModified/getLatestStep`.

## Non-obvious gotchas

- ⭐ **Competing inters coexist until `reduceExclusions`**: `SIGraph.inters(...)` returns *all* candidates (incl. losers) at any step before REDUCTION/LINKS — never assume a unique interpretation mid-pipeline.
- ⭐ **Contextual grades are never recomputed globally by themselves**: they are stale until someone calls `contextualize()`/`computeContextualGrade`; `getBestGrade()` silently returns the *stale* ctx grade if one was ever set.
- ⭐ **Unsupported inters die at ctx < 0.5 even though intrinsic ≤ 0.8** (`minContextualGrade` not scaled). Raising a builder's intrinsic grade is rarely the right fix; adding/adjusting a `Support` coefficient is.
- ⭐ **Support coefficients are huge on purpose** (stem boost from heads = 10, from beams 3-10): contribution = `partner.intrinsic × coeff × relationGrade`, e.g. one good head (0.7) on a stem with relation grade 0.8 ⇒ `c = 0.7×10×0.8 = 5.6` ⇒ a 0.4 stem becomes `6.6×0.4/(1+5.6×0.4) ≈ 0.81`.
- ⭐ **Insertion order of ids defines edge direction for symmetric relations** (`insertExclusion/Support` always lower id → higher id). A relation class with a *directional* meaning (head→stem) must be added with `addEdge(source,target,…)` explicitly, not `insertSupport`.
- ⭐ **`insertExclusion`/`insertSupport` silently refuse** (return `null`) when the opposite kind already links the pair; callers that dereference the result NPE.
- ⭐ **Header inters are exempt** from overlap detection (`getHeadersInters`), so clef/key/time conflicts must be settled in their own builders (`ClefBuilder.selectClef`, `TimeBuilder.settleConflicts`), not by the reducer.
- ⭐ **`remove()` vs `sig.removeVertex()`**: only `inter.remove()` is legal; `removeVertex` throws. `remove(true)` can delete an *ensemble* when its last member goes (and members with it).
- ⭐ `getAllEnsembles()` may return the shared immutable `emptySet()` — never mutate the result without checking (`AbstractInter.remove` mutates it only when non-empty).
- ⭐ **Undo of a removal re-adds the same Java object** (`added()` resets `removed`), re-applying links snapshotted at `performDo` time; any code holding a reference across undo/redo sees the same instance.
- ⭐ `SIGraph.getPartitions` **sorts its argument in place** and is exponential in exclusive partners.
- ⭐ GUI relation cardinality (`isSingleSource/Target`) is **advisory for engine code**, enforced only in `InterController.removeConflictingRelations`.
- ⛔ **`TaskHistory.add` leaves stale redo entries** (`TaskHistory.java:60-73`): it inserts at `cursor+1` then truncates with `for (i = cursor+1; i < size; i++) sequences.remove(i)` — removing while incrementing skips every other element. With ≥ 2 undone sequences, a new action leaves some of them behind (e.g. `[A,B,C]`, cursor 0 → add X ⇒ `[A,X,C]`): `canRedo()` is then true and Redo replays a stale `C` after `X`. (Hand-back #1)
- ⛔ **`CtrlTask.epilog` only marks the sheet modified on `DO`** (`InterController.java:2470-2472`); UNDO/REDO never call `setModified`. After a save, an undo changes the SIG without marking the stub modified ⇒ may not be saved / no "unsaved" prompt. (Hand-back #2; verify `SheetStub.setModified` callers — U3)
- ⛔ **`Check.failure` is dead**: the `Failure redResult` ctor argument is stored (`Check.java:60,121`) but never used; `pass()` javadoc ("records this failure in the checked object", `:236-238`) and `Checkable.addFailure` are not implemented — **nothing implements `Checkable`**. `CheckSuite.pass` javadoc says "stopping at the first test with red result" but the loop always runs every check (`:318-337`). `CheckResult` javadoc mentions a RED/YELLOW/GREEN flag that does not exist. (Hand-back #3, low)
- ⛔ **`SigReducer.ReductionAdapter.deleted/reduced` are write-only**: the adapters add purge results to *their own* fields (`SigReducer.java:2602-2604`, used e.g. `:2455`) while `reduce()` declares **local** `deleted`/`reduced` (`:2046-2047`) for its loop condition and returned `allRemoved`. Effect: inters purged inside `checkConsistencies` are not reported by `reduce()`'s return value and never keep the epoch loop alive (return value is unused by `reduceFoundations/Links`, so currently benign; the adapter sets also grow without bound per call). (Hand-back #4, low)
- ⛔ **`SIGraph.reduceExclusions` ignores `isFrozen()`** (`:1266-1289`): a frozen inter that is the *weaker* end of some exclusion is deleted. Protection currently relies on (a) header inters never being given overlap exclusions, (b) `analyzeFrozenInters` (LINKS only) deleting the *other* side first, and (c) `deleteWeakInters` skipping frozen. Contradicts `Inter.freeze()` doc ("cannot be deleted even by a conflicting instance with higher grade"). (Hand-back #5)
- ⛔ **`SameVoiceRelation` is dead and unpersistable**: no `new SameVoiceRelation` anywhere, and it is absent from `SigValue.RelationValue` refs (`SigValue.java:409-465`) — instantiating it would silently vanish on save. (Hand-back #6, low)
- ⛔ **`SIGraph.excludeSig` re-points inters at the old sig before removing them** (`:431-437`) — the comment-less `inter.setSig(oldSig)` is a no-op unless the inters were previously re-homed; suspicious copy of `includeSig`. See U6. (Hand-back #7, unverified)
- ⛔ **`AbstractInter.decrease`/`isGood`/`getBestGrade` unbox a nullable `Double`** (`:385`, `:1094`, `:526`): NPE for inters created with a null grade (ensembles/`CompoundNoteInter`/`NumberInter` before assignment). Low; callers appear to guarantee non-null. (Hand-back #8, low)
- ⛔ **`Link.byReverseGrade` casts every `relation` to `Support`** (`Link.java:47-52`) — `ClassCastException` if a non-support (e.g. `Containment`, `Rhythm`, `BarGroupRelation`) link is ever sorted with it. (Hand-back #9, low)
- Minor: `AbstractHorizontalInter` is a concrete (non-abstract) class despite its name; `SIGraph.addEdge` is overridden only "to set a break-point"; `SigListener.vertexAdded/Removed` are empty (all logging commented out).

## UNCLEAR — needs verification

- **U1.** Order/timing: exactly which steps first create the bulk of `Exclusion`s (`NoteHeadsBuilder`, `BeamsBuilder`, `SymbolsBuilder`) vs those only created at reduction (`detectOverlaps`, `analyzeChords`) was identified by caller counts only, not traced per builder.
- **U2.** Whether a frozen inter can be weaker end of an exclusion in practice during REDUCTION (§3.3 ⛔): header inters are exempt from `detectOverlaps` and from `checkFrozens` in foundations, but `ClefBuilder`/`KeyBuilder`/`TimeBuilder` insert their own exclusions *before* `freezeHeaders`; whether any survive to REDUCTION involving a frozen inter was not checked.
- **U3.** Whether `SheetStub.setModified` is also triggered indirectly on UNDO/REDO (e.g. via `EntityService`/step `impact`) — only the `CtrlTask.epilog` site and absence of other `sig\ui` callers were verified.
- **U4.** `MusicWordInter`: has `@XmlRootElement("music-word")` but is **not** in `SigValue`'s inter list and no `new MusicWordInter` exists (only subclass `BeatUnitInter`, which *is* listed); whether a plain `music-word` can round-trip through the `WordInter` ref was not tested. `CompoundNoteInter` is correctly transient (never in SIG).
- **U5.** Per-relation `isSingleSource/Target` values marked `?` in §4.2 are those whose method bodies did not match a simple `return true/false` pattern (e.g. return a field or condition); `ChordSyllableRelation`, `OctaveShiftChordRelation`, `ChordArpeggiatoRelation` (source), `ChordWedgeRelation` (source), `BeamRestRelation`, `EndingSentenceRelation` (target) need a direct read.
- **U6.** `SIGraph.excludeSig` / `includeSig` call sites (system merge/split in `SystemInfo`/`SystemMergeTask`) were not read; whether `excludeSig`'s `setSig(oldSig)` is intentional is unknown.
- **U7.** `AbstractStemConnection`, `BeamStemRelation`, `HeadStemRelation.checkRelation/getStemPortion/isInvading`, `SlurHeadRelation`, `ChordSyllableRelation` internals (geometry thresholds, profile handling) were not traced; coefficient values in §4.2 are `ConstantSet` defaults and may be overridden per run.
- **U8.** Per-class `Impacts` weights other than `AbstractBeamInter`/`HeadInter`/`AbstractConnection` (Slur, Wedge, Ending, Segment, bar/bracket) were not read.
- **U9.** `InterController` bodies not read: `assignGlyph`, `addText`, `changeSentence` (`:711-936`), `mergeChords/splitChord/mergeSystem`, `rebuildGlyphs/reduceGlyphs` (glyph bookkeeping on removal), `determineStaff` heuristics.
- **U10.** `InterDnd`, `InterTracker`, `InterMenu`, `RelationVector`, `ShapeBoard`, `ShapeShortcuts`, `InterBoard`, `ChordListMenu` (1084 lines) were only classified from Javadoc/first lines; real behavior is for `ui-swing.md`.
- **U11.** Provenance: only the commits cited (`8a0bb42d5`, `2820aa36b`, `a8a008df8`, `54dd5420e` — each verified with `git branch -r --contains` on `upstream/development`, `origin/development` and `origin/reprise`) were checked. **No claim** about which other SIG code is fork-only vs upstream — use `git log -S`/`blame` per item.
- **U12.** The 2^k cost of `getPartitions` has no observed worst case; typical partner exclusion counts (e.g. many stems on a head) are bounded by the stem hack but not measured.

---
*Authoring basis:* read in full — `omr\sig\SIGraph`, `GradeImpacts`, `GradeUtil`, `InterIndex`, `SigListener`, `SigValue` (inter/relation ref lists + adapter), `omr\check\Check`, `CheckSuite`, `SuiteImpacts`, `CheckResult`, `Failure`, `Checkable`, `CheckBoard`; `sig\relation\Relation`, `Support`, `Exclusion`, `NoExclusion`, `Containment`, `Link`, `SupportImpacts`, `Rhythm`; `sig\inter\EnsembleHelper`; `sig\ui\UITask`, `UITaskList`, `TaskHistory`, `InterTask`, `AdditionTask`, `RemovalTask`, `LinkTask`, `RelationTask`, `EditingTask`, `ConnectionTask`, `RemovalScenario`, `InterService`. Read in the relevant part — `sig\SigReducer` (class head, `analyzeChords`, `analyzeFrozenInters`, `checkAbnormals`, `detectOverlaps`, `excludeOverlap`, `reduce`, `reduceFoundations/Links`, `relinkHeads`, `stemHasSingleHeadEnd`, `compatible`, both adapters, constants; other `check*`/ledger methods from Javadoc only); `sig\inter\AbstractInter` (fields, ctors, `contains`, `freeze`, `getAllEnsembles`, `getBestGrade`, `increase/decrease`, `isGood`, `overlaps`, `preAdd/preEdit/preRemove`, `remove`, `increaseGrade`, `getGoodGrade`), `Inter` (interface surface), `Inters` (comparator list), `InterEditor`, `HeadInter.Impacts`, `AbstractBeamInter.Impacts`; `sig\relation\AbstractConnection` (impacts), `HeadStemRelation` (head), coefficient constants of all `*Relation.Constants` (grep) and class/extends/`isSingle*`/XML-name tables of all 97 inter + 68 relation files (script); `sig\ui\InterController` (class doc, `addInter`, `removeConflictingRelations`, `removeInters`, `undo/redo`, `CtrlTask`); `glyph\Grades`; `util\BasicIndex` (register/insert/publish); `sheet\symbol\InterFactory` (`doCreate` head); `sheet\symbol\LinksStep`, `step\ReductionStep`; `sheet\stem\StemChecker`/`sheet\ledger\LedgersBuilder` (suites only); `sheet\Staff.getHeaderInters`. Skimmed from first-line Javadoc only — the other 80+ concrete inter classes and `sig\ui` widget classes. Git checks: 4 commits via `git log -S` + `git branch -r --contains`. **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
