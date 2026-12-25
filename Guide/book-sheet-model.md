# Audiveris — Book / Sheet / Page / Score / Part / Staff / System Data Model

> **What this file is.** Scope: the FIELD-LEVEL domain model that every pipeline step reads and writes — `omr\sheet\Book`, `SheetStub`, `Sheet`, `Picture`, `Scale`, `Skew`, `Staff`/`StaffLine`/`LineInfo`/`StaffManager`, `SystemInfo`/`SystemManager`, `Part`, `omr\score\Page`/`Score`/`LogicalPart` (+ the soft-reference classes `PageRef`/`SystemRef`/`PartRef`/`PageNumber`), `PlayList`, and the two big indices (`GlyphIndex`, `InterIndex`). It gives what each class HOLDS, which collection is persistent vs transient, the Sheet↔Page↔Score↔Part↔Staff↔System relationships, and the invariants that tie them. LIFECYCLE / CREATION ORDER / STEP DISPATCH live in `architecture-and-pipeline.md` (§2-§3) and are only cross-referenced here; the on-disk `.omr` zip, JAXB mechanics and version upgrade live in `persistence-omr-format.md`. **Live source wins over this Guide** — re-verify `path:line` cites before editing. Depth: ✅ source-verified for everything cited with `path:line`; anything not confirmed is in `## UNCLEAR`. Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` below is shorthand for `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`.

## 0. 60-second orientation

- **Three-tier physical/logical split.** `Book` (always in memory; = `book.xml`) holds a list of light **`SheetStub`**s (one per input image) and a list of logical **`Score`**s (= MusicXML *movements*). The heavy **`Sheet`** (= `sheet#N/sheet#N.xml`) is loaded on demand and swapped out again. A `Sheet` contains **`Page`**s (a page ≠ a sheet when an indented system starts a new movement mid-sheet), a `Page` contains **`SystemInfo`**s, a system contains **`Part`**s (vertical) and **`MeasureStack`**s (horizontal), a part contains **`Staff`**s and **`Measure`**s. (`omr\sheet\Sheet.java:146`, `omr\score\Page.java:63`, `omr\sheet\SystemInfo.java:96`, `omr\sheet\Part.java:113`)
- **Soft references keep the swap-out working.** Everything the book needs while sheets are swapped out lives in the stub as `PageRef` → `SystemRef` → `PartRef` (persisted in `book.xml`), and in each `Score` as `PageNumber(sheetNumber, sheetPageId)`. A `Score` NEVER holds a `Page` — it resolves one through `book.getStubs().get(n-1).getSheet().getPages().get(id-1)` (`omr\score\Score.java:484-489`), which **loads the sheet**.
- **Everything is addressed by 1-based, sheet-wide, positional ids** — stub `number` (1..N in book), `Page.id` (1..n in sheet), `SystemInfo.id` (1..S in sheet), `Staff.id` (1..K in sheet, layout order). `getStaff(id-1)`, `pageRefs.get(id-1)`, `systems.get(index)` are the conversion idiom; ids are NOT stable keys (they are renumbered on remove, §5.6/§6.4).
- **`@XmlAccessorType(NONE)` everywhere** — only fields/methods carrying an `@Xml*` annotation are persistent; every other field listed below as "Transient" is rebuilt in `initTransients`/`afterReload` (§3, §5.5).
- **Two sheet-wide index objects**: `GlyphIndex` (weak-ref glyph registry, persistent as `<glyph-index>`) and `InterIndex` (all inters of all systems; **rebuilt on reload, not persisted**). Both draw ids from the **same** `Sheet.lastPersistentId` generator, so glyph ids and inter ids never collide (`Sheet.java:177-179`, `InterIndex.java:83`, `GlyphIndex.java:256`).

### 0.1 Containment / relationship map

```
Book (book.xml <book>, always in memory)                          omr\sheet\Book.java:134
 ├─ stubs : List<SheetStub>   <sheet number= version= invalid=>    persistent, ALWAYS in memory
 │    ├─ pageRefs : List<PageRef>   <page id= movement-start= delta-measure-id=>     (index i  <->  sheet.pages[i], id = i+1)
 │    │     └─ systems : List<SystemRef>  <system>                                   (index j  <->  page.systems[j])
 │    │           └─ parts : List<PartRef>  <part name= logical-id= manual=> + <staff-configuration>   (index k <-> system.parts[k])
 │    ├─ doneSteps : EnumSet<OmrStep>   <steps>  (@XmlList, stored by NAME)
 │    ├─ parameters : SheetParams       <parameters>  (pruned: only "specific" values)
 │    └─ sheet : Sheet   (transient, volatile, null when swapped out) ──────────┐
 └─ scores : List<Score>   <score logicals-locked=>                              │ loaded from sheet#N/sheet#N.xml
      ├─ pageNumbers : List<PageNumber>  <page sheet-number= sheet-page-id=>     │ by SheetStub.getSheet()
      └─ logicalParts : List<LogicalPart> <logical-part id= name= abbreviation= midi-program=>
                                                                                  ▼
Sheet (sheet#N.xml <sheet last-persistent-id=>)                                omr\sheet\Sheet.java:146
 ├─ picture : Picture  (width,height, images{GRAY,BINARY,HEAD_SPOTS})            persistent
 ├─ scale : Scale ; skew : Skew                                                  persistent
 ├─ pages : List<Page>  <page id= measure-count=>                                persistent
 │    └─ systems : List<SystemInfo> <system id= indented=>   (marshal order: id,indented,stacks,parts,partGroups,freeGlyphs,sig)
 │         ├─ stacks : List<MeasureStack>          ├─ parts : List<Part> → staves: Staff|OneLineStaff|Tablature, measures: Measure
 │         ├─ partGroups : List<PartGroup>         ├─ freeGlyphs : Set<Glyph> (IDREF)   └─ sig : SIGraph  (via SigValue adapter)
 └─ glyph-index : ArrayList<Glyph> (via Sheet.getGlyphIndexContent adapter)       persistent (surviving, GC-dependent — see §8.1)
 transient: stub, interIndex, staffManager, systemManager, lagManager, filamentIndex, locationService, errorsEditor, controllers
```

### 0.2 "Which object do I hold → how do I reach the others"

| From | To | How |
|---|---|---|
| `SheetStub` | `Sheet` | `getSheet()` (lazy, may unmarshal; `SheetStub.java:958`); `hasSheet()` tests without loading (`:1144`) |
| `Sheet` | `SheetStub`/`Book` | `getStub()` (`Sheet.java:1121`), `stub.getBook()` |
| `Page` | `PageRef` | `getRef()` = `stub.getPageRefs().get(id-1)` (`Page.java:449-456`) |
| `PageRef` | real `Page` | `getRealPage()` = `stub.getSheet().getPages().get(getIndex())` (`PageRef.java:273-277`) — **loads sheet** despite the "Avoid loading!" comment |
| `Page` | `Score` | `getScore()` caches `book.getScore(this)` (`Page.java:466-473`) — see ⛔ §6.3 |
| `Score` | `Page`s | `getPages()` (loads every sheet!), `getFirstPage()`, `getPage(PageNumber)` (`Score.java:484,619`) |
| `Score` | `PageRef` (no load) | `getPageRefs(stubs)`, `getFirstPageRef()`, `PageNumber.getPageRef(book)` (`PageNumber.java:137-148`) |
| `SystemInfo` | `SystemRef` | `getRef()` (`SystemInfo.java:1027`) — rebuilds refs for old .omr when the pageRef has none |
| `Part` | `PartRef` | `getRef()` (`Part.java:914-930`; returns **null** for old .omr whose pageRef has no systems) |
| `Part` | `LogicalPart` | `getLogicalPart()` = `page.getScore().getLogicalPartById(part.id)` (`Part.java:760-771`) |
| `Staff` | `Part`/`SystemInfo` | transient `part`, `system` fields, set in `Sheet.initTransients` (`Sheet.java:1270-1279`) |
| any | `StaffManager` staff | `sheet.getStaffManager().getStaff(id-1)` |

## 1. `Book` (`omr\sheet\Book.java`, 3100+ lines)

One input file = one book = one `.omr`. `@XmlRootElement(name="book")`, `@XmlAccessorType(NONE)` (`:132-133`). JAXB context is a static lazily-built `JAXBContext.newInstance(Book.class)` (`:2902-2911`). Constant `BOOK_INTERNALS = "book.xml"` (`:145`).

### 1.1 Fields

| Field | Kind | XML | Meaning / gotcha |
|---|---|---|---|
| `version` | persistent | `@XmlAttribute software-version` (`:156`) | Audiveris version that last operated; **rewritten at each `storeBookInfo` to the OLDEST of the valid sheet versions** (`:2568-2573`, `getOldestSheetVersion :909`). |
| `build` | persistent | `software-build` (`:160`) | Git commit hash (`WellKnowns.TOOL_BUILD`), set only when null (`:1570-1572`). |
| `alias` | persistent | `alias` (`:164`) | Alias (from `AliasPatterns`) replacing the file name as `radix`. |
| `path` | persistent, `final` | `path` + `Jaxb.PathAdapter` (`:174-176`) | Input image path at creation time; **null for a compound book** (`createBook`, `:2871`); may be invalid on another machine. |
| `dirty` | persistent | `dirty` + `BooleanPositiveAdapter` (`:179`) | "scores must be updated"; written only when true. |
| `parameters` | **transient live** | — | `BookParams`; never touched by JAXB (thread-safe reads while storing). |
| `xmlParameters` | transient shadow | `<parameters>` (`:196`) | Pruned **clone** of `parameters` that exists only inside `beforeMarshal`…`afterMarshal` / `afterUnmarshal` (`:419-428, 358-372`). §1.3. |
| `sheetsSelection` | persistent | `sheets-selection` (`:213`) | Spec string like `1-3,5,10-12,30-`; only valid stubs are processed. |
| `stubs` | persistent | `<sheet>` list (`:224`) | `List<SheetStub>`; **all stubs always in memory**. |
| `scores` | persistent | `<score>` list (`:233`) | Logical movements, *derived* data (rebuilt by `updateScores`/`createScores`). |
| `lock` | transient | — | `ReentrantLock`: guards **all access to the `.omr` zip** (held in `loadBook`, `store`, `storeSheet`, `getSheet` unmarshal, `DataHolder.getData`). Lock order observed: `SheetStub.lock` → `Book.lock`. |
| `radix`, `bookPath`, `printPath`, `exportPathSansExt` | transient | — | `radix` = file name sans ext (or alias); `bookPath` = where the `.omr` lives (null until first store). |
| `pauseRequired`, `closing`, `modified` | transient, `volatile` | — | `modified` is the *book-level* flag; `isModified()` ORs in `repository` and every stub (`:1721-1738`). |
| `repository` | transient | — | Book-level `SampleRepository`. |
| `promptedForUpgrade`, `stubsToUpgrade`, `bookUpgraded` | transient | — | Upgrade bookkeeping (see `persistence-omr-format.md` §9). `isUpgraded()` = `bookUpgraded` OR any stub upgraded (`:1787-1796`). |
| `old_musicFamily` … `old_switches` (7) | deprecated persistent | `music-font`, `text-font`, `input-quality`, `binarization`, `beam-specification`, `ocr-languages`, `processing` (`:284-317`) | Legacy per-book `Param`s; migrated into `BookParams` by `migrateOldParams` (`:1804-1840`) then nulled → never re-written. (`old_binarizationFilter` is the one lacking `@Deprecated`, `:300`.) |

Constructors: private no-arg for JAXB (`:325`, sets `path=null`); `Book(Path inputPath)` calls `initTransients(nameSansExt, null)` (`:335-342`); static `createBook(Path)` builds a path-less compound book (`:2871-2879`).

### 1.2 `initTransients` — what a loaded/created book guarantees (`:1535-1626`)

1. `initParameters()` (migrate olds → `completeParams()` → `setScope(this)`) then `setParamParents()` (`:1538-1539`).
2. every stub: `stub.initTransients(this)` (`:1541-1543`).
3. alias lookup if none and `path != null` (`:1545-1556`); `radix` from alias/name/bookPath (`:1558-1568`).
4. `build`/`version` defaults (`:1570-1575`); if `version` already present and `constants.checkBookVersion` (default **true**, `:3101`) → `Versions.check` switch (`:1579-1620`). **All three `case` arms `return`**, so `stubsToUpgrade = getStubsToUpgrade()` (`:1623`) is reached only for a new book / when the check is off — in practice the lazy getter (`:1306`) does the work later. Return `false` ⇒ the caller discards the book (`PROGRAM_TOO_OLD`).

### 1.3 Parameters: the pruned-copy pattern (`Params.java`, `Book.java:419-428`)

`BookParams`/`SheetParams` (`omr\sheet\Params.java:246,285`) hold 9 params: `musicFamily`, `textFamily`, `inputQuality`, `binarizationFilter`, `interlineSpecification`, `barlineSpecification`, `beamSpecification`, `ocrLanguages`, `switches` (XML names `music-font`, `text-font`, `input-quality`, `binarization`, `interline`, `barline-height`, `beam-thickness`, `ocr-languages`, `processing`, `Params.java:56-96`). Scope chain: **constant default → Book params → SheetStub params** (`setParents`, `:264-276, 303-314`). Storage rule: `beforeMarshal` does `parameters.duplicate()` (a **shallow `Object.clone()`**, `:253-260`) then `prune()` nulls every param without a *specific* value on the **clone only** (`:166-211`; `interline`/`beam` of `null` or `0` count as "no value"); if the clone ends empty the whole `<parameters>` element is omitted. After unmarshal, `afterUnmarshal` promotes `xmlParameters` to `parameters` (`:367-372`) and `initParameters` calls `completeParams()` to refill the nulls. Regression test: `app\src\test\java\org\audiveris\omr\sheet\ParametersMarshalTest.java:44` (parameters stay readable while another thread marshals).

### 1.4 Stub / score management

- `createStubs()` (`:577-590`): `ImageLoading.getLoader(path)`; one `new SheetStub(this, i)` per image (1-based). A book from an `.omr` never calls it — stubs come from JAXB.
- `getStub(n)` (`:1250`), `getStubs(Collection<Integer>)` (`:1277`), `getValidStubs()` (`:1434`), `getValidSelectedStubs()` (`:1411`), `getFirstValidStub()` (`:781`).
- **Scores are derived data.** `createScores(validSelectedStubs, theScores)` (`:537-568`): iterate stubs; an invalid / not-selected / no-pageRef stub **breaks** the current score; a `PageRef` with `isMovementStart()` starts a new score; each page adds `PageNumber(stubNumber, pageRef.getId())` and — **only if `stub.hasSheet()`** — calls `page.setScore(score)` (`:559-562`; the only call site of `Page.setScore`, see ⛔ §6.3).
- `updateScores(currentStub)` (`:2663-2740`, `synchronized`): if no scores, `createScores`; else (1) purge `currentStub`'s `PageNumber`s from all scores, (2) re-insert its pageRefs: a non-`movementStart` first page tries to extend the score of the **previous valid-selected stub's last pageRef** (`scoreOf(refAbove)`), else a new `Score` inserted at `getScoreInsertionIndex`; a `movementStart` page always opens a new `Score`, (3) merge with the following stub's first page's score if that page is not a movement start (`Score.mergeWith`), (4) purge empty scores. `clearScores()` (`:466`) just empties the list.
- `getScore(Page)` / `getScore(PageRef)` (`:1059-1093`): the Page version delegates to `Score.getPageIndex(page)` → sheet-number-only match (⛔ §6.3); the PageRef version is exact (`sheetNumber` + `id`).
- `removeStub`, `resetTo(LOAD|BINARY)` — lifecycle, see `architecture-and-pipeline.md` §2.

### 1.5 Static helpers

`loadBook(Path)` (`:2994-3049`, reads `book.xml` only; sheets NOT loaded), `store`/`storeBookInfo` (`:2441,2459,2565`), `openBookFile(Path)` (static; **`FileSystems.newFileSystem(bookPath,(ClassLoader)null)`**, `:3064-3083`) vs the instance `openBookFile()` which uses `ZipFileSystem.open` (`:1855-1859`) — two different zip-open paths (§persistence-omr-format §2), `generateSchema` (`:2889`), `batchUpgradeBooks` (`:2823`).

## 2. `SheetStub` (`omr\sheet\SheetStub.java`)

The light per-sheet record that survives swap-out. `@XmlAccessorType(NONE)` (`:105`); **no `@XmlRootElement`** (it is only ever the `<sheet>` child of `<book>`).

| Field | Kind | XML | Notes |
|---|---|---|---|
| `number` | persistent `final int` | `@XmlAttribute number` (`:127`) | 1-based rank in book; JAXB no-arg ctor sets 0 (`:253`). |
| `versionValue` | persistent `volatile String` | `version` (`:135`) | Version that last operated on **this sheet**; may be older than the book's. `getVersion()` falls back to `book.getVersion()` when null (`:1086-1093`). **Set to `TOOL_REF` right after every sheet load** (`getSheet :1012`). |
| `sheetInput` | persistent | `<input>` (`:143`) | `SheetInput{path, number}` (`:1782`) — image file + rank within it; **absent ⇒ same as book input** (lazy `new SheetInput(book.getInputPath(), number)`, `:1043-1050`). |
| `invalid` | persistent | `invalid` + `BooleanPositiveAdapter` (`:157`) | Sheet has no music. Invalid stubs keep only LOAD+BINARY in `doneSteps` (`initTransients :1187-1189`, `invalidate :1205-1219`). |
| `parameters`/`xmlParameters` | live / shadow | `<parameters>` (`:168-175`) | same pruned-copy pattern as Book (`:349-358`). |
| `doneSteps` | persistent `final EnumSet<OmrStep>` | `@XmlList <steps>` (`:180-182`) | Stored **by enum name**; order of `OmrStep` = execution order (arch §3.1). `getLatestStep()` = last `isDone` in enum order (`:780-791`). |
| `pageRefs` | persistent | `<page>` list (`:187`) | `List<PageRef>`. |
| `lock` | transient `final ReentrantLock` | — | processing lock. |
| `book`, `sheet` (volatile), `currentStep` (volatile), `modified` (volatile), `upgraded` (volatile), `assembly` | transient | — | `modified` → also sets **`book.setModified(true)` + `book.setDirty(true)`** (`setModified :1559-1567`). `upgraded` flag drives re-storing without a user edit. |
| `old_*` (6) | deprecated persistent | `music-font`, `text-font`, `input-quality`, `beam-specification`, `ocr-languages`, `processing` (`:218-246`) | Migrated by `migrateOldParams` (`:1326-1357`). No `old_binarization` here (sheet-level binarization is natively in `parameters`). |

Constructors: `SheetStub(Book, int)` (`:264`); **copy ctor** `SheetStub(book, number, oldStub)` (`:279-293`) used by `PlayList.buildCompound`: copies `versionValue`, `sheetInput`, `invalid`, `doneSteps`, `pageRefs` (**shares the same `PageRef` instances** with the old stub — author's own `/// ??? TODO: To be checked`, `:292`; note `PageRef.stub`/`sheetNumber` still point at the OLD stub, §5.6).

Key members: `checkSystems()` (`:369-381`, fills missing `SystemRef`s of an old .omr by **loading** the sheet), `storeSheet()` (`:1642-1661`), `swapSheet()` (`:1671-1700`), `getSheet()` (`:958-1033`; double-checked locking; unmarshal then `sheet.afterReload(this)` then `setVersionValue(TOOL_REF)`), `initTransients(Book)` (`:1178-1197`, builds `SheetAssembly` in GUI), `removePageRef` (`:1465`, plain `pageRefs.remove`, no renumbering — ⛔ §6.4).

`SheetStub.close()` (`:403-413`) only checks whether the book still has stubs and, if none, closes the book — despite its Javadoc it removes nothing itself (removal is `Book.removeStub`).

## 3. `Sheet` (`omr\sheet\Sheet.java`)

`@XmlRootElement(name="sheet")` (`:145`). Heavy per-image state. `INTERNALS_RADIX = "sheet#"` (`:157`); XML file name = `sheet#N.xml` (`getSheetFileName :1636`).

| Field | Kind | XML | Notes |
|---|---|---|---|
| `lastPersistentId` | persistent `final AtomicInteger` | `last-persistent-id` + `Jaxb.AtomicIntegerAdapter` (`:177-179`) | The single id generator for glyphs **and** inters of the sheet. |
| `picture` | persistent | `<picture>` (`:184`) | §4. |
| `scale` | persistent | `<scale>` (`:190`) | §5.1; null for an invalid sheet (`initTransients :1240-1244`). |
| `skew` | persistent | `<skew>` (`:196`) | §5.2. |
| `pages` | persistent `final List<Page>` | `<page>` (`:202`) | "A single sheet may relate to several pages." |
| `glyphIndex` | persistent via getter | `<glyph-index>` through private `getGlyphIndexContent()/setGlyphIndexContent()` + `GlyphListAdapter` (`:848-857, 1465, 1719-1767`) | §8.1. |
| `stub` | transient | — | back-pointer. |
| `interIndex`, `staffManager`, `systemManager`, `lagManager` | transient | — | rebuilt in `initTransients`/`afterReload`. |
| `filamentIndex`, `sheetDelta` | transient, "resettable" | — | cleared by `reset(step)`. |
| UI: `locationService`, `itemRenderers`, `errorsEditor`, `glyphsController`, `interController`, `sheetEditor` | transient | — | exist only if `OMR.gui != null`. |

Constructors (`:263-321`): private no-arg (JAXB); private `Sheet(SheetStub)` (new `GlyphIndex`, `initTransients`, new `InterIndex`); `Sheet(stub, BufferedImage, adjustImage)`; `Sheet(stub, RunTable binary)` (`setBinary` marks LOAD+BINARY done, `:1440-1454`). `setImage` registers GRAY and marks LOAD done (`:1480-1512`; non-format exceptions are only logged — `catch (Throwable)` at `:1509`).

`initTransients(stub)` order (`:1221-1288`): set `stub`; GUI services; `picture.initTransients`; **invalid stub ⇒ `scale=skew=null`, `pages.clear()`**; `glyphIndex.initTransients`; `page.initTransients` ×pages; create-or-reinit `SystemManager`; for each page → each system: `system.initTransients(this,page)`, then each part: `part.setSystem`, each staff `staff.setPart`; `system.setStaves(systemStaves)`; `systemManager.setSystems(all systems in page order)`; **then** `staffManager = new StaffManager(this)` (it concatenates `system.getStaves()` in system order); `lagManager = new LagManager(this)`. (⛔ `addItemRenderer(staffManager)` at `:1232` runs BEFORE `staffManager` is assigned — see `architecture-and-pipeline.md` Non-obvious gotchas.)

`afterReload(stub)` — order matters (`:379-441`): `Staff.StaffHolder.clearStaffHolders()` → `initTransients` → if valid & GRID done: `systemManager.dispatchHorizontalSections/VerticalSections()` → new `InterIndex` + `initTransients` → `system.afterReload()` for every system → if `latestStep >= GRID`: `stub.checkSystems()` + `checkPartIds()` → shape-rename shim for `< DRUM_NOTATION`. One blanket `catch (Exception)` logs `error.in` and aborts the remaining shims. Details of the upgrade shims: `persistence-omr-format.md` §9.

`checkPartIds()` (`:502-517`): forces each `Part.id` to equal the logical id stored in its `PartRef` (and flags `stub.setModified(true)`).

## 4. `Picture` (`omr\sheet\Picture.java`)

`@XmlRootElement(name="picture")` (`:102`); `implements EventSubscriber<LocationEvent>` (publishes gray level under the cursor).

| Field | Kind | Notes |
|---|---|---|
| `width`, `height` | persistent attrs (`:119-125`) | dimension of ALL images/tables; `setImage` resets maps + dimension if a new image differs (`:977-996`). |
| `images` | persistent `EnumMap<ImageKey, ImageHolder>` in `<images>` wrapper (`:137-138`) | holders only serialize their `path` (§persistence-omr-format §7). |
| `oldTables` | deprecated persistent `EnumMap<TableKey, RunTableHolder>` in `<tables>` (`:132-134`) | legacy `BINARY.xml`/`HEAD_SPOTS.xml`; `convertOldTables()` (`:381-393`) turns them into images at `initTransients`, sets `stub.setUpgraded(true)`, nulls the map. |
| `tables` | transient `ConcurrentSkipListMap<TableKey, WeakReference<RunTable>>` (`:144`) | cache; rebuilt from `BINARY`/`HEAD_SPOTS` image on demand (`getVerticalTable :755-773`). |
| `sources` | transient `ConcurrentSkipListMap<SourceKey, WeakReference<ByteProcessor>>` (`:148`) | derived pixel sources, rebuilt on demand (`getSource :649-700`). |

Enums (`:1232-1280`): `ImageKey {GRAY, BINARY, HEAD_SPOTS}` (`toTableKey()` null for GRAY); `SourceKey {GRAY, BINARY, GAUSSIAN, MEDIAN, NO_STAFF}` (derivation chain: GRAY→binarize→BINARY; NO_STAFF←staff-line glyph erasure; MEDIAN←NO_STAFF; GAUSSIAN←MEDIAN); `TableKey {BINARY, HEAD_SPOTS}`. **Only images are stored**; tables are never written ("Tables are no longer stored on disk, but their related images are", `store :1029`), and `store` deletes a stale `<TableKey>.xml` after writing the image (`:1049-1063`).

Behaviors worth knowing: `getSource(BINARY)` falls back to **re-binarizing GRAY** with `AdaptiveDescriptor.getDefault()` and registers the result as BINARY (`:657-679`, flags the stub modified) — i.e. a missing `BINARY.png` is silently regenerated with *default* (not the user's) filter. `getGrayImage()` (`:530-553`) reloads from the original input file if the GRAY holder has no data (default after `BinaryStep` unless `keepGrayImages`), so a moved/deleted source image ⇒ null GRAY. `discardImage(key)` marks the holder discarded (removed from the zip at next store, `:403-410`).

## 5. Geometry-bearing model: `Scale`, `Skew`, `Staff*`, `SystemInfo`, `Part`

### 5.1 `Scale` (`omr\sheet\Scale.java:146`)

`@XmlRootElement("scale")`. All elements optional except the first three; pixel measurement hub (interline / line thickness / beam height):

| Field | XML | Type | Meaning |
|---|---|---|---|
| `lineScale` | `<line min main max>` | `LineScale` (extends `math.Range`, `:1337`) | staff-line thickness |
| `interlineScale` | `<interline min main max>` | `InterlineScale` (`:1172`) | large-staff interline |
| `oldSmallScale` | `<small-staff>` | `Scale` | deprecated; folded into `smallInterlineScale` by `afterUnmarshal` (`:251-259`) then nulled |
| `smallInterlineScale` | `<small-interline>` | `InterlineScale` | second population of staves, if any |
| `beamScale` / `smallBeamScale` | `<beam main-thickness>` / `<small-beam>` | `BeamScale` (`:916`) | beam thickness (+ extra) |
| `stemScale` | `<stem main-thickness max-thickness>` | `StemScale` (`:1487`) | set at STEM_SEEDS |
| `blackHeadScale` | `<black-head mean-width sigma-width mean-height sigma-height>` | `BlackHeadScale` (`:999`; `Double1Adapter`) | optional |
| `musicFontScale` | `<music-font name point-size>` | `MusicFontScale` (`:1411`) | optional |
| `headSeedScale` | `<head-seeds>` | `HeadSeedScale` (`omr\sheet\note\HeadSeedScale.java`) | optional, HEADS→STEMS |

Unit helpers: `Fraction` (interlines), `AreaFraction` (squared interlines), `LineFraction` (line thicknesses) + `toPixels(...)`, `pixelsToFrac(...)` (`:623-801`); `Info {BLACK,COMBO,ALL}`, `Size {LARGE,SMALL}`. Static spec params `defaultInterlineSpecification`/`defaultBeamSpecification` (`:156-162`) are the *global-scope* parents in `BookParams.setParents`. A worked example of the marshalled element is in the class Javadoc (`:122-140`).

### 5.2 `Skew` (`omr\sheet\Skew.java:46`)

Only persistent datum: `slope` (tan of the angle; `Double5Adapter`, **`final`**, `:60-62`). `angle`, the de-skew `AffineTransform at`, `deskewedWidth/Height` are transient, computed by `initTransients(sheet)` — invoked by the constructor and by `afterUnmarshal(Unmarshaller, Object parent)` which **casts `parent` to `Sheet`** (`:117-121`). The class has **no `@XmlAccessorType(NONE)`** (JAXB default `PUBLIC_MEMBER`), harmless today only because it has no public setters/fields.

### 5.3 `Staff`, `StaffLine`, `LineInfo`

- `Staff` (`omr\sheet\Staff.java:153`, `@XmlRootElement("staff")`): persistent `id` (`StringIntegerAdapter`, **not** an `@XmlID`), `left`, `right`, `short`, `small` (flags via `BooleanPositiveAdapter`), `lines` (`<lines><line>…`), `header` (`StaffHeader`), `barlines` (`@XmlList @XmlIDREF BarlineInter`), `ledgersValue` (`<ledgers><ledgers-entry index=…>`), `notes` (`@XmlList @XmlIDREF AbstractNoteInter`). Transient: `ledgerMap` (index→ledgers), `ledgerLineMap` (virtual ledger GeoPaths), `sideBars`, `area`, `specificInterline`, `dummy`, `system`, `part`, `attachments`. **`ledgerMap` is persisted indirectly**: `beforeMarshal` copies it into `ledgersValue` (`:502-512`), `afterMarshal` nulls it (`:460`), `afterReload` rebuilds the map and `buildAllLedgerLines()` (`:471-496`) and recomputes `specificInterline` from the sheet scale (`isSmall()` ? small : large).
- Subtypes inside a `Part`: `Staff` | `OneLineStaff` (`@XmlRootElement("one-line-staff")`, `omr\sheet\OneLineStaff.java:43`) | `Tablature` (`"tablature"`, `omr\sheet\Tablature.java:41`), bound by `@XmlElementRefs` on `Part.staves` (`Part.java:161-165`).
- `StaffLine` (`omr\sheet\StaffLine.java:59`, `implements LineInfo`): `points` (`List<Point2D>`, `Point2DAdapter`), `thickness`, `glyph` (`@XmlIDREF`, the underlying staff-line glyph). **Its constructor shifts every y by +0.5** (`:112-121`), and unmarshalling bypasses the ctor — never rebuild a `StaffLine` from already-stored points via the public ctor (double shift). `LineInfo` (the interface in `omr\sheet\grid\LineInfo.java:39`) carries `@XmlJavaTypeAdapter(StaffLine.JaxbAdapter.class)`, and that adapter's `marshal` is a blind **`(StaffLine) lineInfo` cast** (`StaffLine.java:392-408`) — marshalling a `Staff` whose lines are still `StaffFilament`s (the only other `LineInfo` implementer, `grid\StaffFilament.java:58`) would throw `ClassCastException`; `StaffFilament.toStaffLine(GlyphIndex)` (`:333-341`) and `yTranslated` (`:380-388`, returns a `StaffLine`) are what make the persisted form `StaffLine` (the GRID step is expected to have converted every filament; not traced end to end — §UNCLEAR U9).
- `Staff.StaffHolder` (`:2422-2478`) — a **static global** `ConcurrentHashMap<Integer, StaffHolder>` of placeholder staffs (id only) handed out while unmarshalling `staff="N"` attributes of inters (`AbstractInter.setStaffId`, `sig\inter\AbstractInter.java:1592-1597`); `SigValue.populateSig` swaps each for the real staff via `mgr.getStaff(id-1)` (`SigValue.java:321-323`, `Staff.StaffHolder.checkStaffHolder :2444-2454`); `Sheet.afterReload` clears the map first (`Sheet.java:383`). It is **shared across sheets/threads** (keyed by staff id only).

### 5.4 `StaffManager` (`omr\sheet\StaffManager.java:82`)

Transient, `implements ItemRenderer`. One `List<Staff> staves` **in layout order** (`:97-98`), populated in the constructor by concatenating `system.getStaves()` over `sheet.getSystems()` (`:107-114`). Layout example in its Javadoc: staves 1..8 with side-by-side 3/4 and 5/6. Staff id = index+1 (that is why `getStaff(id-1)` is the idiom). `removeStaff` renumbers all following staves (`setId(i+1)`, `:455-472`) and leaves areas stale (the area-reset loop is commented out). `computeStaffArea` intersects the vertical neighbours' global lines with the system width (`:142-175`); `detectShortStaves()` flags staves having a horizontal neighbour (`:183`).

### 5.5 `SystemInfo` (`omr\sheet\SystemInfo.java:96`)

`@XmlType(propOrder = {"id","indented","stacks","parts","partGroups","freeGlyphs","sig"})` (`:93-95`) — **`sig` MUST be marshalled last** so IDs are defined (inside parts/stacks) before IDREFs to them are emitted.

| Field | Kind | XML | Meaning |
|---|---|---|---|
| `id` | persistent | `id` | 1-based vertical rank in the **sheet** (not the page) |
| `indented` | persistent | `indented` (positive adapter) | movement start |
| `stacks` | persistent | `<stack>` | horizontal `MeasureStack`s (→ `rhythm-measures-voices.md`) |
| `parts` | persistent | `<part>` | vertical `Part`s, **real only** (dummy parts are made on the fly for MusicXML export) |
| `partGroups` | persistent | `<part-group>` | braces/brackets groups |
| `freeGlyphs` | persistent `Set<Glyph>` | `@XmlList @XmlIDREF <free-glyphs>` | stand-alone glyphs not held by an inter (kept alive against GC); `clearFreeGlyphs()` at LINKS |
| `sig` | persistent | `<sig>` | `SIGraph`, marshalled via the `SigValue` adapter (`persistence-omr-format.md` §6) |
| transient | — | — | `sheet`, `staves` (flat list of the parts' staves), `page`, `systemRef`, `hSections`/`vSections` (lag sections dispatched to the system), `area`, `bottom`, `deltaY`, `left`, `areaLeft`, `areaRight`, `top`, `width` |

`afterReload()` (`:319-375`) order: `getRef()` → `sig.afterReload(this)` → `staves.forEach(afterReload)` → `parts.forEach(afterReload)` → `stacks.forEach(afterReload)` → re-assign staff of every `SentenceInter` → `OctaveShiftInter.afterReload` → old-stuff upgrades (`PartBarline.upgradeOldStuff`, `FermataInter.upgradeOldStuff`) → `sig.addGraphListener(new SigListener(sig))`. `compareTo`/`equals` use **only `id`** (`:418-439`) — two systems of *different sheets* with the same id compare equal (mixing systems of different sheets in one `Set`/`Map` is unsafe). `buildRef()` builds a `SystemRef` + a `PartRef` per part from `part.getStaves()` (`:385-396`); `getRef()` lazily resolves `pageRef.getSystems().get(getIndexInPage())`, rebuilding all refs of the page if the page has none (old .omr, `:1027-1046`).

### 5.6 `SystemManager` (`omr\sheet\SystemManager.java:80`)

Transient. `systems : List<SystemInfo>` (sheet-wide, id order). Responsibilities: **dispatch** lag sections to systems (`dispatchHorizontalSections/VerticalSections`, shareable entities between two stacked systems go to both), geometry queries (`getSystemsOf(point|rect|glyph)`, `verticalNeighbors`, `horizontalNeighbor`), and **page allocation**: `allocatePages()` (`:127-162`) walks systems: an indented system closes the current page (`page.setLastSystemId(systId-1)`, `setSystemsFrom`) and starts a new `Page(sheet, pageId, systId==1 ? null : systId)` with a new `PageRef(stub, pageId, true)`; otherwise the first system opens page 1 with `movementStart=false`; each system gets `setPage(page)` and a `SystemRef` appended to the pageRef. `populateSystems()` (`:666-695`) = update coordinates + areas, dispatch sections, `checkIndentations()` (driven by the `indentations` processing switch; `minIndentation` constant; uses de-skewed upper-left corners vs the neighbours above and below, `:192-217`), `allocatePages()`, `reportResults()`. `rebuildPages()` (`:264-274`) = `clearPageRefs`, `clearPages`, `allocatePages`, **`book.clearScores()`**, `book.updateScores(stub)` — whereas `checkNewIndentation` (`:229-253`) does the same **without** `clearScores`. `removeSystem` (`:706-737`) removes from sheet/page/pageRef, **renumbers following system ids**, and removes an emptied page + its pageRef (returned so `unremoveSystem` (`:836-863`) can undo).

### 5.7 `Part` (`omr\sheet\Part.java:113`)

| Field | XML | Notes |
|---|---|---|
| `id` (int) | `id` | initially 1-based rank within the system, **later the id of its `LogicalPart`** — "BEWARE, this ID is not to be used as an index" (`:132-141`); `Part.byId` sorts by `Math.abs(id)`. `setId` flags the stub modified unless dummy (`:1301-1310`) |
| `name` (`SentenceInter`) | `@XmlIDREF @XmlAttribute name` | OCR text facing the part in the margin |
| `merged` | `merged-grand-staff` | merged grand staff (2 staves, no standard gutter) |
| `staves` | `@XmlElementRefs` Staff/OneLineStaff/Tablature | vertical order |
| `leftBarline` | `<left-barline>` | `PartBarline` |
| `measures` | `<measure>` | horizontal `Measure`s |
| `lyrics`, `slurs` | `@XmlList @XmlIDREF` | `LyricLineInter`, `SlurInter` collections |
| transient | — | `system`, `dummy` (MusicXML-export-only) |

`afterReload()` (`:306-321`): each `Measure.afterReload()`, then `slur.setPart(this)` for every slur. `createDummyPart(id)` (`:351`) is transient export machinery (the dummy part is NOT inserted in `system.parts`, nor its measures in the `MeasureStack`s). `getRef()` / `getLogicalPart()` / `getPrecedingInPage()` per §0.2.

## 6. `omr\score`: `Page`, `Score`, `LogicalPart` and the soft refs

### 6.1 `Page` (`omr\score\Page.java:63`)

No `@XmlRootElement` (child of `Sheet`). Persistent: `id` (`final`, 1-based in sheet), `measureCount` (`Integer`, `measure-count`), `systems` (`List<SystemInfo>`, **the real, marshalled container of the systems**, `<system>`). Transient: `pageRef`, `sheet`, `score` (cache), `firstSystemId`/`lastSystemId` (only meaningful during `allocatePages` — **lost on reload**, because the systems themselves are persisted under the page), `durationDivisor` (GCD of chord durations, lazily computed for MusicXML; `getDurationDivisor` `:323`).

Page-level operations live here: `connectOrphanSlurs()` / `checkPageCrossTies()` (cross-system slurs; **`systems.subList(1,size)` throws on an empty page**, `:148, :253`), `numberMeasures()` (very raw sequential `stack.setIdValue`, sets `deltaMeasureId` on the `PageRef`, `:559-578`), `numberParts()`, `computeMeasureCount()`/`getMeasureCount()` (**unboxes a possibly-null `Integer`**, `:418-421`), `setSystemsFrom(sheetSystems)` (`:693-699`: `subList(firstSystemId-1, lastSystemId)`), `removeSystem`/`unremoveSystem` (recompute first/last ids), `setDeltaMeasureId`/`setLastTimeRational` (forwarded **to the `PageRef`** so they survive swap-out).

### 6.2 `Score` (`omr\score\Score.java:90`)

`@XmlRootElement("score")`. Persistent: `logicalParts` (`<logical-part>`), `logicalsLocked` (`logicals-locked`), `pageNumbers` (`<page sheet-number sheet-page-id>`, `PageNumber`). Transient: `book` (set by `beforeUnmarshal(Unmarshaller, parent)` as `(Book) parent`, `:170-174`), `volume` (MIDI, default constant 78), `logicalsEditor`. `Score.getId()` = 1 + index in `book.getScores()` (can be null for a temporary score, `:309-318`). **`Score` has no `Page` field** — `getPages()` loads every sheet (`:619-628`).

Operations: `insertPage(pageRef)` (sorted insertion by `PageNumber.compareTo`, `:764-780`), `removeSheetPageNumbers(n)` (`:887`), `mergeWith(next)` (`:833-851`; appends page numbers, adopts the next score's *locked* logical parts if this one is unlocked, removes `next` from `book.getScores()`), `needsPartCollation()` (a `PartRef` with null `logicalId`, `:861-877`), `getMeasureIdOffset(page)` (`:431`), `getFirstOccurrence(logicalPart)` (`:227`).

### 6.3 ⛔ `Score.getPageNumber(Page)` matches on the sheet number only

```java
// Score.java:541
public PageNumber getPageNumber (Page page)
{   final int sheetNumber = page.getSheet().getStub().getNumber();
    for (PageNumber pageNumber : pageNumbers) { if (pageNumber.sheetNumber == sheetNumber) { return pageNumber; } }
    return null; }
```
`page.getId()` is ignored. For a sheet whose 2 pages belong to two different scores (Score1=[(2,1),…], Score2=[(2,2),…]) `getPageNumber(page2)` returns `(2,1)` in Score1 ⇒ `Score.getPageIndex(page2)` ≠ -1 in **Score1** ⇒ `Book.getScore(Page)` (`Book.java:1059-1071`) returns the **wrong score** for the second page; `Score.isFirst`, `getPrecedingPage/getFollowingPage`, `getMeasureIdOffset`, `Voices.java:283` share the flaw. It is masked only when `Page.score` was pre-set by `Book.createScores` (`Book.java:559-562`), which runs just when `scores` is empty and the sheet is loaded; after a reload, an `updateScores`, or a rebuilt page (`allocatePages` creates fresh `Page`s with `score == null`) the lazy `Page.getScore()` (`Page.java:466-473`) is used. Consequence: `Part.getLogicalPart()` (`Part.java:760-771`) and the EditorMenu/SheetPainter logical-part lookups (`score\ui\EditorMenu.java:498-547`, `sheet\ui\SheetPainter.java:415`) can consult the first movement's `LogicalPart` list for a second-movement page. **Suspected from reading, not reproduced** (multi-movement-per-sheet only).

### 6.4 `PageRef`, `SystemRef`, `PartRef`, `PageNumber`, `StaffConfig`

| Class | Held by | Persistent fields | Transient | Key facts |
|---|---|---|---|---|
| `PageRef` (`score\PageRef.java:56`) | `SheetStub.pageRefs` | `id` (final), `movementStart` (final), `deltaMeasureId` (Integer), `lastTimeRational`, `systems:List<SystemRef>` | `sheetNumber`, `stub` (set in `afterUnmarshal(um,parent)`, `:165-170`) | `compareTo` = (sheetNumber, id), total order; `equals` via `compareTo` (**no `stub` identity**); `getPageNumber()` builds `PageNumber(sheet#, 1 + indexOf(this))` — **index-based**, whereas `Score.addPageNumber` uses `pageRef.getId()` — **id-based** (`Score.java:160-164`). `deltaMeasureId` = increment of measure ids brought by the page (less than raw count when pickup/repeat/courtesy). `lastTimeRational` = last effective time signature. |
| `SystemRef` (`score\SystemRef.java:43`) | `PageRef.systems` | `parts:List<PartRef>` | `pageRef` (public field) | `getIndex()` = position in the pageRef; `getId()` = 1+index; `getRealSystem()` = `pageRef.getRealPage().getSystems().get(index)` (loads sheet). |
| `PartRef` (`score\PartRef.java:47`) | `SystemRef.parts` | `staffConfigs:List<StaffConfig>`, `name`, `logicalId` (Integer), `manual` (boolean — "mapped by the end-user"); deprecated `line-count` list | `systemRef` | `afterUnmarshal` converts `OLD_lineCounts` → `StaffConfig(count,false)` (`:123-136`). `getRealPart()` = `systemRef.getRealSystem().getParts().get(getIndex())`. |
| `PageNumber` (`score\PageNumber.java:46`) | `Score.pageNumbers` | `sheetNumber`, `sheetPageId` (both `public final`) | — | `getPageRef(book)` = `book.getStub(sheetNumber).getPageRefs().get(sheetPageId-1)`; **logs and returns null** if the stub has no pageRefs (`:142-145`). |
| `StaffConfig` (`score\StaffConfig.java:43`) | `PartRef`, `LogicalPart` | line count + small flag | — | one entry per staff of the part; `Staff.getStaffConfig()` builds it. |

**⛔ Page ids are not renumbered when a page disappears.** `SheetStub.removePageRef` (`:1465`) is a plain `pageRefs.remove(pageRef)`; `Page.id` and `PageRef.id` are `final`. `Page.getRef()` indexes `pageRefs.get(id-1)`, `PageRef.getPageNumber()` uses `1 + indexOf`, `Score.addPageNumber` uses `getId()`. After removing page *k* of a ≥3-page sheet (via `SystemManager.removeSystem` emptying a page) the three rules disagree for pages > k. Reachable only by merging/removing the only system of a middle page in a multi-movement sheet; **unverified at runtime** (§UNCLEAR U6).

### 6.5 `LogicalPart` (`score\LogicalPart.java:52`)

Score-level part: persistent `id` (the same id the physical `Part`s carry), deprecated `staffCount`/`line-count`, `staffConfigs` (`<staff-configuration>`), `name`, `abbreviation`, `midiProgram` (Integer). `copy()` = `clone()` + new `staffConfigs` list (`:181-191`). Assumption stated in `Part`'s Javadoc: staff configuration (count, lines, relative positions) of the physical parts of one logical part never varies. `Score.logicalParts` is filled by `ScoreReduction` (arch §3.4, `score-and-musicxml-export.md`) and is the only owner.

## 7. `PlayList` (`omr\sheet\PlayList.java:64`)

A standalone XML file (`OMR.PLAYLIST_EXTENSION = ".xml"`, `OMR.java:50`), **not** part of an `.omr`: `@XmlRootElement("play-list")` with `excerpts : ArrayList<Excerpt>` (`<excerpt>`), `Excerpt{ path (PathAdapter), specification ("sheets-selection") }` (`:413-457`). Runtime subclass `BookExcerpt` (non-JAXB) adds the live `Book`, `isImage`, `bookId`, `counts`. `injectBooks()` (`:216-244`) replaces each plain excerpt with a `BookExcerpt` by `OMR.engine.getBook/loadBook/loadInput(+createStubs)`. `buildCompound(tgtPath)` (`:107-208`) builds a **compound `.omr`** (book with `path == null`): per selected source sheet, `srcStub.reachStep(BINARY,false)`, new `SheetStub(tgtBook, ++tgtId, srcStub)`, then either **marshal from memory** (`srcSheet.store(tgtRoot/sheet#tgtId, null)` for a not-yet-saved image book) or **copy the sheet folder tree** from the source zip and rename `sheet#src.xml` → `sheet#tgt.xml` (`:149-169`); finally `tgtBook.setDirty(true)`, `updateScores(null)` (safe: scores are empty ⇒ `createScores` path, never dereferences `null`), `setVersionValue(min version with label)`, `storeBookInfo`. ⛔ `store(Path)` writes with `Jaxb.marshal(Object,Path,…)` **without deleting first** (`:254-257`) — see `persistence-omr-format.md` §3.3.

## 8. Sheet-wide indices

### 8.1 `GlyphIndex` (`omr\glyph\GlyphIndex.java:65`) — see `image-run-lag-glyph.md`

Not a plain map: `weakIndex : WeakGlyphIndex` (`WeakGlyph` references keyed by id) + `originals : ConcurrentHashMap<Glyph,Glyph>` (**strong** de-duplication map, `:98`; its Javadoc says the strength is deliberate so two identical glyphs never get two ids). `register()` throws; the only entry point is `registerOriginal(glyph)` (`:405-419`, `synchronized`: `originals.putIfAbsent`, then `privateRegister` or re-insert the original into `weakIndex`). `remove(glyph)` removes from `weakIndex` but **not from `originals`** (`:425-436`), so a removed glyph is resurrected by a later identical registration ("Safer if original left the index"). Persistence: only through `Sheet.getGlyphIndexContent()` = `glyphIndex.getEntities()` = glyphs whose weak ref is still alive (`:136-150`); `setEntities` (reload) inserts weakly **and** into `originals` (`:457-467`). `Book.store` calls `Memory.gc()` first "to save on weak glyph references" (`Book.java:2462`) — content of `<glyph-index>` therefore depends on what is still reachable (inters, staff lines, free glyphs hold the strong refs). `insert()` throws "not yet implemented" (`:294-298`).

### 8.2 `InterIndex` (`omr\sig\InterIndex.java:42`)

`extends BasicIndex<Inter>` (`omr\util\BasicIndex.java:63`; backed by `ConcurrentSkipListMap<Integer,E> entities`, `lastId` = the sheet's generator). **Never persisted**: rebuilt by `SIGraph.addVertex` (`register` if id==0 else `insert`, `SIGraph.java:160-167`) and by `SigValue.populateSig` (`index.insert(inter)` for each reloaded inter, `SigValue.java:304-307`). `initTransients(sheet)` binds `lastId = sheet.getPersistentIdGenerator()`, marks debug VIP ids (constant `vipInters`), and creates the `InterService` only in GUI (`:80-110`). `BasicIndex.insert` throws `IllegalArgumentException("Entity has no ID")` for id 0 (`:262-270`); `getIdAfter/getIdBefore` linearly scan ids (`:176-222`).

## Cross-subsystem dependencies

- → `architecture-and-pipeline.md` — lifecycle (`createStubs`/`getSheet`/`swapSheet`/`reset*`), `OmrStep`/`doneSteps` semantics, `Book.reachBookStep`, where pages/systems are born (§2).
- → `persistence-omr-format.md` — zip layout, JAXB annotations/adapters/callbacks listed per class above, `DataHolder`s, `Versions`/upgrade shims, schema generation.
- → `constants-and-params.md` — `Params`, `ProcessingSwitches`, `Constant.*` backing the 9 params and the `indentations` switch.
- → `image-run-lag-glyph.md` — `Picture` sources/tables, `RunTable`, lags/sections dispatched by `SystemManager`, `GlyphIndex`/`WeakGlyph`.
- → `sig-inters-and-relations.md` — `SIGraph`, `SigValue` registry, `Inter` ids (`AbstractEntity` `@XmlID`), `StaffHolder` use.
- → `steps-grid-headers.md` — creation of `StaffLine`/`Staff`/`SystemInfo`/`Part`/`PartGroup`/`StaffHeader`.
- → `rhythm-measures-voices.md` — `MeasureStack`, `Measure`, `Voice`, `PageRhythm` use of `Page`.
- → `score-and-musicxml-export.md` — `Score`/`LogicalPart` consumers (`ScoreExporter`, `PartwiseBuilder`, `Part.createDummyPart`, `Page.getDurationDivisor`).
- → `ui-swing.md` — `StubsController`, `SheetAssembly`, upgrade prompt, `BookActions` save/save-as.

## Non-obvious gotchas

- ⭐ **Ids are positional, not stable.** `Staff.id`, `SystemInfo.id`, `PageRef.id`, `Part.id` are used as `list.get(id-1)` keys; removal paths renumber some (`StaffManager.removeStaff`, `SystemManager.removeSystem`) but not others (`PageRef`). Never cache an id across an edit.
- ⭐ **`Book.scores` is derived; `PageNumber` is the only stored link.** If `SheetStub.pageRefs` changes, call `book.updateScores(stub)`; scores are NOT recomputed automatically. `GridStep`, `SheetStub.invalidate/validate`, `SystemManager.checkNewIndentation/rebuildPages` all do.
- ⭐ **Swap-out safety rule:** code that runs while a sheet may be swapped out must use `PageRef`/`SystemRef`/`PartRef`/`PageNumber` — calling `Score.getPages()`, `PageRef.getRealPage()`, `SystemRef.getRealSystem()`, `PartRef.getRealPart()` or `getFirstPage()` **loads (and unmarshals) sheets**, on whatever thread calls it, including the EDT (`SheetStub.getSheet` logs "XXX Unmarshalling .omr file on EDT XXX", `:982-984`).
- ⭐ `SheetStub.versionValue` is bumped to `TOOL_REF` on **load**, not on store; the on-disk sheet keeps its old format until the stub is `modified` or `upgraded`. Anything that migrates data in `afterReload` MUST call `stub.setUpgraded(true)` or the migration is lost at the next swap (`SheetStub.swapSheet :1674`).
- ⭐ `SystemInfo.equals/compareTo` use only the id (`SystemInfo.java:418-439`); `PageRef.equals` uses (sheetNumber,id) not the stub; `SheetStub` has no `equals` (identity).
- ⭐ `StaffLine` y-coordinates carry a +0.5 shift baked in at construction (`StaffLine.java:118-119`).
- ⭐ `Part.id` after PAGE ≠ index in system (it is the `LogicalPart` id); use `getIndex()` for positions.
- ⭐ Marshal order of `<system>` children is pinned by `propOrder` (`SystemInfo.java:93-95`) — inserting a new persistent child after `sig` breaks IDREF resolution; add it before.
- ⛔ **`Score.getPageNumber(Page)` ignores the page id → wrong `Score` for 2nd/3rd movement of one sheet** (§6.3).
- ⛔ **Page/PageRef ids are not renumbered after `removePageRef`** (§6.4) — three different id/index conventions then disagree.
- ⛔ `Page.getMeasureCount()` unboxes a `null Integer` before `numberMeasures()/computeMeasureCount()` ran (`Page.java:418-421`); `checkPageCrossTies/connectOrphanSlurs` call `systems.subList(1, size)` which throws on a system-less page (`:148, :253`).
- ⛔ `PageRef.getRealPage()` / `SystemRef.getRealSystem()` carry the comment "Avoid loading!" on a line that loads (`PageRef.java:275`, `SystemRef.java:114`) — the comment is stale/misleading, not a runtime defect.
- ⛔ `Staff.id` is declared with the `StringIntegerAdapter` "to allow use as an XML ID" (`Staff.java:186-189`) but carries no `@XmlID`; staff references are therefore by plain integer attribute (`staff="N"`) + `StaffHolder`, not IDREF.
- ⛔ `Skew` has no `@XmlAccessorType(NONE)` (`Skew.java:46`) unlike every sibling class.
- ⛔ `SheetStub(Book,int,SheetStub oldStub)` shares `PageRef` instances with the source stub (`:292`, author TODO); `PageRef.stub`/`sheetNumber` then refer to the source stub/number — verify before relying on `pageRef.getStub()` in a compound book (§UNCLEAR U5).

## UNCLEAR — needs verification

- **U1.** `Part.byId` uses `Math.abs(p.getId())` (`Part.java:122-125`): what creates a **negative** part id (dummy parts? `createDummyPart(id)`)? Not traced.
- **U2.** Whether `Staff.getStaffConfig()` / `StaffConfig` also encode the *small* flag exactly as `Staff.isSmall` (constructor `StaffConfig(count, small)` seen in `PartRef`/`LogicalPart` upgrade code) — `score\StaffConfig.java` was located, not read.
- **U3.** `Scale.Range` subclasses (`LineScale :1337`, `BeamScale :916`) — attribute names for `LineScale` (`min`/`main`/`max` per the Javadoc example, `:126`) taken from the doc comment, not from `math\Range.java`'s annotations.
- **U4.** Exact behavior of the `GlyphIndex.originals` strong map with respect to memory (does anything ever clear it besides `reset()` / swap?) and whether it is upstream or fork-specific — not checked with `git log`.
- **U5.** Compound-book `PageRef` ownership (see last ⛔): whether `PlayList.buildCompound` later rebuilds pageRefs (e.g. through `tgtBook.updateScores`/first load of the compound `.omr`, which re-unmarshals the pageRefs under the new stub) so the stale back-pointers never matter in practice.
- **U6.** Runtime reachability of the stale-`PageRef.id` case (⛔ §6.4) and of the wrong-score case (⛔ §6.3): needs a multi-movement-per-sheet sample `.omr` (none is present in the repo — `Glob **/*.omr` is empty).
- **U7.** `Sheet.pages` ↔ `SystemManager.systems` ordering assumption: `Sheet.initTransients` concatenates `page.getSystems()` in page order and calls it the sheet order; confirmed for the loader, but `SystemManager.allocatePages` iterates `this.systems` directly — equal only if the persisted page order matches the id order (true by construction, not asserted anywhere).
- **U9.** Whether any code path can leave a `StaffFilament` (instead of a `StaffLine`) inside `Staff.lines` at store time (`StaffLine.JaxbAdapter` blind cast); `GridBuilder`/`LinesRetriever` were not read.
- **U8.** `SheetStub.close()` Javadoc ("remove it from the containing book") vs body — which caller actually removes the stub (`Book.removeStub :2150`, `decideOnRemoval`) was not traced end to end.

---
*Authoring basis:* read in full or in relevant part — `omr\sheet\Book.java` (fields, ctors, `initTransients`, `createScores`, `updateScores`, `store`, `storeBookInfo`, `loadBook`, `upgradeStubs`, `getStubsToUpgrade`, `migrateOldParams`, `getScore`, `Constants`), `SheetStub.java` (fields, ctors, `getSheet`, `storeSheet`, `swapSheet`, `invalidate`, `initTransients`, `removePageRef`, `SheetInput`), `Sheet.java` (fields, ctors, `afterReload`, `initTransients`, `checkPartIds`, `setImage/setBinary`, `store`, JAXB helpers, `GlyphList`), `Picture.java` (fields, `getSource`, `getVerticalTable`, `setImage/setTable`, `store`, `convertOldTables`, enums), `Scale.java` (fields, `afterUnmarshal`, inner class list), `Skew.java`, `Staff.java` (fields, `afterReload`, marshal callbacks, `LedgersEntry`, `StaffHolder`), `StaffLine.java`, `grid\LineInfo.java`, `StaffManager.java`, `SystemInfo.java` (fields, `afterReload`, `getRef`, `buildRef`, `setStaves`), `SystemManager.java` (allocatePages, indentation, populate/remove/unremove), `Part.java` (fields, `afterReload`, `getRef`, `getLogicalPart`, `setId`), `Params.java`, `PlayList.java`, `Versions.java`; `omr\score\Page.java`, `Score.java`, `PageRef.java`, `PageNumber.java`, `PartRef.java`, `SystemRef.java`, `LogicalPart.java`; `omr\util\BasicIndex.java`, `omr\sig\InterIndex.java`, `omr\glyph\GlyphIndex.java`, `omr\sig\SigValue.java`, `omr\sig\SIGraph.java` (`afterReload`, `upgradeInters`), `omr\util\AbstractEntity.java`; `ParametersMarshalTest`. **Not read in full:** `GridBuilder`/`PeakGraph` (page/system creation internals), `Measure`/`MeasureStack`/`Voice` field lists, `StaffConfig`, `OneLineStaff`, `Tablature`, `PartGroup`, `StaffHeader`, `WeakGlyphIndex`/`Glyph`, the `ui` packages. Cross-references to `architecture-and-pipeline.md` rely on that file's own cites. **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
