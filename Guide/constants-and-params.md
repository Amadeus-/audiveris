# Audiveris — Constants & Params (the project-wide tuning/config systems)

> **What this file is.** Scope: the two layered configuration mechanisms every other subsystem leans on — (1) **`omr\constant\*`**: `Constant` (+ subclasses) / `ConstantSet` / `ConstantManager` / `UnitManager` / the Tools▸Options editor (`UnitModel`, `UnitTreeTable`, `ui\ConstantsUI`) — the ~1,200 tunables declared in per-class private `Constants extends ConstantSet` inner classes, overridable via `-constant key=value`, editable in the GUI and persisted in `run.properties`; and (2) **`omr\util\param\*` + `omr\sheet\{Params,ProcessingSwitches,ProcessingSwitch,Profiles,InputQuality,InputQualityParam}`**: the layered `Param` (global default → book → sheet) that carries *user-chosen per-book/per-sheet settings* and the quality **profile** (`_p1..` constant-name suffix) system. Shows how a tunable is **declared, read, overridden, persisted**. Where the constants are *used* (thresholds in steps/inters/relations) is in the owning subsystem's file. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified for everything cited with `path:line`; anything not confirmed is in `## UNCLEAR`. Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` below is shorthand for `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`. Provenance: `git log upstream/development..HEAD` over `omr\constant`, `omr\util\param`, `omr\sheet\ProcessingSwitches.java` is **empty** — all upstream.

## 0. 60-second orientation

- **A tunable** = a `final` field of type `Constant.*` inside a `private static class Constants extends ConstantSet` nested in the class that uses it (`omr\constant\ConstantSet.java:47`); its **qualified name** is `<EnclosingClass FQN>.<fieldName>` (`ConstantSet.java:77`, `Constant.setUnitAndName :395`). ≈ **1,218 declarations in 251 `ConstantSet` subclasses (250 files)** — counted by regex on `new (Constant|Scale).*`, `new Check.Grade`, `new Evaluation.Grade`, `new PixelCount`; the oft-quoted "~2000" is **not** what the source shows.
- **Value resolution (weakest → strongest):** source default in the `new Constant.X(default, "description")` → `run.properties` (`ConstantManager.userHolder :151`) → **CLI `-constant`** (`ConstantManager.addConstant :186-199`; wins at bind time) → run-time `setValue` (GUI editor / `Param` setters). Binding is **lazy and one-shot** per constant (§3).
- **Persistence:** `ConstantManager.storeResource :270` writes only values ≠ source (`UserHolder.cleanup :403-421`) to `CONFIG_FOLDER\run.properties` (UTF-8). Triggers: GUI exit, trainer, `BookManager.setCompression`, batch iff `persistBatchCliConstants` (→ `app-startup-cli-and-config.md` §7).
- **`Param<E>` (`util\param\Param.java:45`)** = a value that is either *specific* or inherits from a `parent`; chain `SheetStub.params → Book.params → global ConstantBasedParam(Constant)` (`sheet\Params.java:263-314`). Only *specific* values are written into `book.xml`/`sheet#N.xml`.
- **Profiles:** `InputQuality {Synthetic,Standard,Poor}` → profile int 0/1/2 (`SheetStub.getProfile :939-946`); relation/check classes declare `name`, `name_p1`, `name_p2`… and fetch with `constants.getConstant(root, profile)` (`ConstantSet.java:138,187-203`).

## 1. `Constant<E>` and its subclasses (`omr\constant\Constant.java`)

`Constant<E>` (`:62`, `@ThreadSafe`) holds: `quantityUnit` (display only), `sourceString` (**non-null or `IllegalArgumentException`**, `:107-120`), `description` (tool tip), then — set at bind time — `name`, `qualifiedName` (volatile), and the **current value** in an `AtomicReference<Tuple<E>>` (`:95,884-897`) where the tuple pairs `currentString` + decoded `cachedValue` (swapped atomically, `setTuple :362-379`). `getValue() :282` returns the cached decoded value; `getStringValue() :252` the string; `getSourceValue() :239` re-decodes the source string; `isSourceValue() :323` = `currentString.equals(sourceString)` (**string** comparison); `resetToSource() :334`; `getValueOrigin() :296` → `"SRC"`/`"USR"`/`"???"` (used by `ConstantSet.dumpOf`).

| Subclass | Cite | Ctor shape | Decode / notes |
|---|---|---|---|
| `Constant.Boolean` | `:504` | `(boolean, desc)` | `Boolean.valueOf` — **any non-"true" string ⇒ `false` silently**. `isSet()`. 181 uses. |
| `Constant.Integer` | `:778` | `(unit, int, desc)` | `Integer.valueOf`. 121 uses. `ui\PixelCount :31` = `Constant.Integer` with unit `"Pixels"` (9 uses). |
| `Constant.Double` | `:686` | `(unit, double, desc)` | `Double.valueOf`; statics `ZERO/HALF/ONE/TWO` (`:689-702`) registered under `Constant.class` name `doubleZero…`. 68 uses. |
| `Constant.Ratio` | `:808` | `(double, desc)` | extends `Double`; statics `ZERO/ONE` (`ratioZero/ratioOne`). **229** uses (percent/ratio thresholds). |
| `Constant.Angle` | `:482` | `(double radians, desc)` | extends `Double`, unit `"Radians"`. **No instantiations found.** |
| `Constant.String` | `:839` | `(default, desc)` **or** 4-arg `(unit, name, default, desc)` `:862` | identity decode. 51 uses. The 4-arg form self-registers (standalone, no `ConstantSet`). |
| `Constant.Enum<E>` | `:733` | `(Class<E>, E default, desc)` | `Enum.valueOf(classe, str)` — **by `name()`**. 7 uses (see the ⛔ enum-`toString` gotcha below). |
| `Constant.Color` | `:543` | `(unit, name, "#rrggbb", desc)` | `Color.decode`; `encodeColor` → `#%02x%02x%02x`. Standalone only: `glyph\Shape.java:602` (`<SHAPE>.color`, unit = Shape class) and `glyph\ShapeSet.java:792` (`<setName>.color`). |
| `Constant.Date` | `:611` | `(String|Date, desc)` | `dd-MMM-yyyy`, `Locale.US`, shared `SimpleDateFormat` under `synchronized`. 1 use. |
| `Scale.Fraction` | `sheet\Scale.java:1124` | `(double, desc)` | extends `Double`, unit `"Interline"`; **507** uses — dimensions as a fraction of the sheet **interline**, converted to pixels via `scale.toPixels(...)`. `Fraction.ZERO` (`:1130`, registered `Scale.ZERO`). Private JAXB ctor `:1137`. |
| `Scale.LineFraction` / `Scale.AreaFraction` | `Scale.java:1308,886` | `(double, desc)` | units `"Line"` (fraction of line thickness; 9 uses) / `"Interline**2"` (20 uses). |
| `Check.Grade` / `Evaluation.Grade` | `check\Check.java:337`, `classifier\Evaluation.java:148` | `(double, desc)` | `extends Constant.Double` (2 / 11 uses). |

⭐ The GUI "Pixels" column (`UnitModel.getValueAt :233-268`) only computes the pixel equivalent for `Scale.Fraction/LineFraction/AreaFraction`, from the **currently selected sheet's** `Scale` (`?` if none).

## 2. Declaring a tunable — the per-class `Constants` pattern

```java
public class StemChecker { ... 
    private static final Constants constants = new Constants();            // 1. one instance per owning class
    ... constants.lengthLow ...                                             // 2. read (field access, then .getValue())
    private static class Constants extends ConstantSet                      // 3. MUST be a nested (member) class
    {
        private final Scale.Fraction blackHigh = new Scale.Fraction(2.5, "High minimum black length for a stem");
        @SuppressWarnings("unused")
        private final Scale.Fraction blackHigh_p1 = new Scale.Fraction(1.25, "Idem for profile 1");   // profile variant (§9)
    }
}
```
(`sheet\stem\StemChecker.java:493-529`; same shape in `Main.Constants :465`, `BookManager.Constants :754`, etc.)

Rules that bite:
- ⭐ **`ConstantSet()` ctor does `getClass().getDeclaringClass().getName()`** (`ConstantSet.java:77`) — the subclass must be a *member* class of the owner; a top-level/anonymous subclass NPEs at construction. The key prefix is the **owner** class FQN (not `…$Constants`): e.g. `org.audiveris.omr.Main.persistBatchCliConstants`, `org.audiveris.omr.sheet.BookManager.useOpus`.
- ⭐ **Every field of a `ConstantSet` subclass must be a `Constant`** — anything else is logged `ConstantSet in unit '…' contains a non Constant field …` and skipped (`:271-281`). So `Constants` classes cannot carry helper state.
- ⭐ **Renaming a field renames its persisted key** — a user's old `run.properties` entry becomes an "unused" key (§4) and the new field silently reverts to source. Moving a class to another package does the same.
- The description string is shown as the GUI tool tip and in `dumpOf`; keep it meaningful.
- **Standalone constants** (no set): use the 4-arg `Constant.String`/`Constant.Color` ctors; they bind immediately (`setUnitAndName` in ctor `:560,868`). They appear in `run.properties` but **not** in the Tools▸Options tree (no `UnitNode` set).
- A `ConstantSet` registers itself at construction (`UnitManager.addSet :83,103`) but its constants only get names/values when the set is first **initialized** (§3).

## 3. Binding & resolution order (the lazy machinery)

```
new Constants()                  → ConstantSet() ctor → UnitManager.addSet(this)   [name added to dirtySets]   (ConstantSet:75-84, UnitManager:103-110)
constants.x.getValue()           → Constant.getTuple → checkInitialized()                                      (Constant:131-140,267)
   while (qualifiedName == null)    UnitManager.checkDirtySets()                                              (UnitManager:175-197)
      → for every dirty set:        ConstantSet.initialize() → getMap() → initMap()                           (ConstantSet:240-290)
          → for each field:            constant.setUnitAndName(unit, fieldName)                               (Constant:390-418)
              → ConstantManager.addConstant(qName, constant)   registers; returns CLI value ?: run.properties value ?: null   (ConstantManager:173-203)
              → setTuple(prop ?: sourceString, decode(..)); then qualifiedName = qName   (LAST)
```

- ⭐ **Resolution order inside `addConstant`**: (1) CLI `Properties` from `Main.getCli().getConstants()` (if the CLI exists *at bind time*), else (2) `run.properties` (loaded once, eagerly, in the `ConstantManager` singleton ctor field `:151`), else (3) source. Run-time `setValue` afterwards replaces the tuple (GUI, `Param` setters).
- ⭐ **All constants of a set bind together** (first access to any one binds all), and `checkDirtySets` binds **every pending dirty set** at once — so a constant's CLI/user override is decided at the moment the *first constant of any then-pending set* is read.
- `Constant.Boolean`-typed reads are the hot path: `isSet()` → `getValue()` → `getCachedValue()` → `getTuple()` → `checkInitialized()` (volatile read of `qualifiedName`, no lock).
- `ConstantManager.constants` (`:148`, `ConcurrentHashMap<qName, Constant>`) is the global registry; **duplicate qualified name with a different instance ⇒ `IllegalArgumentException("Attempt to duplicate constant")`** (`:182-184`). `initMap` re-run for the same instance is fine (`old == constant`).
- **CLI syntax**: `-constant org.audiveris.omr.sheet.BookManager.useOpus=true` (repeatable). ⛔ See the gotchas below and `app-startup-cli-and-config.md` for the `Properties.load` escaping and the `Main.*` ordering problems.

## 4. Persistence — `ConstantManager` (`omr\constant\ConstantManager.java`)

| Piece | Cite | Behavior |
|---|---|---|
| user file | `:137,151` | `CONFIG_FOLDER\run.properties`; loaded once at singleton construction (`UserHolder` ctor → `load :352`); `FileNotFoundException` ⇒ debug log only (`:368-373`). Charset UTF-8 (`:365,438`). |
| `cleanup()` | `:403-421` | for **every registered constant** (not just this run's): `current != source` ⇒ `properties.setProperty(key, currentString)`; `current == source` ⇒ `properties.remove(key)`. Hence the file "really contains only the additions of this user" (class Javadoc `:122-125`). |
| `store()` | `:423-453` | `cleanup()` → `Files.createDirectories(parent)` → `Properties.store(writer, " Audiveris user properties file. Do not edit, unless you know what you are doing")`. Failures only `logger.warn`. |
| triggers | `MainGui:730` (exit), `classifier\ui\Trainer:97`, `BookManager.setCompression :697` (only when the value changed), `Main:294` (batch, iff `persistBatchCliConstants`) | **A killed GUI never saves** (class Javadoc `:117-120`). |
| `getAllProperties/getUnusedUserProperties` | `:214,238` | keys in `run.properties` not matching any registered constant (renamed/removed tunables) — surfaced by Tools▸Options ▸ *Check*. |
| `getUselessKeys` | `:337` | **defined, never called**. |

⭐ `cleanup()` runs **only over constants registered so far**. A user key for a constant whose class was never loaded this session is **kept untouched** (never in `constants`, so never removed) — good (no data loss for unvisited features). ⭐ A value changed on the command line with `-constant` is, in **interactive** mode, persisted at exit like any other change (class Javadoc `:107-112`); in batch only if `persistBatchCliConstants`.

## 5. `ConstantSet` (`omr\constant\ConstantSet.java`)

- `map` = lazily-built `SortedMap<fieldName, Constant>` (`:67,208-216`); `size() :300`, `getConstant(int) :155` (index in sorted-name order — what `UnitModel` uses), `getConstant(String) :169`, `dumpOf() :96` (formatted table incl. origin `[USR]`), `toString() :315` (= short class name, used as tree label), `getName() :226` (= owner FQN).
- **Profile lookup** (`:129-203`): `getConstant(Constant root, int profile)` → `getMap()` (forces init) → `getConstant(root.getName(), profile)`; for `profile<=0` returns the base name, else tries `name_p<profile>`, `name_p<profile-1>` … down to `name_p1`, then base (`suffix(p)` = `""` for p≤0 else `"_p"+p`, `PROFILE_SUFFIX = "_p"`, `:53,331-338`). ⭐ **A missing variant falls back to the next lower**, so you only declare the levels that differ (e.g. `blackRatioLow` has `_p1.._p3`; `gapHigh` has `_p1.._p4`). Returned as raw `Constant` — callers **cast** (`(Scale.Fraction) constants.getConstant(constants.gapHigh, profile)`, `StemChecker:251`; same in 57 files / 134 hits).
- `Profiles.MAX_VALUE = 4` (`sheet\Profiles.java:62`): higher levels exist for relation linking (`RATHER_GOOD_HEAD=3`, `BEAM_SEED=3`, `BEAM_SIDE=4`), not just sheet quality.

## 6. `UnitManager` + the GUI editor

- **`UnitManager`** (`omr\constant\UnitManager.java`) — singleton tree of `Node`s: `PackageNode`s (`Node`/`PackageNode`/`UnitNode` classes) keyed by name in `mapOfNodes` (`:79`) with a `<root>` (`:76,89`); `retrieveUnit :348` creates a `UnitNode` per owner class and `updateParents :421` builds package parents. `dirtySets` (`:82`, a `ConcurrentSkipListSet<String>`) = sets awaiting `initialize()`.
- Maintenance API (all driven from `ui\ConstantsUI` buttons): `dumpAllUnits :206` (everything to the log, alphabetical), `checkAllUnits :139` (constants vs `run.properties` keys; "Non set-enclosed" and "Unused User properties"), **`resetAllUnits :321`** (resets **every** constant to source — including `Main.locale`, history lists, folder choices), `searchUnits :378` (unit name / constant name / description substring), **`preLoadUnits :283`** (uses `org.reflections.Reflections` over the whole `org.audiveris.omr` package to find every `ConstantSet` subclass, then `Class.forName(enclosing)` to force-load the owners — otherwise unloaded classes' constants do not exist in the tree; `RuntimeException` on any load failure; **slow**, done in the `ConstantsUI` ctor `:217`).
- **`UnitModel`** columns: `TREE(Unit) MODIF TYPE UNIT PIXEL VALUE DESC` (`:384-421`). `MODIF` is a checkbox = `!isSourceValue()`; **unchecking it calls `resetToSource()`** (`setValueAt :366-372`); editing `VALUE` calls `constant.setStringValue(value.toString())` (`:355`) and forces a whole-tree repaint (`:359`). ⛔ only `NumberFormatException` is caught (`:361`, shows "Illegal number format"): a bad **enum** or **color** string throws `IllegalArgumentException` out of `setValueAt` (the constant keeps its old value because `decode` throws before `setTuple`). `Boolean` cells use the check-box editor (`UnitTreeTable.getCellEditor :129-156`).
- GUI entry: Tools ▸ *Constants* = `GuiActions.defineConstants` (`res\system-actions.xml:98`) → `ui\ConstantsUI` (search box with forward/back, Dump, Check, Reset). The friendlier Tools ▸ *Preferences* (`ui\action\Preferences`, `AdvancedTopics`) edits a **subset** of the same constants.

## 7. Inventory — where the tunables live

| Group | Examples (qualified owner → fields) |
|---|---|
| Startup / output | `Main` (§2.3 of `app-startup-cli-and-config.md`), `sheet\BookManager` (`useOpus useCompression useSeparateBookFolders useInputBookFolder baseFolder defaultBookFolder defaultImageFolder defaultSigned imageHistory bookHistory historySize`), `ui\action\AdvancedTopics`, `util\OmrExecutors` (`printEnvironment`, **`useParallelism`** default true, `graceDelay` 60 s), `ui\MainGui` (`preloadCostlyPackages`) |
| Defaults feeding `Param`s | `sheet\Scale` (`defaultInterlineSpecification`=0, `defaultBeamSpecification`=0, `Scale.java:1104-1112`), `sheet\Profiles` (`defaultQuality`=`Standard`), `sheet\BarlineHeight` (`defaultBarlineHeight`=`four`), `image\FilterDescriptor` (`defaultKind`), `ui\symbol\MusicFont`/`TextFont` (`defaultMusicFamily`, `defaultTextFamily`), `text\Language` (OCR default languages), `sheet\ProcessingSwitches.Constants` (§10) |
| Algorithm thresholds | the bulk: `sheet\grid\*`, `sheet\stem\*`, `sheet\beam\*`, `sheet\note\*`, `sheet\curve\*`, `sig\inter\*`, `sig\relation\*` (the `Relation.Constants` with `_pN` families), `sheet\rhythm\*`, `glyph\*`, `image\*`, `classifier\*`, `text\*` — mostly `Scale.Fraction` / `Constant.Ratio` |
| UI / debug | `ui\*`, `*\ui\*` (colors, sizes, `printWatch`, `dump*` booleans) |
| Standalone | `Shape.<NAME>.color`, `ShapeSet.<set>.color` (`Constant.Color`), `Constant.doubleZero…`, `Constant.ratioZero…`, `Scale.ZERO` |

Generate the authoritative live list with Tools▸Constants ▸ *Dump* (or `UnitManager.dumpAllUnits`) — it prints each set via `ConstantSet.dumpOf` (`name | type | (unit) | [origin] value | description`).

## 8. `omr\util\param\*` — the layered `Param`

### 8.1 `Param<E>` (`util\param\Param.java`)

`@XmlAccessorType(NONE)`; fields `specific` (persistent), `parent`, `scope` (`@Navigable(false)`; `GLOBAL_SCOPE = "Global"` string `:50`, otherwise the owning `Book`/`SheetStub`). Semantics (`:132-145`): `getValue()` = `specific` if non-null (`isSpecific() :180`), else `parent.getValue()`, else `null`. `setSpecific(e) :220` returns **true iff the value actually changed** (null↔null = false; uses `equals`). `setParent :193`, `setScope :206` (needed after unmarshal — adapters create params with `null` scope). `getSourceValue()` base = `null`.

### 8.2 `ConstantBasedParam<E, C extends Constant<E>>` (`:38`) — the global layer

Wraps a `Constant`; **terminal** (never consults a parent): `getValue() = cst.getValue()` (`:85`), `isSpecific() = !cst.isSourceValue()` (`:91`), `getSpecific() = null` when still at source else the value (`:75`), `getSourceValue() = cst.getSourceValue()` (`:69`). `setSpecific(v)` (`:97-122`): if `v` differs from the current value — `null` ⇒ `cst.resetToSource()` + info log `default.reset.to`; non-null ⇒ `cst.setValue(v)` + info log `default.set.to` (messages in `GlobalMessages`); returns whether it changed. This is how Tools-level/global defaults chosen in the *Book parameters* dialog become `run.properties` entries.

### 8.3 The specialised params (subclasses of `Param`)

| Class | Cite | Value type | Notes |
|---|---|---|---|
| `IntegerParam` / `StringParam` | `util\param\` | `Integer` / `String` | each with a `JaxbAdapter` that marshals **only `getSpecific()`** and unmarshals to a param with `null` scope. `IntegerParam` carries interline & beam thickness (**0 ⇒ "no specification"**, treated as non-specific by `Params.prune`). |
| `InputQualityParam` | `sheet\InputQualityParam.java:35` | `InputQuality` | + `JaxbAdapter`. |
| `FilterParam`, `FilterDescriptor.Default` | `image\FilterParam.java:36`, `image\FilterDescriptor.java:160,53` | `FilterDescriptor` | binarization filter; `FilterDescriptor.defaultFilter` is the global layer. |
| `BarlineHeight.MyParam`, `MusicFamily.MyParam`, `TextFamily.MyParam` | `sheet\BarlineHeight.java:175`, `ui\symbol\MusicFamily.java:167`, `ui\symbol\TextFamily.java:115` | enums | each enum owns a `Constants` default + `ConstantBasedParam` (`BarlineHeight.defaultParam :66`) + a JAXB adapter. |
| `OmrExecutors.Default` | `util\OmrExecutors.java:240-287` | `Boolean` | **hand-rolled** global param over constant `useParallelism` (`defaultParallelism :62`), not a `ConstantBasedParam`. |
| `BookActions…` (`closeConfirmation`) | `sheet\ui\BookActions.java:2630-2663` | `Boolean` | same hand-rolled pattern. |
| `PluginsManager…` , `SheetScaling…` | `plugin\PluginsManager.java:313`, `score\ui\SheetScaling.java:251` | `String` / `Integer` | default-plugin id; GUI scaling spec. |

### 8.4 The per-scope structure — `sheet\Params<P>` (`Params.java:47`)

One structure type per scope, with **nine** params (`XmlElement` names in parentheses): `musicFamily` (`music-font`), `textFamily` (`text-font`), `inputQuality` (`input-quality`), `binarizationFilter` (`binarization`), `interlineSpecification` (`interline`), `barlineSpecification` (`barline-height`), `beamSpecification` (`beam-thickness`), `ocrLanguages` (`ocr-languages`), `switches` (`processing`) (`:57-96`). Two concrete subclasses:

| Subclass | Parent chain set by `setParents` | Cite |
|---|---|---|
| `BookParams extends Params<Object>` | each param's parent = a **global** `ConstantBasedParam`: `MusicFont.defaultMusicParam`, `TextFont.defaultTextParam`, `Profiles.defaultQualityParam`, `FilterDescriptor.defaultFilter`, `Scale.defaultInterlineSpecification`, `BarlineHeight.defaultParam`, `Scale.defaultBeamSpecification`, `Language.ocrDefaultLanguages`, `ProcessingSwitches.getDefaultSwitches()` | `Params.java:246-277` |
| `SheetParams extends Params<Book>` | parent = the **book's** corresponding param (`book.getMusicFamilyParam()`, …, `book.getProcessingSwitches()`) | `:285-314` |

**Lifecycle** (identical in `Book` and `SheetStub`): `initParameters` (migrate old fields → ensure `parameters` exists → `completeParams()` allocates any null param with `null` scope → `setScope(this)`) (`Book.java:1511-1523`, `SheetStub.java:1155-1167`); `setParamParents` links parents (`Book.java:2335-2342`, `SheetStub.java:1575-1582`). **Marshalling is on a pruned shallow clone**: `beforeMarshal` → `xmlParameters = parameters.duplicate()` (`Object.clone`) → `prune()` nulls every non-specific param (and interline/beam == 0, and empty switches) → if the clone is entirely empty it is dropped (`Book.java:419-428`, `SheetStub.java:346-358`); `afterUnmarshal` moves `xmlParameters` into the live `parameters` (`Book.java:367-371`). So the XML contains **only user-specified overrides** under `<parameters>`; the live structure is never touched by JAXB (thread-safety for parallel store). Old (pre-`<parameters>`) per-field `old_*` elements are migrated by `migrateOldParams` (`Book.java:1804-1840`) — **it does not migrate `barline-height`/`interline`** (they never existed as old fields).

⭐ **Effective value** of e.g. the music font for a sheet = `stub.params.musicFamily.getValue()` → stub specific → else book specific → else `MusicFont.defaultMusicParam` (a `ConstantBasedParam`, i.e. `run.properties` / CLI / source).

## 9. Processing switches, profiles, input quality

- **`ProcessingSwitch`** (`sheet\ProcessingSwitch.java:50`) — enum of 21 supported boolean switches (+ 4 obsolete; `bracedToConnectedPartBelow` is a fork addition), each bound to a backing `Constant.Boolean` in **`ProcessingSwitches.Constants`** (`ProcessingSwitches.java:190-272`; **the enum references `ProcessingSwitches.constants.<x>` in its constant declarations `:53-87`**). Groups (EnumSet ranges, **declaration order matters**, `:97-127`): *staff* `oneLineStaves fourStringTablatures fiveLineStaves(true) drumNotation sixStringTablatures`; *item* `smallHeads smallBeams crossHeads tremolos fingerings frets pluckings partialWholeRests multiWholeHeadChords(true) chordNames lyrics(true) lyricsAboveStaff articulations(true) dynamicsAboveStaff(true) dynamicsBelowStaff(true)`; *processing* `keepGrayImages indentations(true) bothSharedHeadDots disconnectedBracedParts bracedToConnectedPartBelow(fork) implicitTuplets`; *obsolete* `poorInputMode smallBlackHeads smallVoidHeads smallWholeHeads` (all other defaults `false`). `supportedSwitches = range(oneLineStaves, implicitTuplets)`. `getText()` prefers the resource bundle key `<name>.text` else the constant's description; `getTip()` reads `<name>.toolTipText` (**throws** if absent).
- **`ProcessingSwitches`** (`:49`) — `EnumMap<ProcessingSwitch, Param<Boolean>>`. Three flavours: global **`DefaultSwitches`** (`:277-286`; each entry a `ConstantBasedParam` over the switch's constant, scope `GLOBAL_SCOPE`; singleton via `getDefaultSwitches() :174` with an explicit `constants.initialize()` "workaround for elaboration circularity"), and per-book/per-sheet instances of plain `Param<Boolean>` whose parents are wired by `setParent` (`:140-149`). `getValue(key) :114` = chained `Param.getValue()`. JAXB: `JaxbAdapter` (`:294-398`) marshals a flat `<switch key="…">true|false</switch>` list of **specific entries only**; unmarshal converts obsolete keys — `smallBlackHeads` → `smallHeads` (info log), the other obsolete ones are ignored — and back-fills missing entries with empty params. Registered at **package level** (`sheet\package-info.java:12`).
- **Consumers** (read `stub.getProcessingSwitches().getValue(ProcessingSwitch.x)`): `SystemManager:177,232` (indentations), `BinaryStep:94` (keepGrayImages), `BeamsBuilder:244`/`SpotsBuilder:136,242`/`CueBeamsStep:84` (small beams/heads), `ChordsBuilder:355`, `NoteHeadsBuilder:2339`, `DotFactory:482`, `InterFactory:196`, `DynamicsInter:284`, `AugmentationDotInter:666`, `MeasureRhythm:137` (implicitTuplets), `TextBuilder:630`/`TextRole:225` (lyrics…), `ShapeSet:1047`, `Staff:1705`, `SystemInfo:1110,1489`, `BarsRetriever` (`disconnectedBracedParts` + fork `bracedToConnectedPartBelow`, both in `isTrueBraceGroup`), `ClustersRetriever:298`; edited in `score\ui\BookParameters` (`:555,1044`).
- **`InputQuality`** (`sheet\InputQuality.java:32`) — `Synthetic | Standard | Poor`, `implements Tipped`. **`toString()` returns the *localized* label** (`:56-60`) — central to the ⛔ enum-`toString` gotcha below.
- **`Profiles`** (`sheet\Profiles.java:34`) — int levels `STRICT=0`, `STANDARD=1`, `MANUAL=2`, `POOR=2`, `RATHER_GOOD_HEAD=3`, `BEAM_SEED=3`, `BEAM_SIDE=4`, `MAX_VALUE=4` (`:41-62`) + the global `defaultQualityParam` (`ConstantBasedParam` over `Constant.Enum<InputQuality> defaultQuality = Standard`, `:65-67,84-87`).
- **Quality → profile**: `SheetStub.getProfile :939-946` (`Synthetic→STRICT`, `Standard→STANDARD`, `Poor→POOR`); `SystemInfo.getProfile :1014`.

## 10. Recipes

**Add a tunable.** In the owning class's `Constants` add `private final Scale.Fraction foo = new Scale.Fraction(0.5, "What foo controls");` (pick the type from §1; use `Scale.Fraction` for anything proportional to the staff), read it as `scale.toPixels(constants.foo)` / `constants.foo.getValue()`. If a stricter/looser variant is needed for `Poor`/`Synthetic` sheets add `foo_p1`, `foo_p2`… (+ `@SuppressWarnings("unused")`) and read via `constants.getConstant(constants.foo, profile)` + a cast. No registration step — the name appears in the GUI tree once the owning class is loaded (`preLoadUnits`).

**Override for one run.** `audiveris -batch -constant org.audiveris.omr.sheet.stem.StemChecker.lengthLow=1.5 … book.omr` (full owner FQN + field; not for `Main.*` — see `app-startup-cli-and-config.md` ⛔). **Persist an override:** change it in Tools▸Constants and exit normally (or edit `run.properties`: `<ownerFQN>.<field>=<value>`). **Reset one:** untick *Modif* in the editor (→ `resetToSource`) or delete the line; **reset all:** the editor's Reset button (also clobbers locale/folders/history). **Per-book setting** (interline, font, quality, language, switches): Book ▸ *Parameters* dialog → stored in that `.omr`'s `book.xml` `<parameters>`; **per-sheet**: same dialog on a sheet → `sheet#N` stub parameters.

## Cross-subsystem dependencies

- → `app-startup-cli-and-config.md` (`-constant` CLI option, `run.properties` location/triggers, `Main.Constants`, `BookManager.Constants`).
- → `book-sheet-model.md` / `persistence-omr-format.md` (`Book`/`SheetStub` `<parameters>` element, `beforeMarshal/afterUnmarshal`, `migrateOldParams`, schema/version upgrade).
- → `steps-*.md`, `sig-inters-and-relations.md` (the actual thresholds: per-owner `Constants`, `_pN` profile families, `Relation` classes with `getXGapMaximum(profile)` style getters, e.g. `AlterHeadRelation:157-176`), `classifier-and-shapes.md`, `text-ocr-tesseract.md` (`Language.ocrDefaultLanguages`, `useOCR`).
- → `ui-swing.md` (`ConstantsUI`, `Preferences`/`AdvancedTopics`, `score\ui\BookParameters`/`SheetScaling`, `UnitTreeTable`).
- → `utilities-and-math.md` (`Navigable`, `Jaxb`, `OmrExecutors.Default` param).

## Non-obvious gotchas

- ⭐ **Constants are not final-per-run.** Anything reading `getValue()` sees the *current* tuple; the GUI/`Param` setters can change it mid-session, so don't cache a constant's value in a static unless a stale value is acceptable.
- ⭐ **`isSourceValue()` compares strings**, so setting a `Double` to `1` vs source `1.0` is "different" only if the formatted string differs (`setValue` stores `value.toString()`, `Constant:430`); `Boolean`/`Integer` are exact.
- ⭐ **All constants of a set are bound together** at the first read of any constant in any pending set (§3) — a CLI/`run.properties` override is therefore fixed at that moment.
- ⭐ **Unknown keys in `run.properties` are harmless** (listed as "unused" by Check) but also **never auto-cleaned** unless the owning class is loaded and the value equals source.
- ⭐ The persisted value for a global *default* chosen in the Book-parameters dialog is a normal `run.properties` constant (`ConstantBasedParam.setSpecific` → `cst.setValue`), not a separate file — so `Reset all constants` also resets those defaults.
- ⭐ `Params.prune` treats **interline/beam `0`** as "unspecified" (`Params.java:188-204`) — a user can never *specify* 0.
- ⭐ `Params.duplicate()` is a **shallow** `Object.clone` (`:257,296`): both structures share the same `Param` objects; safe only because `prune()` just nulls fields on the clone.
- ⛔ **Suspected — hang on a non-reloadable persisted enum value.** `Constant.setValue` stores `value.toString()` (`Constant.java:430`) but `Constant.Enum.decode` uses `Enum.valueOf(name)` (`:754-757`). Enums used as `Constant.Enum` whose `toString()` is **overridden** write the display text, which cannot be decoded next launch: `BarlineHeight` (`toString` → `ct.trans(name()+".text")`, `BarlineHeight.java:121-124`; texts `4`, `2, then 4`, `2`, `1, then 2` vs names `four/twoThenFour/two/oneThenTwo`), `MusicFamily` (`MusicFamily.java:135-138`; `Finale Jazz` vs `FinaleJazz`, `Jazz Perc` vs `JazzPerc`, `Musical Symbols` vs `MusicalSymbols`), `InputQuality` (`InputQuality.java:56-60`; localized — `Gering`/`Médiocre`/`标准` in non-English locales, same as the name only in English for `Standard/Poor/Synthetic`) and `FilterKind` (`image\FilterKind.java:74-77`; `Global`/`Adaptive` vs names `GLOBAL`/`ADAPTIVE` — whether its constant `FilterDescriptor.defaultKind` is ever written through `setValue` was not traced, U2). **Not affected** (no `toString` override): `TextFamily`, `OmrStep`, `Versions.Frequency`. Path: Book-parameters dialog at *global* scope → `ConstantBasedParam.setSpecific` → `cst.setValue(e)` → `cleanup()` writes the label → next start `setUnitAndName` → `decode` throws `IllegalArgumentException` → **caught at `Constant.java:413-417` (log + `printStackTrace`) *before* `qualifiedName` is assigned (`:411`)** → the constant never initializes and every later `getValue()` spins in `checkInitialized`'s `while (qualifiedName == null)` loop (`:136-139`, calling `checkDirtySets` forever) — an **infinite loop/hang at first use**. Also true for any hand-edited bad value (e.g. `Integer`/`Enum` typo in `run.properties`). Source-read; not executed (U1). *(Per-book XML is unaffected: JAXB marshals enums by `name`.)*
- ⛔ **`checkInitialized` spin is unbounded** (`Constant.java:131-140`): the counter `i` is unused and there is no timeout; any `Constant` that is never given a name (e.g. a `Constant` instantiated outside a `ConstantSet` without the unit/name ctor, or whose `setUnitAndName` threw) hangs the first caller silently.
- ⛔ **`Constant.Enum.setValue` for enums with custom `toString` also breaks `isSourceValue()`** (`sourceString = defaultValue.name()` `:749` vs `currentString = toString()`), so e.g. choosing the default `BarlineHeight.four` explicitly leaves the constant flagged "modified" and writes `run.properties` `…defaultBarlineHeight=4`.
- ⛔ **`Boolean.valueOf` leniency**: a typo like `True1`/`yes` in `run.properties`/`-constant` silently becomes `false` (`Constant.java:520-523`), no warning.
- ⛔ **`ConstantSet.initMap` early `return` on a null field** (`:265-269`) leaves `map` null but has already named the earlier constants; a later retry names them again (idempotent for the registry, but re-applies CLI/user values over any run-time `setValue` made in between). Rare (needs access during the set's own construction).
- ⛔ **Dead/unused**: `Constant.Angle` (0 uses), `ConstantManager.getUselessKeys`, `UnitManager`'s doc claims "DEFAULT and/or USER property files" (`package-info.java:31`) — there is **no DEFAULT file**, only source + `run.properties`; `ProcessingSwitch` Javadoc `:44-47` says `omr.xml` — the book file is `book.xml` (`Book.java:145`).
- ⛔ **`UnitManager.checkDirtySets`** is called from arbitrary threads while iterating a `ConcurrentSkipListSet` and `initialize()`-ing sets that may be mid-construction; correctness relies on `ConstantSet.map` being assigned last and `Constant.qualifiedName` being volatile (it is). Don't add constant-reading code to a `ConstantSet` subclass constructor/initializer.
- ⛔ **Elaboration cycles**: `ProcessingSwitch` constants dereference `ProcessingSwitches.constants` at enum-init; `ProcessingSwitches.getDefaultSwitches` pre-initializes the set for that reason (`:176-180`). Similar "cannot be an application Constant, for elaboration dependencies" notes exist in `LogGuiAppender:46` and `UnitManager.preLoadUnits :311`. New static-init chains that touch `Constants` of classes already mid-load can deadlock/NPE — mirror the existing workaround.

## UNCLEAR — needs verification

- **U1.** Run-time confirmation of the two ⛔ hangs/ignores: (a) set a global default `BarlineHeight`/`MusicFamily` via the Book-parameters dialog, exit, relaunch and observe the first read; (b) write an invalid `Integer` into `run.properties` and relaunch. (Also the sibling claim in `app-startup-cli-and-config.md` that CLI cannot override `Main.*`.)
- **U2.** Whether `FilterDescriptor.defaultKind` (`Constant.Enum<FilterKind>`) is ever written via `setValue` (its `FilterKind.toString` returns `Global`/`Adaptive`, not the enum names) — `FilterDescriptor.Default` was not read. `TextFamily`, `OmrStep`, `Versions.Frequency` were grepped and have **no** `toString` override; `MusicFont/TextFont` default-constant write paths not traced.
- **U3.** Counting method limits: 1,218 = regex `new (Constant|Scale).<Type>` + 3 specific classes; multi-line `new\nConstant.X` splits, constants created by non-`new` factories, or `ConstantSet`s outside `app\src\main\java` (e.g. `omrdataset`, tests) are not counted.
- **U4.** `Language.ocrDefaultLanguages`, `MusicFont.defaultMusicParam`, `TextFont.defaultTextParam` and `FilterDescriptor.Default` bodies were not read (assumed `ConstantBasedParam`/custom param over a constant by pattern; `FilterDescriptor.Default` is a hand-rolled `Param` per its `extends Param<FilterDescriptor>` at `:160`).
- **U5.** `BookParameters` (`score\ui`) dialog logic (how global-scope edits vs book-scope edits are routed to `ConstantBasedParam.setSpecific` vs book `Param.setSpecific`) — only its `setModels` call sites were cited.
- **U6.** Full per-owner list of `_pN` families and which `profile` each caller passes (only `StemChecker`, `AlterHeadRelation` and counts were sampled).
- **U7.** `ConstantsUI`'s *Check*/search behavior beyond what `UnitManager` exposes (bodies of the Swing actions below `:239` not read).

---
*Authoring basis:* read in full — `omr\constant\{Constant,ConstantSet,ConstantManager,UnitManager,package-info}.java`, `omr\constant\UnitModel.java` (all but imports), `omr\util\param\{Param,ConstantBasedParam,IntegerParam,StringParam}.java`, `omr\sheet\{Params,ProcessingSwitches,ProcessingSwitch,Profiles,InputQuality,InputQualityParam}.java`, `omr\ui\PixelCount.java`; read in relevant part — `omr\constant\UnitTreeTable.java` (editor/renderer selection), `omr\ui\ConstantsUI.java` (actions + ctor), `omr\Main.java` (static init + constants), `omr\sheet\Book.java` (param fields, `beforeMarshal/afterUnmarshal`, `initParameters`, `setParamParents`, `migrateOldParams`), `omr\sheet\SheetStub.java` (`initParameters`, `setParamParents`, `getProfile`, marshal hooks), `omr\sheet\Scale.java` (`Fraction/LineFraction/AreaFraction`, default-spec params/constants), `omr\sheet\BarlineHeight.java`, `omr\util\OmrExecutors.java` (`Default` param), `omr\sheet\stem\StemChecker.java` and `omr\sig\relation\AlterHeadRelation.java` (profile pattern), `omr\glyph\{Shape,ShapeSet}.java` (standalone `Constant.Color`), `omr\ui\action\AdvancedTopics.java` (constants). `MusicFamily`/`FilterDescriptor`/`InputQuality` resource `.text` values by grep. Counts by `Select-String` over `app\src\main\java`. **Not read:** `Node`/`PackageNode`/`UnitNode`, `TextFamily`, `FilterParam`, `Language`, `MusicFont`/`TextFont`, `BookParameters`, `SheetScaling`, the `Check`/`Evaluation` grade classes, and every threshold-bearing `Constants` class other than the ones named above. **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
