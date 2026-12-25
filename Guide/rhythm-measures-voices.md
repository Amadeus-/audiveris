# Audiveris — Steps MEASURES / RHYTHMS (measures, time slots, voices, tuplets) + the PAGE-step measure fixer

> **What this file is.** Scope: the domain of the **MEASURES** and **RHYTHMS** steps — everything in `omr\sheet\rhythm\` (`MeasuresStep`/`MeasuresBuilder` → `Measure`/`MeasureStack`/`PartBarline`; `RhythmsStep` → `PageRhythm` → `StackRhythm` → `MeasureRhythm`; `Slot`/`SlotsRetriever`; `Voice`/`Voices`/`VoiceDistance`/`ChordsMapper`/`ChordPair`/`SlotVoice`; `TupletsBuilder`/`TupletGenerator`; `MeasureFiller`) **plus** the two `omr\score\` classes that post-process measures (`MeasureFixer`, `TimeSignatureFixer`), called from the PAGE step. How measures, time slots, voices and tuplets are derived from chords + barlines, and how measure ids/specials (pickup, repeat halves, cautionary, multi-rest) are assigned. Step dispatch/lifecycle is in `architecture-and-pipeline.md`; the score/export side (`Score`, `ScoreReduction`, `PartwiseBuilder`) is in `score-and-musicxml-export.md`. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified (read in full) for everything cited with `path:line`; inherited `sig\inter` chord/beam methods and `SystemInfo` stack bookkeeping were *not* read (see footer + `## UNCLEAR`). Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`. Code style in this tree: Allman braces + `//-----//` method banners. **Boundary note:** `MeasureFixer`/`TimeSignatureFixer` physically live in `omr\score\` but are *measure-domain* logic; they are documented **here** (§9, §10) and only cross-referenced from the score/export file.

## 0. 60-second orientation

- **Pipeline position** (`omr\step\OmrStep.java:57-76`): … `TEXTS` → **`MEASURES`** → `CHORDS` → `CURVES` → `SYMBOLS` → `LINKS` → **`RHYTHMS`** → `PAGE`. So measures exist *long before* chords/rhythm; rhythm runs **after** `LINKS` (needs FRAT inters: Flags, Rest chords, Augmentation dots, Tuplets); `PAGE` (`MeasureFixer`) runs after rhythm and is what finally **numbers** measures.
- **Object model** (geometry vs time):
  - `Measure` = one **part** × one bar interval (`sheet\rhythm\Measure.java`), holds clefs/keys/times/chords/flags/tuplets/dots/voices.
  - `MeasureStack` = vertical stack of the `Measure`s of **all parts** of one system for the same bar interval (`MeasureStack.java:109`); owns **system-level** `Slot`s, ids, expected/actual duration, repeats, `special` flag.
  - `Slot` = vertical time slice; **three flavors share one class tree**: stack-level `Slot` (persisted), `MeasureSlot` (narrow/wide, transient), `CompoundSlot` (wide⊃narrow, transient) — `Slot.java:71,638,678`.
  - `Voice` = ordered chords of one measure with an id 1–12 (`Voice.java:66`); persisted as `slots: slotId → SlotVoice{chord, BEGIN|CONTINUE}`.
- **MEASURES call order:** per system `new MeasuresBuilder(system).buildMeasures()` (`MeasuresStep.java:144`): `buildGroups` per staff → `enforceSystemConsistency` → `buildStaffBarlines` → `buildPartMeasures` per part → `emptyCourtesyMeasure` (`MeasuresBuilder.java:169-189`); then `doEpilog`: `page.numberMeasures()` (raw 1..N ids, `MeasuresStep.java:124-134`).
- **RHYTHMS call order:** `RhythmsStep.doit` → per page `new PageRhythm(page).process()` (`RhythmsStep.java:186-194`) → `populateTimeSignatures` → `populateFRATs` → `processRanges` → per stack `new StackRhythm(stack).process(range.duration)` → per measure `new MeasureRhythm(measure).process()` → stack slots → `Voices.refineSystem(system)` (`PageRhythm.java:245-295`).
- **PAGE (measure part):** `PageStep.doProcessPage` → `ScoreReduction` → **`new MeasureFixer().process(page)`** → slurs → lyrics → `Voices.refinePage(page)` (`step\PageStep.java:224-254`). **This is where final page-based measure ids, pickup/repeat-half/cautionary/multi-rest flags are decided.**
- ⭐ **Rhythm is verification, not search.** `PageRhythm` Javadoc (`:64-67`): older versions "tried very hard to play with FRATs as adjustment variables… endless computations… no practical results"; now it only *checks* each stack's time correctness. Measures that don't add up are flagged `abnormal`, not repaired.
- ⭐ **Sequential, not parallel** (`PageRhythm.java:69-71`): system after system, stack after stack, "because of impact of potential key-sig changes on the following systems".
- ⭐ **Implicit tuplets are OFF by default** (`ProcessingSwitches.java:271` `implicitTuplets = false`); the whole 3/2-ratio machinery (§7) only runs when the per-book/sheet switch is on.

## 1. MEASURES — `MeasuresStep` / `MeasuresBuilder`

`MeasuresStep extends AbstractSystemStep<Void>` (`MeasuresStep.java:57`): `doSystem` (`:139-145`) builds the measures; `doEpilog` (`:124-134`) numbers them; `impact(UITaskList, OpKind)` (`:162-239`) handles **interactive** barline add/remove; `isImpactedBy` = only `StaffBarlineInter` (`:69-72,262-266`).

### 1.1 Barline groups → StaffBarlines → PartBarlines → Measures

1. `buildGroups(staff.getBarlines())` (`MeasuresBuilder.java:114-138`): walk a staff's `BarlineInter`s; chain consecutive ones linked by **`BarGroupRelation`** (set in GRID `BarsRetriever.groupBarlines`, double-bar gap ≤ 0.75 I) into a `Group` (private `ArrayList<BarlineInter>` + center + **deskewed** center, `:648-703`).
2. `enforceSystemConsistency` (`:368-436`): cluster all groups of all staves into `Column`s by **deskewed abscissa**, `canJoin` if `|dx| ≤ maxShift` = `StaffBarlineInter.getMaxStaffBarlineShift()` (`:382`). Per column, `groupCount < staffCount` (tablatures excluded, `:412`) ⇒ **vote**: minority (`groupCount < staffCount-groupCount`) → `column.delete()` (removes the barlines from the SIG, `:495-506`); majority → `column.expand()` (synthesizes the missing `BarlineInter`s on the staves that lack one — shape THIN if `thins ≥ thicks`, mean width, `Grades.intrinsicRatio`, **frozen**, `:525-587`); **tie ⇒ delete** (`:429-432`).
3. `buildStaffBarlines` (`:280-299`): for each top-staff group index `ig`, one `StaffBarlineInter(group)` per staff (`staffGroupsMap.get(staff).get(ig)` — assumes every staff now has the **same number** of groups). `staffBarsMap` ← `staff.getStaffBarlines()` (also picks up manually-created ones).
4. `buildPartMeasures` (`:199-269`) per `Part`, driven by the **first staff's** `StaffBarlineInter`s `topBars`:
   - `topSb.isStaffEnd(LEFT)` ⇒ **no Measure**; the bar is the part's *left* barline (`part.setLeftPartBarline`).
   - else `new Measure(part)` appended to the part; `system.getStacks()` is **grown on demand** (`while size <= im addStack(new MeasureStack(system))`, `:213-216`) — the stack list is created *by the first part* and merely indexed by later parts. ⇒ **all parts of a system must yield the same measure count** or stacks are ragged.
   - one `PartBarline` per bar index gathering `staffBarsMap.get(s).get(i)` for each part staff; becomes `measure.rightPartBarline` (or `part.leftPartBarline`).
   - **Back-to-back** (`topSb.isBackToBack()`, e.g. `:||:`): the same `PartBarline` is also remembered as `leftBarPending` and becomes the **left** barline of the *next* measure (`:219-222,237-240`).
   - Tail (`:250-268`): no barline at all, or last bar not `isStaffEnd(RIGHT)` ⇒ one extra `Measure` with no right barline (also the *cautionary*/header-only candidate).
5. `Measure`↔`MeasureStack` linkage: `measure.setStack`, `stack.addMeasure` (`:244-246`) which also widens `stack.left/right` from `measure.getAbscissa(side, staff)` (`MeasureStack.java:286-299`).

### 1.2 `emptyCourtesyMeasure` (`MeasuresBuilder.java:307-358`)

Last stack, only if its first measure has **no right barline** and `width < minStandardWidth` (**4.0 I**, `:637`): (a) if the stack has fewer measures than parts ⇒ **remove the stack** (`system.removeStack`); (b) else **delete every `HeadInter`** whose center lies in that stack (`head.remove()`) — a courtesy key/time at line end must not hold notes.

### 1.3 Interactive impact (`MeasuresStep.impact`)

Barline **removal** (or undo of addition): `stack.checkSystemSide(staffBarlines)` — if the barline is on a system side ⇒ just `removePartBarlines`; else **`stack.mergeWithRight(rightStack)` + `system.removeStack(rightStack)`**. Barline **addition**: system-side ⇒ `sideInsertBarlines`; inside ⇒ `stack.splitAtBarline(partBarlines)` then `leftStack.setExpectedDuration(stack.getExpectedDuration())` (`:223-230`). Always followed by `page.numberMeasures()` for **every** page of the sheet (`:235-237`). Merge/split bodies: `MeasureStack.java:1651-1679, 2115-2165`; `Measure.splitAt` `:2084`.

## 2. Data model details — `Measure`, `MeasureStack`

### 2.1 `Measure` persistent fields (`Measure.java:126-268`)
`abnormal`; `left-barline` / `mid-barline` / `right-barline` (`PartBarline`s — right exists on all but a system-end measure with no bar); `clefs` (ordered by `Inters.byFullCenterAbscissa`), `keys`, `timeSigs`, `rehearsals`, `headChords`, `restChords`, `flags`, `tuplets`, `augDots`, `repeatSigns` (+ deprecated `OLD_similes`, upgraded in `afterReload` `:508-514`), `voices`. All collections `@XmlIDREF` + `@Trimmable.Collection`. `addInter` (`:393-429`) is a Java-21 pattern `switch` that routes by inter class (chords also get `chord.setMeasure(this)`); **any other class logs `Attempt to use addInter()` and is dropped** (`:427`).

⭐ `getStandardChords()` returns a **fresh copy** (head+rest chords minus `SmallChordInter`, `:1424-1438`) — so callers (e.g. `SlotsRetriever.propagateRelationships :914-915` calling `removeAll`) may mutate it freely. `getStandardHeadChords()` additionally drops chords whose first note `isSmallHead()` (`:1448-1462`).

`addDummyMeasureRest(staff)` (`:316-383`) builds **fake** `RestChordInter`/`RestInter` (local classes, not in any SIG) so a dummy part (see `Part.createDummyPart`, used by `PartwiseBuilder.processSystem`) exports a measure rest; rest shape = `system.getSmallestMeasureRestShape()` (`:369`).

### 2.2 `MeasureStack` (`MeasureStack.java`)
- Persistent: `id` (page-based **Integer**, null until numbered), `left/right`, `special` (`SpecialMeasure`: `PICKUP, FIRST_HALF, SECOND_HALF, CAUTIONARY, MULTI_REST`, `:2229-2236`), `repeat` (EnumSet of `HorizontalSide`), `expected` / `duration` / `excess` (`Rational` via `Rational.JaxbAdapter`), deprecated stack-level `abnormal`, `tuplets` (stack-level **unassigned** `TupletInter`s, `:192-197`), `slots` (`:199-203`).
- **Id strings** (`getPageId :1043-1056`): `[X]<id>[C]` — prefix `X` for `SECOND_HALF` (`SECOND_HALF_PREFIX`), suffix `C` for cautionary; before numbering `S<systemId>M<n>`. `getScoreId(offset)` (`:1125`) = page id with the page offset added (used for the MusicXML `<measure number>`).
- `addInter` (`:245-261`): routes via `inter.getPart()` → `getMeasureAt(part).addInter`; a `TupletInter` with **no part yet** is parked in `stackTuplets` until its chords are known (also moved out of `stackTuplets` once placed).
- `filter(systemInters)` (`:602-636`): rough `[left,right]` test, then precise `measure.getAbscissa(LEFT,staff) < x ≤ getAbscissa(RIGHT,staff)` — **left-exclusive, right-inclusive**. The standard way to bucket system inters into stacks (used by `PageRhythm` for time sigs and FRATs, `MeasureFiller`).
- `getActualDuration` doc (`:158-171`): `ZERO` if no note/rest; the **expected** duration if only measure rests; else slot-based; `null` if timing failed.
- `getSlotsDuration()` (`:1174-1192`): max over slots/chords of `slot.timeOffset + chord.getDuration()` (ignores slots with null offset).
- `getCurrentTimeSignature()` (`:722-752`): walks back **within the page only** via `getPrecedingInPage()`; `Page page` is unused and a commented block shows the cross-page walk was abandoned (the Javadoc `:717` "looks up in preceding pages" is **stale**). Cross-page time is instead carried by `PageRef.lastTimeRational` (§3.2).
- `resetRhythm()` (`:1882-1888`): clears abnormal, excess, slots, actualDuration — **not** `expectedDuration`, **not** per-measure voices (that is `Measure.resetRhythm :1974-1987`).
- `mergeWithBelow/unmergeWith` (`:1610-1641, 2188`): system-merge support (stacks of the lower system become extra measures of the upper stack); explicitly *does not* recompute slots/durations ("done by reprocessPageRhythm").
- Dead/no-op: `connectTiedVoices()` (`:532-576`, body fully commented), `shorten(Rational)` (`:2029-2071`, body fully commented — **`MeasureFixer` calls it** at `MeasureFixer.java:351`, so the "shorten first half" step does nothing).

## 3. RHYTHMS — `RhythmsStep` and `PageRhythm`

### 3.1 `RhythmsStep` impact classification (`RhythmsStep.java:97-170, 204-328`)
- `forStack` (re-run just the stack): `AugmentationDotInter, BarlineInter, BeamHookInter, BeamInter, FlagInter, HeadChordInter, HeadInter, RestChordInter, RestInter, SmallBeamInter, SmallFlagInter, StaffBarlineInter, StemInter, TupletInter, MeasureStack` + relations `AugmentationRelation, BeamStemRelation, ChordTupletRelation, DoubleDotRelation, HeadStemRelation, NextInVoiceRelation, SameTimeRelation, SeparateTimeRelation, SeparateVoiceRelation`.
- `forPage` (re-run whole page): `AbstractTimeInter, BraceInter` (part merge/split), `SlurInter` (ties ⇒ voices), `TimeNumberInter`, `SystemMergeTask`.
- `whiteForStack` (**never** triggers): `SmallChordInter, GraceChordInter, HiddenHeadInter, HiddenStemInter` (`:141-148`; checked first in `isImpactedBy`, `:320-328`).
- Impact on a barline add/undo-remove also adds `stack.getNextSibling()` (`:263-271`) — splitting/merging touches two stacks. Stack re-run = `new PageRhythm(page).reprocessStack(stack)` which reuses `stack.getExpectedDuration()` (`PageRhythm.java:305-314`).

### 3.2 `PageRhythm.populateTimeSignatures` (`PageRhythm.java:141-237`)
Builds `ranges` = list of `Range{startSN, stopSN, ts, timeRational, duration}` (1-based **sequence number of the stack in the page**, deliberately *not* the stack id because ids can be renumbered/zero/duplicate, `:353-356`):
1. per system, for each stack, time sigs located by `stack.filter(systemTimes)`; each with non-null `getTimeRational()` is `stack.addTimeSignature(ts)` (→ the part-measure, `MeasureStack.java:326-338`) and starts a new range.
2. no TS at page start ⇒ `ranges.add(0, new Range(1, null))`.
3. first range without TS: walk **preceding pages of the same score** (`pageRef.getPrecedingInScore()`) for `lastTimeRational`; stop (info log, no value) when a preceding page has not reached `RHYTHMS` yet (`:208-215`).
4. `stopSN` of each range = next `startSN-1`; last range stops at the last stack; if the last range has a real TS the page records `setLastTimeRational` (for the *next* page).
- ⛔ If a range's `ts.getTimeRational()` is null the **whole page is skipped** (`return false`, `:184-188`) — no stack gets any rhythm. (Only reachable if `range.ts` was set, i.e. a ts with non-null rational was added; the null-rational ts is filtered earlier at `:159`, so practically dead.)
- ⭐ A range with `ts == null` and no earlier page leaves `range.duration == null` ⇒ `StackRhythm.process(null)` ⇒ `expectedDuration` null ⇒ voice/measure duration checks are **skipped** (`MeasureRhythm.finalCheck :280`) and `MeasureFixer` warns "No target duration for measures…please check time signatures" (`MeasureFixer.java:384-390`).

### 3.3 `populateFRATs` / `processRanges`
- FRAT classes (`PageRhythm.java:84-85`): `FlagInter, RestChordInter, AugmentationDotInter, TupletInter`; each system's FRATs sorted by abscissa then `stack.addInter` per stack (`:115-130`). (Heads/beams/chords arrived earlier via CHORDS/`MeasureFiller` etc.)
- `processRanges` (`:263-295`): iterates stacks with the current `Range`, `try { new StackRhythm(stack).process(range.duration) } catch (Exception) { warn }` (an exception in one stack never stops the page), advances the range when `sn == range.stopSN`, and after each **system** calls `Voices.refineSystem(system)` (§6.3).

## 4. Stack → measure rhythm (`StackRhythm`, `MeasureRhythm`)

### 4.1 `StackRhythm.process(expectedDuration)` (`StackRhythm.java:221-232`, `doProcess :122-144`)
`stack.setExpectedDuration` → `stack.resetRhythm()` → for every `Measure` of the stack: `new MeasureRhythm(measure).process()`; failure ⇒ `measure.setAbnormal(true)` (`stackOk &= …`; a failing stack just logs `no.correct.rhythm`) → `generateStackSlots()` → `readStackActualDuration()`.
- `generateStackSlots` (`:153-211`): collect **non-measure-rest** voices' chords of **all** measures keyed by `chord.getTimeOffset()` into a `TreeMap<Rational,…>` ⇒ one **stack `Slot`** per distinct time (`new Slot(++count, stack, chords)`, `setTimeOffset`), ids 1..n by time; then each voice gets `putSlotInfo(slot, new SlotVoice(chord, BEGIN))` and `voice.completeSlotTable()` fills `CONTINUE` entries where the previous chord's end exceeds the slot time. A chord with null offset ⇒ `measure.setAbnormal(true)` and it is left out.
- `readStackActualDuration` (`:240-262`): no voices ⇒ `ZERO`; slots duration ≠ 0 ⇒ that; else (only whole/multi rests) ⇒ `expectedDuration`.
- Dead: `checkStavesAreFilled()` (`:82-112`, private, no caller) — and it would NPE on a chord whose staff is a tablature (`map.get(staff)` null).

### 4.2 `MeasureRhythm.process()` — the heart (`MeasureRhythm.java:538-615`)
Preamble: `removeTuplets(getImplicitTuplets())` (always drop old implicit tuplets), `clearInterleavedRests()` (remove non-manual `BeamRestRelation`) + `detectInterleavedRests()` (rests embraced by a beam group get a `BeamRestRelation`, `:208-237`; since 5.2.3 persisted).

Then a loop (pass 1, and pass 2 only when implicit tuplets are enabled), each pass from scratch (`measure.resetRhythm()`):
1. **Narrow slots** = `new SlotsRetriever(measure,false).buildSlots()`; **wide slots** = `new SlotsRetriever(measure,true)` (§5).
2. `buildCompoundSlots(narrow, wide)` (`:157-196`): each wide slot groups the narrow slots until the first narrow whose chords **no longer intersect** the wide slot's chords. Self-described "TODO: very simplistic" (`:150`).
3. `processStartingChords()` (`:627-650`): measure-long rests + chords of compound slot #1, sorted top-down (`byCenterOrdinate`); each gets a **new voice** (`Voice.createMeasureRestVoice` for measure rests, else `new Voice`) and `setAndPushTime(ZERO)`.
4. For each compound slot `i` (list may **shrink while iterating** — `slots.contains(slot)` else `i--`, `:580-589`): `new SlotMapper(slot).mapChords()` then `purgeExtinctVoices(slot)`.
5. If `implicitTuplets`: `inspectVoicesEnd()` (§7.3), `mergeTuplets()` (3→6), and on **pass 1 with an expected duration** `tupletGenerator.findImplicitTuplets()`; if it created any ⇒ `removeTuplets(oldImplicits)` and **`continue` to pass 2** (`:598-608`).
6. `finalCheck()` (`:269-286`): every standard chord must have voice + time offset; if expected duration known ⇒ `measure.checkDuration()` (per-voice `Voice.checkDuration`) and `!measure.isAbnormal()`. **Return value = "rhythm OK"**.

### 4.3 `SlotMapper.mapChords()` (`:1265-1304`, inner class `:825`)
Terminology: **rookie** = chord starting in this compound slot; **active** = last chord of a still-alive voice.
1. For each *narrow* member: `readSlotTimes` (times already known via tie/beam/NextInVoice): exactly 1 ⇒ `narrow.setTimeOffset`; >1 ⇒ log "time inconsistency" + `analyzeTimes`.
2. `purgeRookiesSet()` — rookies that already have a voice (propagated through tie / beam / NextInVoice) leave the pool.
3. `mapRookies()` (`:1329-1455`): `retrieveActives()` then loop: `new ChordsMapper(rookies, actives, voiceDistance, blackList, nextList).process()` ⇒ `Mapping`; **validate before commit** per narrow slot: (a) `actEnd + ch.duration > measureDuration` ⇒ blacklist pair & retry; (b) `actEnd != slotTime` ⇒ with implicit tuplets use the **3/2 ratio test** (below), else blacklist & retry; blacklisting an already-blacklisted pair aborts (`break Iteration`, "useless to keep trying"). Then `checkSlotTime()` (each narrow slot must settle on one time — **lowest** chosen) and finally `applyMapping()` (`ch.setVoice(act.getVoice())`, `ch.setAndPushTime(act.getEndTime())`).
4. `createNewVoices()` (`:1016-1054`): leftover rookies ⇒ new `Voice`; time from an `EQUAL` sibling else nearest sibling; alone in its slot ⇒ `mergeWithPreviousSlot` (fuses the slot into the previous one when it holds an `EQUAL` chord).
- `retrieveActives()` (`:1555-1604`): per non-measure-rest voice `lastChord`; **skip** if its end ≥ measure duration (unless implicit tuplets *and* voice has >1 chord) or its slot is after the current slot; extinct voices only kept when a `NextInVoiceRelation` pairs them with a rookie.
- `purgeExtinctVoices(slot)` (`:665-711`): a voice whose last chord ends **before** the slot's first time is extinct, unless a later same-measure chord is linked through `getNextChordInVoiceSequence()`.

### 4.4 Voice assignment cost — `ChordsMapper` + `VoiceDistance`
`ChordsMapper.process()` (`ChordsMapper.java:147-176`): (1) **pre-map NextInVoice pairs at cost 0** (`processNext :239-257`), (2) solve the remaining rookies→actives as an **injection** with `omr.math.InjectionSolver(nRookies, nActives+nRookies, MyDistance)` — the extra `nRookies` columns are "no link" (cost `NO_LINK`), so a rookie may stay unmapped. `distance` order (`:98-137`): `active==null` → `NO_LINK`; pair in `nextList` → 0; pair in `blackList` → `INCOMPATIBLE`; else `vd.getDistance(active, rookie)`. `processAll()` (all arrangements) exists but is commented out at the call site ("Feature not yet OK", `MeasureRhythm.java:1358`).

`VoiceDistance` constants (`VoiceDistance.java:99-156`, `Constant.Integer "penalty"`): `noLink` **60**, `incompatible` **10000**, `notARest` **4**; Merged: newInStaff 2, staffDiff 2, stemDiffOne 0, stemDiffTwo 6; Separated: newInStaff **10**, staffDiff **20**, stemDiffOne 0, stemDiffTwo 6.
- Common: `NextInVoiceRelation` ⇒ 0; both chords already have **different** voices ⇒ `INCOMPATIBLE`.
- **`Separated`** (default; `MeasureRhythm` ctor picks it unless `part.isMerged()`, `:135-136`): different **parts** ⇒ INCOMPATIBLE; different top staves in the same part ⇒ `staffDiff`, and **a rest on either side ⇒ INCOMPATIBLE** (`:343-345`: a rest placeholder must stay on its own staff); `nis` if the active's voice started in another staff; `nar` = 4 per head-chord side; pitch term `dp` = |Δ absolute pitch of highest notes| when both are heads, else `2·Δy/interline` of heads-bounds center; `dStem` by `|stemDir difference|` (2 ⇒ 6).
- **`Merged`** (lute-style 11-line "merged grand staff", `Part.isMerged`, only detected for a system of **exactly 2 staves** via `BarsRetriever.java:902-914`, gutter `< minSeparateStaffGutter`): stem direction drives voices; `dy = |Δy|/interline` (integer division).
- ⛔ `Merged.getDistance` dereferences `left.getVoice().getStartingStaff()` **unguarded** (`:242`) whereas `Separated` guards `leftVoice != null` (`:354`). Actives always have voices in practice; still an inconsistency (hand-back).

## 5. Time slots — `SlotsRetriever`

One instance per (measure, narrow|wide). Builds a directed **graph of `Rel`** between every pair of candidate chords, then cuts it into slots.

- Candidates (`:447-458`): standard chords except measure rests/small chords. `byRel` comparator (`:123-139`) sorts candidates: `BEFORE` → −1, `AFTER` → +1, else compare known time offsets else 0.
- `Rel` (`:1076-1119`): `BEFORE("B")`, `AFTER("A")`, `EQUAL("=")` (strong, same slot), `CLOSE("~")` (weak, same slot if nothing contradicts).
- **Relationship builders, in order** (`buildChordRelationships :293-331`):
  1. `inspectSeparateSlots` — explicit `SeparateTimeRelation` / `NextInVoiceRelation` ⇒ BEFORE/AFTER by abscissa.
  2. `inspectSameSlot(null)` — explicit `SameTimeRelation` ⇒ EQUAL.
  3. `inspectBeams` — within one `BeamGroupInter` (cue/`SmallBeamInter` groups skipped), every chord pair ⇒ BEFORE/AFTER (chords sharing a *stem* are the same chord, so beam members are strictly sequential).
  4. `inspectMirrors` — chords sharing a mirrored head (`Inter.getMirror`) ⇒ EQUAL + `propagateRelationships`.
  5. `inspectRootStems` — chords whose stems are `StemAlignmentRelation`-aligned ⇒ EQUAL + propagate.
  6. `inspectSameSlot(stdChords)` — extend explicit SameTime to every chord abscissa-wise in between (only if no rel yet).
  7. `inspectAdjacencies` — pairs with `yOverlap > maxVerticalOverlap` and `areAdjacent` ⇒ EQUAL (`:573-598`; `areAdjacent :182-253` is the pitch/stem/beam/gap heuristic: **never for rests**; x-gap ≤ `maxAdjacencyXGap`; shared stem ⇒ true; same stem dir ⇒ false; embraced ⇒ true; beams on both sides ⇒ false; pitch Δ ≤ 2 ⇒ true; else abscissa shift of head locations ≤ `maxSlotDxLow`).
  8. `inspectCloseChords` — `|Δx offset| ≤ maxSlotDx` ⇒ CLOSE (`maxSlotDx` = `maxSlotDxHigh` for **wide**, `maxSlotDxLow` for **narrow**).
  9. `inspectDistantChords` — everything left: CLOSE if compatible with a chord EQUAL to ch2 (not explicitly separate), else BEFORE/AFTER by x.
- `buildSlots()` (`:344-386`): greedy scan over sorted candidates; a chord `c2` joins the current slot only if it is `EQUAL` or `CLOSE` to **every** chord already in it; first incompatibility starts a new `MeasureSlot`.
- **Constants** (`:999-1025`): `maxSlotDxHigh` **1.1 I** (was 1.0 — "too strict for manual addition of heads on other stem side"), `maxSlotDxLow` **0.5 I**, `maxMergeDx` 1.0 I (accessor `getMaxMergeDx()` `:989` has **no caller** in `src\main`), `maxAdjacencyXGap` 0.4 I, `maxVerticalOverlap` 0.25 I, `dumpRelationships` false.
- ⭐ **Narrow vs wide semantic** (`Slot.java:627-634`): *narrow* = chords so aligned they share a time offset; *wide* = chords that **cannot be in sequence** (can't be same voice) but may differ in time. Compound = a wide slot over ≥1 narrow slots; wide is used for **voice linking**, narrow for **time**.
- ⭐ **`new Slot(...)` has a side effect** (`Slot.java:136-138`): the constructor calls `chord.setSlot(this)` for every incoming chord. Narrow, wide, then compound slots are built in that order so a chord's slot finishes as its **`CompoundSlot`**; later `StackRhythm.generateStackSlots` overwrites it with the **stack-level `Slot`**. Hence `chord.getSlot()` is a `CompoundSlot` during `MeasureRhythm` (cast `(CompoundSlot) chord.getSlot()` at `MeasureRhythm.java:801`) and a plain `Slot` after.
- ⛔ **`Slot.equals/hashCode/compareTo` are by `xOffset` only** (`Slot.java:203-244,402-409`): two distinct slots at the same abscissa are `equals`. `MeasureRhythm` relies on `slots.contains(slot)` / `slots.remove(slot)` (`:584`, `MeasureRhythm.java:1485`), `Voices.byOrdinate` on `getId()`. Safe in practice (distinct narrow x offsets) but a latent identity trap.
- ⛔ **`byRel` is not a total order** (`:123-139`): `BEFORE/AFTER/null/time` mix can violate transitivity; `Collections.sort(candidateChords, byRel)` (`:166`) can throw *"Comparison method violates its general contract"* on large measures (TimSort). Not observed here; flagged for BUGS.

## 6. Voices — `Voice`, `Voices`

### 6.1 `Voice` (`Voice.java`)
- **Ids and families** (`VoiceKind :1116-1160`, `ID_FAMILY_OFFSET = 4`): `HIGH`=ids 1-4, `LOW`=5-8, `INFRA`=9-12, `HIGH_AND_LOW`=13-16; `idOffset() = 4·ordinal`. `Measure.inferVoiceKind` (`:1642-1663`): in a **merged** part by `chord.getStemDir()` (−1 ⇒ HIGH, +1 ⇒ LOW, 0 ⇒ by starting staff); otherwise **`VoiceKind.values()[staffIndexInPart]`** (staff 0→HIGH, 1→LOW, 2→INFRA, **3→HIGH_AND_LOW**).
- `Measure.generateVoiceId(kind)` (`:661-670`) = first unused id **> idOffset, unbounded** (`for id = idOffset+1;;id++`): a 5th HIGH voice gets id 5 **only if** no LOW voice already owns it ⇒ ids can silently cross family boundaries (and `colorOf` is just `(id-1) % 8`, `Voices.java:173-179`).
- **Chord order = abscissa, not time**: `addChord` sorts by `Inters.byCenterAbscissa` (`:187-199`); `getLastChord()` = **rightmost** chord. (Time-ordered iteration goes via the stack's slot table.)
- **Measure-rest voice**: `measureRestChord != null` ⇒ `slots` map left empty, `putSlotInfo` logs error (`:864-868`), `getDuration()/getDurationSansTuplet()` return **null** (`:398-449`).
- **`checkDuration()`** (`:242-275`): `termination = lastChord.endTime − stack.expectedDuration`; `>0` ⇒ voice `excess`, `measure.setAbnormal(true)`, stack `excess = max`. Termination convention (`:135-142`): null can't tell (measure rests); **negative = voice too short**; 0 = perfect; positive = too long. *This value is the input of `MeasureFixer`* (§9).
- `getInferredTimeSignature()` (`:493-614`): derives a rational from equal-duration beam groups when the voice starts at 0 and `termination == 0`; `timeSigOf` normalizes (no `1/x`, `1/2 ⇒ 2/4`, `:952-976`). **Only consumer is the dead `TimeSignatureFixer`** (§10).
- Persistence: `id`, `excess`, `measure-rest-chord` (was `whole-rest-chord`, `upgradeOldStuff :1073`), `slots` (`TreeMap<Integer, SlotVoice>`). `afterReload` rebinds chords from `BEGIN` entries (`:210-234`).

### 6.2 `SlotVoice` (`SlotVoice.java:48-118`)
`{chord @XmlIDREF, status ChordStatus{BEGIN, CONTINUE}}`. **MusicXML export iterates `voice.getSlotInfo(slot)` and only writes `BEGIN`** (`PartwiseBuilder.java:2155-2159`).

### 6.3 `Voices` — id harmonization (`Voices.java`)
Static-only utility; **three scopes**, run at three different times:
| Scope | Method | Called from | What it connects |
|---|---|---|---|
| system | `refineSystem(system)` `:420-501` | `PageRhythm.processRanges :293`, `reprocessStack :313` | per part, per stack: `purgeVoices` (drop voices without a first chord) → `sortVoices` (`byOrdinate`) → `renameVoices` (re-number per kind by sorted order) → then **link to previous measure**: (1) tie-based `getTiedId`, (2) beam-group spanning measures, (3) `NextInVoiceRelation`; (4) finally the chord's **`getPreferredVoiceId()`** (manual voice preference) — `swapVoiceId` exchanges ids with the previous owner |
| page | `refinePage(page)` `:272-317` | `PageStep.doProcessPage :252` | first measure of each non-first system vs previous system through **left slur extension** (`slur.getExtension(LEFT)`), per `LogicalPart` |
| score | `refineScore(score, stubs)` `:331-407` | `Book.reduceScores` (`Book.java:2120`) | first system of each page vs last system of previous page (cross-page ties **detected on the fly**, not persisted: `part.getCrossSlurLinks`, `slur.checkCrossTie`, `SlurInter.discardOrphans`) — returns the **count of modifications** (feeds `modifs`/`setModified`) |
- `byOrdinate` (`:80-132`) sorts voices of one stack: by part id → by `VoiceKind` → by first chord's **slot id** → by chord ordinate; measure-rest voices count as slot 1. **Throws `IllegalArgumentException` for voices in different stacks** (`:82-84`).
- `getTiedId` (`:219-262`): the voice's first chord has a head with an **incoming tie** (`SlurHeadRelation` side RIGHT, `slur.isTie()`); the previous head's voice id is imposed. `SlurAdapter` abstracts "partner slur": itself / left extension / cross-page link map.

## 7. Tuplets

### 7.1 Explicit tuplet signs → `TupletsBuilder` (SYMBOLS/LINKS side, not RHYTHMS)
Called from `SymbolsLinker.java:323` (`new TupletsBuilder(stack).linkStackTuplets()`) and from `TupletInter.java:135` (`makesUpTuplet` → abnormal flag) and `:276` (`lookupLinks`, interactive re-link).
- `linkStackTuplets` (`:248-277`): per `TupletInter` in `stack.getTuplets()`: drop non-manual `ChordTupletRelation`s, `lookupLinks`, apply; **non-manual tuplet with no resulting relation is `remove()`d**.
- `getEmbracedChords` (`:159-210`) — Javadoc is the spec: candidates = chords in the staves around the sign sorted by euclidean distance (`ByEuclidean` on bounds); `filterChordsOnAbscissa` drops the farther of two x-overlapping chords **unless same beam group** (`:467-505`); target = nearest **head** chord; `row` = chords of the target's top staff (drums: only same stem direction as target), excluding rests lying on the staff half **away** from the sign (`isRestAway`, pitch > 2.0, `:603-612`); then **`bestRun`** (`:372-420`).
- `bestRun`: every run of consecutive chords of length ≤ `count·maxChordsPerItem` (**2**) where `count` = 3 (`TUPLET_THREE`) / 6 (`TUPLET_SIX`) — `expectedCount` (`:324-334`) logs error and returns 0 for any other shape; accepts a run when **all** hold: `signOffset ≤ maxSignOffset (0.25) × run width` and smaller than the best so far; `isTupletTotal` (total durations-sans-tuplet ÷ count is `1/2^n`, `:624-642`); `respectsBeamGroup` (a run that is part of a beam group must start/end on a boundary of its own length — "not three of four beamed eighths", `:695-767`); `standsBeyond` (sign above all or below all chords, `:831-844`); **`bracketed || isBeamed(run)`** — an unbeamed run needs a **bracket** detected in the **NO_STAFF** image (`hasBracket :222-235`: thin horizontal line on *both* sides of the sign: gap ≤ 1.0 I, length ≥ 0.5 I, thickness ≤ 0.2 I).
- Constants `:914-942`: `maxChordsPerItem` 2, `maxSignOffset` ratio 0.25, `maxRestPitchAway` 2.0, bracket gap/length/thickness 1.0/0.5/0.2 I.
- `makesUpTuplet(tuplet, chords)` (`:435-455`): ≥ 2 chords and durations add up — drives `TupletInter.setAbnormal`.
- 🔎 Git: this file was reworked recently — `ae8ebdcfb` "Bugfix in tuplets builder" (2026-12-11), `1d2573a79` "Ask for a bracket around a tuplet number over unbeamed chords", `bdfb735bf` "Give every chord of a tuplet the same support" — `git branch -r --contains ae8ebdcfb` shows it on `upstream/development`, `origin/development` **and** `origin/reprise`.

### 7.2 Where a tuplet changes time
Chord duration with a tuplet = base × `getTupletFactor()` (`AbstractChordInter`, in `sig-inters-and-relations.md`). `MeasureRhythm.timesUntil` (`:1616-1647`) **ignores chords with a tuplet** when looking for "last synchro" times; `getDurationSansTuplet()` is used by `Voice.getDurationSansTuplet`, `TupletGenerator.findImplicitTuplets`, `TupletsBuilder`.

### 7.3 Implicit tuplets — `TupletGenerator` + `MeasureRhythm` (only when `implicitTuplets`)
Trigger = two voices reaching the same slot at times in the **3/2 ratio** since their last synchro (`analyzeTimes :863-914`, `mapRookies :1397-1429`: `THREE_OVER_TWO` ⇒ `shrinkVoice(setCh/ch, voice, lastSync)` (cases "T1"/"T2"), `TWO_OVER_THREE` ⇒ `shrinkVoice(act, null, lastSync)` ("T3")).
- `shrinkVoice(stopChord, voice, lastSync)` (`MeasureRhythm.java:749-815`): chords of the voice from `lastSync` to `stopChord` ⇒ `tupletGenerator.generateTuplets(group, extGroup)` then **re-times** each following chord (`setAndPushTime(prevChord.getEndTime())`) and its narrow slot (`getNarrowSlot(chord).setTimeOffset`).
- `TupletGenerator.generateTuplets` (`:360-394`): extends to whole beam groups; if the extended group holds **>1 beam group** splits in two at the pivot; `generateOneTuplet` (`:314-346`) reuses an existing `ChordTupletRelation` else creates a `TupletInter(null, shape, 1.0)` with `setImplicit(true)`, shape = `TUPLET_THREE` if `rint(size/3.0)==1` **else `TUPLET_SIX`** (so only 3/6 — never 5/7/duplets), bounds inferred above/below by majority stem direction (`inferTupletBounds :407-459`), and adds `ChordTupletRelation` edges.
- `findImplicitTuplets` (`:217-254`): voices starting at 0 whose duration-sans-tuplet is exactly **3/2 × expected** get `forceTuplets` (groups per beat: `timeSig.getBeatValue()` else 1/4; `x/2` signatures fall back to quarter groups when beam groups straddle beats — the "Moonlight Sonata" comment `:61-72`).
- `inspectVoicesEnd` (`MeasureRhythm.java:344-393`): handles the tail after the last tuplet chord (applies if actual/normal ratio is 3/2). `mergeTuplets` (`:470-504`): two adjacent **3**-tuplets in the same beam group are removed and regenerated as one **6**.
- ⛔ `TupletGenerator.buildGroups` (`:121-146`) and `MeasureRhythm.shrinkVoice` (`:769`) call `time.equals(...)`/`time.compareTo(...)` on `chord.getTimeOffset()` without a null guard — a chord left without time inside an implicit-tuplet voice ⇒ NPE (caught at `StackRhythm.process :229-231` / `PageRhythm.processRanges :280-282`, then the stack is logged and left unrhythmed).
- ⭐ Implicit tuplets are **removed and regenerated on every `MeasureRhythm.process`** (`:540`), they are never user data; only *explicit* signs (`TupletInter` not `isImplicit`) survive.

## 8. `MeasureFiller` (`MeasureFiller.java:41-92`)
Puts **clefs and keys** (`FILLING_CLASSES`) of the system SIG into their `Measure` via `stack.filter` → `inter.getPart()` → `stack.getMeasureAt(part).addInter`. Callers: `LinksStep.java:134,147` and `ResidualClefBuilder.java:200` (after late clef recovery). It does **not** fill time sigs (that's `PageRhythm`), chords (CHORDS step) or tuplets (stack-level until linked).

## 9. `MeasureFixer` — final measure ids and "special" stacks (`omr\score\MeasureFixer.java`, run by PAGE)

`process(Page)` (`:258-271`): for each system → `process(system)`; then `page.computeMeasureCount()` and `page.setDeltaMeasureId(lastSystem.lastStack.getIdValue())`. A **new instance per page** (`PageStep.java:236`) — `lastId`/`prevSystemLastId` restart at each page (ids are **page-based**; score-based = page id + `Score.getMeasureIdOffset`).

Per stack (`:289-382`, **`system.getStacks()` is modified on the fly** by the `realStart` merge):
`stack.resetSpecial()` → multi-rest detection (`getMultipleMeasureCount(multipleRests)` ⇒ `setMultiRest`) → `stack.checkDuration()` (only if `expectedDuration != null`, else added to `warnings`) → `stackTermination = getStackTermination()` (the single termination all voices agree on, else **null** if they disagree, `:99-118`) → a decision chain, **first match wins**:
1. **`isEmpty(stack)`** (`:148-163`; not multi-rest, no measure-repeat, `actualDuration == ZERO`):
   - **cautionary** (`:133-137`) = last stack of system **and** `firstMeasure.rightPartBarline == null` ⇒ `setCautionary()`, id = `lastId` (printed as `nC`), **does not increment**.
   - else empty normal measure: id = `lastId+1` (or `prevSystemLastId+1`, or 1).
2. `stack.isMultiRest()` ⇒ id = next, then `lastId += multipleRestCount-1` (ids skip).
3. **`isPickup`** (`:174-180`): first stack of the **first system of the page**, `stackTermination < 0` (voices too short) ⇒ `setPickup()`, id = `-lastId` / `-prevSystemLastId` / **0**. (`MeasureStack.isImplicit` ⇒ MusicXML `implicit="yes"`.)
4. **`isSecondRepeatHalf`** (`:224-248`): previous *and* current stacks both partial (negative terminations), previous has a right-repeat barline, and `|prevTerm + term| == prevStack.expected` ("TODO too strict?") ⇒ `prevStack.shorten(...)` (**no-op**, §2.2), `prevStack.setFirstHalf()`, `stack.setSecondHalf()`, **same id** as the first half (printed `X<n>`).
5. **`isRealStart`** (`:195-214`): `im == 1`, previous stack **empty** (header only) and the first staff's `StaffHeader` ends `< minWidthAfterHeader` (**7.0 I**, `:418`) before the stack's right edge ⇒ the header-only first "measure" is **merged**: `prevStack.mergeWithRight(stack)`, left-repeat carried, `system.removeStack(stack)`, `idx--`. (Repair for the clef/key/time zone cut off by a barline after the header.)
6. else normal: id = `lastId+1` etc.
Then `stack.computeRepeats()` (`MeasureStack.java:514-523`, `checkRepeats` may even **correct thin/thick barline styles** when a repeat is recognized) and `prevStack/prevStackTermination` advance. After the system: `prevSystemLastId = lastId; lastId = null` (⛔ if a system produced no id — e.g. only a cautionary stack — `prevSystemLastId` becomes **null** and the next system restarts at 1; edge case).
- ⛔ `isSecondRepeatHalf` branch: `setId((lastId != null) ? lastId : prevSystemLastId)` auto-unboxes → NPE if both are null (first stack of a page cannot be a second half — practically unreachable).

## 10. `TimeSignatureFixer` — dead code (`omr\score\TimeSignatureFixer.java`)
Would compare each explicit time sig to the "intrinsic" signature inferred from voices (`Voice.getInferredTimeSignature`) and `time.modify(null, best)`. **No caller anywhere in `src\main`** (grep `TimeSignatureFixer` → only its own file; its only data source `getInferredTimeSignature` is otherwise unused). Not part of any step; do not assume the pipeline "auto-corrects" a misread time signature — rhythm trusts the recognized time sig and reports a bad measure as `abnormal`. (Relevant to the known 12/8 two-numeral time-sig problem in `steps-grid-headers.md` §9.)

## Inventory

| Class | File:lines | Role |
|---|---|---|
| `MeasuresStep` | `rhythm\MeasuresStep.java:57-267` | MEASURES step, interactive barline impact |
| `MeasuresBuilder` (+`Column`,`Group`) | `:69-704` | barline groups → StaffBarlines → PartBarlines → Measures |
| `Measure` | `Measure.java:113-2290+` | part×bar content; voices; split/merge |
| `MeasureStack` (+`SpecialMeasure`) | `MeasureStack.java:109-2236` | system-wide bar stack; slots; ids; repeats |
| `RhythmsStep` | `RhythmsStep.java:90-364` | RHYTHMS step + impact sets |
| `PageRhythm` (+`Range`) | `PageRhythm.java:75-407` | time-sig ranges, FRATs, stack iteration |
| `StackRhythm` | `StackRhythm.java:47-263` | stack-level slots + actual duration |
| `MeasureRhythm` (+`SlotMapper`) | `MeasureRhythm.java:90-1649` | voices + time offsets per measure |
| `Slot` (+`CompoundSlot`,`MeasureSlot`) | `Slot.java:71-701` | slot tree (persisted stack slot) |
| `SlotsRetriever` (+`Rel`,`Edge`) | `SlotsRetriever.java:99-1120` | chord-relation graph → slots |
| `SlotVoice` | `SlotVoice.java:48-119` | persisted voice×slot cell |
| `Voice` (+`VoiceKind`) | `Voice.java:66-1160` | voice of a measure |
| `Voices` | `Voices.java:65-528` | id harmonization (system/page/score) |
| `VoiceDistance` (+`Merged`,`Separated`) | `VoiceDistance.java:50-412` | voice-link cost |
| `ChordsMapper`, `ChordPair` | `ChordsMapper.java:47-344`, `ChordPair.java:35-86` | rookie→active injection mapping |
| `TupletsBuilder` | `TupletsBuilder.java:67-943` | explicit tuplet sign → chords |
| `TupletGenerator` | `TupletGenerator.java:76-460` | implicit tuplets |
| `MeasureFiller` | `MeasureFiller.java:41-92` | clefs/keys → measures |
| `MeasureFixer` | `score\MeasureFixer.java:57-422` | ids, pickup/halves/cautionary/multirest (PAGE) |
| `TimeSignatureFixer` | `score\TimeSignatureFixer.java:48-287` | **dead** |
| `package-info` | `rhythm\package-info.java` | — |

**Tunables (all `Scale.Fraction` unless noted):** `MeasuresBuilder.minStandardWidth` 4.0; `SlotsRetriever` 1.1/0.5/1.0/0.4/0.25; `VoiceDistance` ints 60/10000/4 + merged/separated penalties (§4.4); `TupletsBuilder` (§7.1); `MeasureFixer.minWidthAfterHeader` 7.0; **processing switch** `implicitTuplets` (default false).

## Cross-subsystem dependencies

- ← `steps-grid-headers.md`: `BarlineInter`, `BarGroupRelation`, `Part`/`PartGroup`, `Part.merged`, `StaffHeader.stop` (used by `MeasureFixer.isRealStart`), `StaffBarlineInter.getMaxStaffBarlineShift`; header time sig (`AbstractTimeInter`) is the **only** source of expected duration.
- ← `steps-stems-beams-heads-ledgers.md`: `HeadInter`, `StemInter`, `BeamInter/BeamGroupInter`, `HeadChordInter` (CHORDS step builds chords **after** MEASURES); mirror heads (`Inter.getMirror`), `StemAlignmentRelation`.
- ← `steps-curves-symbols-links.md`: FRAT inters (`FlagInter`, `RestChordInter`, `AugmentationDotInter`, `TupletInter`), `SlurInter`/`SlurHeadRelation`/ties, `MultipleRestInter`, `MeasureRepeatInter`, `SymbolsLinker` → `TupletsBuilder`; `LinksStep` → `MeasureFiller`; `ResidualClefBuilder`.
- → `sig-inters-and-relations.md`: `AbstractChordInter` (`setAndPushTime`, `getTimeOffset`, `getEndTime`, `getDuration[SansTuplet]`, `getTupletFactor`, `getSlot/setSlot`, `getVoice/setVoice`, `getPreferredVoiceId`, `getNextChordInVoiceSequence`), `NextInVoiceRelation`, `SameTimeRelation`, `SeparateTimeRelation`, `SeparateVoiceRelation`, `ChordTupletRelation`, `BeamRestRelation`, `StaffBarlineInter`, `Inters` comparators; `Rational` (`utilities-and-math.md`).
- → `book-sheet-model.md`: `SystemInfo` (`getStacks/addStack/removeStack/getStackAt/getFirstStandardPart`), `Part` (`measures`, `leftPartBarline`, `isMerged`, `swapVoiceId`), `PartBarline`, `Staff` (`getBarlines/getStaffBarlines`), `SheetStub.getPageRefs`.
- → `persistence-omr-format.md`: JAXB shape of `stack`, `measure`, `voice`, `slot`, `slot-voice` (`@XmlIDREF` chords/tuplets; `Trimmable` before/afterMarshal; `afterReload` rebuild chain `MeasureStack.afterReload → Slot.afterReload`, `Measure.afterReload → Voice.afterReload → chord.afterReload`).
- → `score-and-musicxml-export.md`: **`PartwiseBuilder` is the consumer** — measure `number` from `stack.getScoreId`, `implicit`, voices/`backup`/`forward` from slot tables, `divisions` from `Page.getDurationDivisor`, `multiple-rest`, repeats (`stack.isRepeat`), `cautionary` stacks skipped. `Voices.refineScore` is triggered from `Book.reduceScores` (also described there).
- → `ui-swing.md`: `omr\sig\ui` tasks (`UITaskList`, `StackTask`, `PageTask`, `SystemMergeTask`, `RelationTask`) drive the `impact` methods; `Voices.colorOf` colors the voice view.
- → `constants-and-params.md`: `ProcessingSwitch.implicitTuplets`, `Constant.Integer("penalty")` family.
- → `testing-and-regression.md`: this domain is exercised by the whole-score regression only if the test corpus contains tuplets / multi-voice / pickups (not checked).

## Non-obvious gotchas

- ⭐ **Measures are born in MEASURES, numbered twice.** `numberMeasures()` (raw 1..N across the page, `Page.java:559-578`) right after MEASURES; **final** ids in PAGE via `MeasureFixer`. Anything reading `stack.getIdValue()` between those (e.g. `PageRhythm` logging) sees raw ids.
- ⭐ **Rhythm seq numbers ≠ measure ids** (`PageRhythm.Range`): ids may be 0 (pickup), repeated (second half) or have suffixes. Never key by id.
- ⭐ **The stack list is created by the first part** (`buildPartMeasures :213-216`); parts with fewer bars leave stacks with missing measures ⇒ `MeasureStack.getMeasureAt(part)` null-risk downstream (`MeasureStack.afterReload` does `part.getMeasures().get(im)` with no bounds check, `:370`).
- ⭐ **`Voice.getLastChord()` is the rightmost chord**, not the latest in time (voice chords sorted by abscissa, `Voice.java:187-199`).
- ⭐ **`chord.getSlot()` changes type/meaning across phases** (CompoundSlot during `MeasureRhythm`; stack `Slot` afterwards, ids per **stack** not per measure).
- ⭐ **Slot ids are 1-based ranks** and `Voice.slots` keys are those ids; `getInferredTimeSignature` does `getSlots().get(entry.getKey()-1)` (`:535`).
- ⭐ **`Slot.afterReload`** rebuilds `incomings` only from `BEGIN` voice entries and **re-pushes the slot's `timeOffset` into the chord** (`Slot.java:151-177`) — after reload the chord's time comes from the slot, not its own XML.
- ⭐ Cue/grace content is **invisible to rhythm** (`whiteForStack`, `getStandardChords` excludes `SmallChordInter`); grace chords hang off the next head chord (`HeadChordInter.getGraceChord`, used by export).
- ⭐ **`MeasureRhythm` wipes and rebuilds voices on every run** (`measure.resetRhythm → voices.clear()`); manual voice choices survive only as relations (`NextInVoice`, `SeparateVoice`, `SameTime`, `SeparateTime`) and `preferredVoiceId`.
- ⛔ **Translation keys with a stray space** (hand-back): `ct.trans("deleting .minor.column", …)` (`MeasuresBuilder.java:423`) and, in the score package, `ct.trans("mandatory.file.not.found ", …)` (`DrumSet.java:187`) — keys won't match the resource bundle (message text falls back/raw; check `Translator` behavior).
- ⛔ **`MeasuresBuilder.buildStaffBarlines` assumes equal group counts per staff** (`staffGroupsMap.get(staff).get(ig)`, `:288`); `enforceSystemConsistency` only equalizes columns that *exist* — a staff absent from a column's `groups` after `delete()`/`expand()` quirks would IOOBE; tablature staves (excluded from the count, `:412`) are the likely trigger. (Unverified — see U3.)
- ⛔ **`MeasureStack.shorten()` and `connectTiedVoices()` are empty shells** called/kept as if functional (`MeasureFixer.java:351`).
- ⛔ **`MeasureStack.getCurrentTimeSignature()` Javadoc lies** (claims cross-page), body is in-page only (`:722-752`) — callers (`TupletGenerator.forceTuplets :268`, `PartwiseBuilder.insertMultipleRest :1024`) fall back to 1/4 or `Rational.ONE` when null (a multi-rest on a page's first measures with no TS gets a duration of **1 whole note**).
- ⛔ **`Measure.splitAt` omits `repeatSigns`** (`:2084-2114` splits clefs/rehearsals/chords/flags/tuplets/dots; `splitBefore` `:2125-2161` *does* split `repeatSigns`; keys/timeSigs go **entirely left**). Probably unintended for a bar inserted inside a measure-repeat measure — see U4.
- ⛔ **Dead code to ignore:** `StackRhythm.checkStavesAreFilled`, `SlotsRetriever.getMaxMergeDx`, `MeasureStack.connectTiedVoices/shorten`, `Voice.insertForward`, `TimeSignatureFixer` (whole class), `ChordsMapper.processAll` call site commented.
- Minor: `TupletGenerator.generateOneTuplet` with an empty sublist (pivot at index 0) yields `TUPLET_SIX` (`rint(0/3.0)=0 ≠ 1`, `:326-328`).

## UNCLEAR — needs verification

- **U1.** `InjectionSolver` (`omr\math`) was **not read**: optimality/ties and complexity for large rookie×active matrices (`ChordsMapper.process`) are assumed from naming. Same for `Arrangements` (only `processAll`, unused).
- **U2.** `AbstractChordInter` time/slot/voice mutators (`setAndPushTime` — does it push to **tied/beamed** chords as the name suggests?), `getNextChordInVoiceSequence`, `getPreferredVoiceId`, `getBeamGroup` were taken at face value (`sig-inters-and-relations.md` should hold them).
- **U3.** Whether `buildStaffBarlines` can actually IOOBE with a tablature staff or after a column `delete()` (code reasoning only, not run).
- **U4.** Whether `Measure.splitAt` not splitting `repeatSigns` is intentional (the repeat-sign inter's measure is determined elsewhere, e.g. `MeasureFiller`-style re-filling on reload?) — `afterReload` does not re-fill repeat signs (`:480-491` fills only clef/key/time/rehearsal).
- **U5.** The `byRel` comparator contract risk (§5) was reasoned, not reproduced.
- **U6.** `SystemInfo` stack bookkeeping (`addStack/removeStack/getStackAt(point, margin)`, `getSmallestMeasureRestShape`, `isMeasureRestShape`) — only the call sites were read.
- **U7.** `PartBarline`/`StaffBarlineInter` (`isBackToBack`, `isStaffEnd`, `getCenterRight`, `checkSystemSide` semantic, `getRightX`) not read; their exact left/right rules decide the §1.1 left-barline vs measure logic.
- **U8.** How the **time-signature "x/8 pair"** (12/8, 6/8, 9/8) interacts with `Range.duration` — `AbstractTimeInter.getTimeRational()` returns the rational used by `populateTimeSignatures`; a mis-recognized signature silently produces a wrong `expectedDuration` and a **chain of `abnormal` measures** (and wrong pickup/second-half decisions in `MeasureFixer`). Not reproduced on the 12/8 corpus.
- **U9.** `Part.createDummyPart`, `Part.mergeWithBelow/splitBefore` effect on measures/stacks (called on brace insert/remove) — signatures located (`Part.java:351,1154`), bodies not read.
- **U10.** Provenance: only the TupletsBuilder commits above were checked with `git branch -r --contains`. **No claim** about fork-only vs upstream for any other constant/logic in this domain; use `git log -S`/`git blame` per item.
- **U11.** `Voices.byOrdinate` for chords whose `getSlot()` is a **stack** `Slot` vs compound slot (it runs inside `refineSystem` *after* stack slots were generated, so slot ids are stack ids) — assumed consistent.

---
*Authoring basis:* read in full — `omr\sheet\rhythm\`: `MeasuresStep`, `MeasuresBuilder`, `RhythmsStep`, `PageRhythm`, `StackRhythm`, `MeasureRhythm`, `MeasureFiller`, `Slot`, `SlotsRetriever`, `SlotVoice`, `ChordsMapper`, `ChordPair`, `VoiceDistance`, `Voices`, `TupletGenerator`, `TupletsBuilder`; `omr\score\MeasureFixer`, `TimeSignatureFixer`; `omr\step\PageStep`. Read in the relevant part — `MeasureStack` (fields, add/filter/merge/split/reset/special/ids, getCurrentTimeSignature, getSlotsDuration; skipped getStandardChord*/getXOffset/renderArea/printVoices bodies), `Measure` (fields, addInter, addDummyMeasureRest, afterReload, checkDuration, generateVoiceId, inferVoiceKind, purge/rename/sort/swapVoices, splitAt/splitBefore, switchItemsPart, getStandardChords; skipped geometry/getter bodies), `Voice` (all but `toStrip`/`insertForward` comments), `omr\score\Page` (numberMeasures, durationDivisor), `omr\step\OmrStep` (order), `sheet\Part` (`isMerged`, `isDrumPart`, `swapVoiceId`), `sheet\grid\BarsRetriever` (merged-part detection `:895-914`), `sheet\Book` (`transcribe`, `reduceScores`, `updateScores`), `sheet\ProcessingSwitches` (`implicitTuplets`). Not read — `InjectionSolver`, `Arrangements`, `AbstractChordInter`, `BeamGroupInter`, `PartBarline`, `StaffBarlineInter`, `SystemInfo` bodies, `MultipleRestInter`. Git checks: `git branch -r --contains ae8ebdcfb`; `git log` on `TupletsBuilder.java`. **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
