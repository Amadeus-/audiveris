# Audiveris — The `.omr` Project File: Zip Layout, JAXB Persistence, Versioning & Schemas

> **What this file is.** Scope: how an Audiveris project (`.omr`) is laid out and (un)marshalled — the **zip container** (`book.xml`, `sheet#N/sheet#N.xml`, `GRAY|BINARY|HEAD_SPOTS.png`), the **JAXB** machinery (`omr\util\Jaxb`, `CustomXMLStreamWriter`, adapters, the `@Xml*` patterns and `beforeMarshal`/`afterUnmarshal`/`afterReload` callbacks, the no-arg constructors), the **zip access layer** (`omr\util\ZipFileSystem`, legacy `Zip`), the **lazy data holders** (`DataHolder`/`ImageHolder`/`RunTableHolder`), the **store/load flows** and their modified/upgraded flags, the **version stamps + upgrade shims** (`omr\util\Version`, `omr\sheet\Versions`, `Releases`, per-inter `upgradeOldStuff`), and the **generated XSD documentation** (`schemas\` sub-project, `omr\misc\SchemaGeneration`). Field-level meaning of the persisted classes is in `book-sheet-model.md`; lifecycle (when stubs/sheets are created, swapped, reset) is in `architecture-and-pipeline.md`. **Live source wins over this Guide** — re-verify `path:line` cites before editing. Depth: ✅ source-verified for everything cited with `path:line`; no sample `.omr` exists in the repo, so the *rendered* XML shapes in §5/§6 are derived from annotations (see `## UNCLEAR`). Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` below is shorthand for `app\src\main\java\org\audiveris\omr\`. Paths *inside* the zip use `/`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`.

## 0. 60-second orientation

- **A `.omr` is a plain zip of XML + PNG.** Extension `OMR.BOOK_EXTENSION = ".omr"` (`omr\OMR.java:38`). Contents: one `book.xml` (root `<book>`) and, per sheet N, a folder `sheet#N/` holding `sheet#N.xml` (root `<sheet>`) plus up to three PNGs (`GRAY.png`, `BINARY.png`, `HEAD_SPOTS.png`). **No `META-INF`, no manifest, no version file** — the version stamps are XML attributes (`software-version`, `software-build`, per-sheet `version`). (`Book.java:145`, `Sheet.java:157,1636`, `ImageHolder.java:54`)
- **Memory model = disk model.** `book.xml` is read at load and kept; each `sheet#N` is read on demand (`SheetStub.getSheet`) and written on store/swap. The unit of (un)marshalling is therefore **Book** and **Sheet**, never a whole project at once.
- **JAXB 2.x under the `javax.xml.bind` namespace** (`jaxb-api 2.3.1` + `jaxb-impl 2.3.1` + `jaxb-core 2.3.0.1`, `app\build.gradle:106-110,132-134`) — NOT Jakarta. Every persistent class is `@XmlAccessorType(NONE)` with an explicit `@Xml*` per persisted field and a **private no-arg constructor** (JAXB sets `final` fields reflectively).
- **Zip I/O is done through the JDK zip *file system*** (`ZipFileSystem.create/open` → `Path root`), always opened/closed around each operation, serialized by `Book.getLock()`. Closing the file system is what flushes changes into the `.omr` — **an un-closed FS = lost write + a locked file on Windows** (§2.2, §8.4).
- **Backward compatibility is "read anything older, write only the newest".** Old files are read by the same annotated classes (deprecated fields kept as `old_*`/`OLD_*`), then fixed up in `afterUnmarshal`/`afterReload`/`upgradeOldStuff`; the file is physically rewritten only when the stub is `modified` or `upgraded`. A file from a *newer* program minor/major is refused (`PROGRAM_TOO_OLD`). (§9)
- **Current software version string = `5.12.0`** (`buildSrc\src\main\groovy\audiveris-commons.gradle:21`, `project.version`) → generated `ProgramId.PROGRAM_VERSION` (`app\build.gradle:456-485`) → `WellKnowns.TOOL_REF` (`omr\WellKnowns.java:77`) → `Versions.CURRENT_SOFTWARE` (`omr\sheet\Versions.java:105`). `git describe` of this checkout reports `5.10.1-532-g5159b6414` (the nearest tag), which is *not* the stamped version.

## 1. Zip layout

```
Book.omr   (zip)
├── book.xml                         <book software-version= software-build= alias= path= dirty=> … </book>
├── sheet#1/
│   ├── sheet#1.xml                  <sheet last-persistent-id=> … </sheet>
│   ├── BINARY.png                   always, after the BINARY step
│   ├── GRAY.png                     only if switch keepGrayImages (BinaryStep discards it otherwise)
│   └── HEAD_SPOTS.png               transient: written between BEAMS and HEADS, discarded by HeadsStep
├── sheet#2/ …
```

| Zip entry | Writer | Reader | Condition / note |
|---|---|---|---|
| `book.xml` | `Book.storeBookInfo` (`Book.java:2565-2582`) → `Jaxb.marshal(Object,Path,…)` | `Book.loadBook` (`:2994-3049`) → `Unmarshaller.unmarshal(InputStream)` | `deleteIfExists` first (`:2576`). Whole book is rewritten whenever `isModified() \|\| isUpgraded()` (`:2491`). |
| `sheet#N/` folder | `Files.createDirectories(sheetFolder)` in `Sheet.store` (`Sheet.java:1569,1582`) | — | folder name = `Sheet.INTERNALS_RADIX + number` (`Sheet.java:157`). |
| `sheet#N/sheet#N.xml` | `Sheet.store` (`:1562-1592`): `sheetFolder.resolve(sheetFolder.getFileName() + ".xml")`, `deleteIfExists` first, `Jaxb.marshal` | `SheetStub.getSheet` → `Sheet.unmarshal(InputStream)` (`SheetStub.java:995-1002`, `Sheet.java:1652-1665`) | reader builds the name with `Sheet.getSheetFileName(number)` (`:1636`); writer derives it from the folder name — equal by construction. |
| `sheet#N/BINARY.png` | `ImageHolder.store` → `ImageIO.write(data,"png",os)` (`ImageHolder.java:89-94`) | `ImageHolder.load` → `ImageIO.read` (`:79-83`) | file name = `ImageKey + ".png"` (`:69-72`). |
| `sheet#N/GRAY.png`, `HEAD_SPOTS.png` | same | same | `ImageKey {GRAY, BINARY, HEAD_SPOTS}` (`Picture.java:1232`). |
| `sheet#N/BINARY.xml`, `HEAD_SPOTS.xml` | **legacy only** (`RunTableHolder`, `TableKey + ".xml"`) | `Picture.convertOldTables` | deleted at next store: `Picture.store` washes the old table next to each stored image (`Picture.java:1049-1063`). |
| *(external)* annotation zip `<radix>.annotations.zip` containing `<id>.annotations.xml` + sheet PNG | `Book.annotate` (`Book.java:385-416`) → `ZipFileSystem.create` | training tooling | not part of the `.omr`. `Annotations.BOOK_ANNOTATIONS_EXTENSION` (`omr\classifier\Annotations.java:34`). |

Related path constants (`omr\OMR.java:38-59`): `.omr` book, `.mxl` compressed score, `.mvt` movement, `.opus.mxl`, `.xml` (playlist **and** uncompressed score), `-print.pdf`, sheet suffix `#`. Backup naming: `FileUtil.backup` renames `x.omr` → `x.omr.backup_01` … `_99` (`omr\util\FileUtil.java:58-60,112-133`; returns null when all 99 exist).

## 2. The zip access layer

### 2.1 `ZipFileSystem` (`omr\util\ZipFileSystem.java:47`)

Two static methods, both returning the **root `Path`** of a zip FS (`fs.getPath(fs.getSeparator())`):

```java
// ZipFileSystem.java:71-87
public static Path create (Path path) throws IOException
{   Objects.requireNonNull(path, ...);  Files.deleteIfExists(path);          // existing file is DESTROYED
    Files.createDirectories(path.getParent());                               // NPE if path has no parent (bare relative name)
    Map<String,String> env = new HashMap<>(); env.put("create", "true");
    FileSystem fs = FileSystems.newFileSystem(path, env);  return fs.getPath(fs.getSeparator()); }
// :102-111  open(path): same, env EMPTY (so the file MUST already exist, else the JDK provider throws)
```
The caller closes with `root.getFileSystem().close()` — the Javadoc says so explicitly (`:42-43`). `FileSystems.newFileSystem(Path, Map)` is the Java 13+ overload (the build targets Java 25, `gradle.properties:9`).

### 2.2 How the rest of the code uses it (the open/close discipline)

| Call site | Opens via | Closes where |
|---|---|---|
| `Book.store` (`Book.java:2459-2554`) | `ZipFileSystem.create/open(bookPath)` | `finally { root.getFileSystem().close() }` ✅ |
| `Book.loadBook` (`:2994-3049`) | `ZipFileSystem.open` | **after** the unmarshal inside the same `try` (`:3021`) — skipped when `unmarshal` throws ⛔ §8.4 |
| `SheetStub.getSheet` (`SheetStub.java:995-1004`) | `book.openSheetFolder(number)` = `ZipFileSystem.open(bookPath).resolve("sheet#N")` (`Book.java:1871-1877`) | `sheetFile.getFileSystem().close()` after unmarshal — skipped on `JAXBException` ⛔ |
| `SheetStub.storeSheet` (`:1642-1661`) | `ZipFileSystem.open(BookManager.getDefaultSavePath(book))` | `root.getFileSystem().close()` — **no `finally`** ⛔ |
| `DataHolder.getData` (`DataHolder.java:128-173`) | `book.openSheetFolder(stub.getNumber())` | `path.getFileSystem().close()` at `:158` — skipped if `load(is)` throws ⛔ |
| `Book.getStubsWithTableFiles` (`Book.java:1351-1388`) | `ZipFileSystem.open(theBookPath)` | `root.getFileSystem().close()` at `:1380` inside `try`, not `finally` |
| `PlayList.buildCompound` (`PlayList.java:107-208`) | `ZipFileSystem.create(tgtPath)`, `open(srcBook.getBookPath())` per source | target closed in `finally`; **source `srcRoot` is not** if an exception hits mid-loop |
| `Book.annotate` (`Book.java:385-416`) | `ZipFileSystem.create` | `finally` ✅ |
| `Book.store` "switch to new file" branch (`:2518-2535`) | static `Book.openBookFile(this.bookPath)` (**different API**, `Book.java:3064-3083`: `FileSystems.newFileSystem(bookPath,(ClassLoader)null)`, returns `null` + logs on `IOException`) | `oldRoot.getFileSystem().close()` at `:2535`, not in `finally`; **`oldRoot` can be null** (not checked) |

Two generations of zip-open code coexist: `ZipFileSystem` (env-map overload, `create` option) and `Book.openBookFile(Path)` (ClassLoader overload, null on failure). Legacy `omr\util\Zip` (single-entry `.zip` helpers, "No longer used", `Zip.java:48`) has **no references** left in `app\src` (checked with grep).

**Locking:** every zip access is wrapped in `book.getLock()` (a `ReentrantLock`): `loadBook` (`:3020`), `store` (`:2478`), `SheetStub.getSheet` (`:994`), `storeSheet` (`:1647`), `DataHolder.getData` (`:138`), `buildCompound` (`:114`), `getStubsWithTableFiles` (`:1355`). Observed lock order: `SheetStub.lock` (whole `reachStep`) → `Book.lock`. `Picture` reaching a holder from a processing thread therefore takes the book lock per image load.

## 3. `omr\util\Jaxb` — marshal/unmarshal helpers and adapters (`Jaxb.java:75`, 1185 lines)

### 3.1 The four entry points

| Method | Behaviour |
|---|---|
| `marshal(Object, OutputStream, JAXBContext)` (`:103-113`) | new `Marshaller`, `JAXB_FORMATTED_OUTPUT=true`, target = `new CustomXMLStreamWriter(XMLOutputFactory…createXMLStreamWriter(os,"UTF-8"))`. Stream **not** closed. |
| `marshal(Object, Path, JAXBContext)` (`:128-141`) | same, but opens `Files.newOutputStream(path, CREATE)` itself (try-with-resources) and `os.flush()`es. |
| `unmarshal(InputStream, JAXBContext)` (`:155-160`) | `jaxbContext.createUnmarshaller().unmarshal(is)`; stream not closed. |
| `unmarshal(Path, JAXBContext)` (`:174-182`) | opens with `READ`, delegates. |

Output is always **UTF-8**; the JAXB-formatted flag is effectively superseded by `CustomXMLStreamWriter` (§3.2). Callers pass a lazily-built, class-level `JAXBContext` (`Book.getJaxbContext`, `Sheet.getJaxbContext`, `PlayList.getJaxbContext`, `RunTableHolder.getJaxbContext` …: ~19 sites, all `JAXBContext.newInstance(X.class)`; only `Book`/`Sheet`/`PlayList` are part of the project format). These lazy initialisations are `volatile` but not double-checked-locked — a benign race that can build the context twice.

### 3.2 `CustomXMLStreamWriter` (`omr\util\CustomXMLStreamWriter.java:47`)

Wraps a `XMLStreamWriter`: indents with **2 spaces per level without JAXB's 8-level limit** (default ctor `"  "`, `:88-91`), and **buffers each element's start/attributes as a list of `Item` Callables** (`items`, `:78`) so an element that turns out empty is emitted as one self-closing tag. Derived from Sun's internal `IndentingXMLStreamWriter` (Kohsuke Kawaguchi) via a StackOverflow adaptation (credits at `:40-45`).

### 3.3 ⛔ `marshal(…, Path, …)` does not truncate

`Files.newOutputStream(path, CREATE)` (`Jaxb.java:133`): with an **explicit** option set the JDK does *not* add `TRUNCATE_EXISTING` (that default applies only when **no** options are given). Writing a shorter document over a longer existing file would leave the old tail ⇒ malformed XML. Safe today only because the project-critical callers `deleteIfExists` first — `Book.storeBookInfo :2576`, `Sheet.store :1581`, and `DataHolder.storeData :342`. **`PlayList.store` does not** (`PlayList.java:254-257`: `Jaxb.marshal(this, targetPath, …)` directly), nor do `SampleSheet:364,380`, `SheetContainer:310`, `TribeList:122`, `ShapeShortcuts:277`, `RunTable:1256`, `SheetAnnotations:169` (callers not individually checked for a preceding delete). Any new caller must delete first or the helper should add `TRUNCATE_EXISTING`.

### 3.4 Adapter / facade catalogue (nested classes of `Jaxb`)

Rule stated in the class Javadoc (`:64-72`): adapters/facades here are for **JDK/library types we cannot annotate**; for our own classes, put the adapter inside the class.

| Adapter | Line | Maps | Persisted form / quirk |
|---|---|---|---|
| `AtomicIntegerAdapter` | 191 | `AtomicInteger` ↔ `Integer` | `Sheet.lastPersistentId` |
| `BooleanPositiveAdapter` | 216 | `boolean` ↔ `Boolean` | **true is written, false is omitted**; absent ⇒ false (`:219-239`). Used on ~every flag (`dirty`, `invalid`, `indented`, `short`, `small`, `manual`, `movement-start`, `merged-grand-staff`, `logicals-locked`). Needs `type = boolean.class` in `@XmlJavaTypeAdapter`. |
| `IntegerPositiveAdapter` | 567 | `Integer` ↔ `String` | strictly >0 written, else omitted; absent ⇒ 0 |
| `StringIntegerAdapter` | 1136 | `Integer` ↔ `String` | text form of an int — **required for `@XmlID`** (JAXB IDs must be strings): `AbstractEntity.id` (`util\AbstractEntity.java:63-66`), `Staff.id` (`Staff.java:188-190`), via `Integer.decode` (accepts `0x…`/octal-looking input) |
| `Double1Adapter` / `Double3Adapter` / `Double5Adapter` | 449 / 488 / 527 | `Double` ↔ `String` | max **1 / 3 / 5** decimals, `Locale.US`, no grouping. **Quantizing**: stored coordinates are rounded (`Point2D` 1 decimal, `Rectangle2D` 3, `Skew.slope` 5) so a store/load cycle can shift geometry by <0.05 px. Each holds a **static shared `NumberFormat`** (`:452,491,530`) — `DecimalFormat` is not thread-safe, and `Jaxb.marshal` can run concurrently (parallel stores) ⇒ possible garbled numbers (⛔ §10.4). |
| `Point2DAdapter` / `Point2DFacade` | 768 / 803 | `Point2D` ↔ `<point2d x y>` | 1 decimal |
| `PointAdapter` / `PointFacade` | 856 / 885 | `Point` ↔ `<point x y>` | int |
| `Rectangle2DAdapter` | 942 | `Rectangle2D` ↔ `<rectangle2d x y w h>` | 3 decimals |
| `RectangleAdapter` | 1038 | `Rectangle` ↔ `<rectangle x y w h>` | int |
| `DimensionAdapter` | 377 | `Dimension` ↔ `<dimension w h>` | |
| `Line2DAdapter` / `CubicAdapter` | 599 / 248 | `Line2D`, `CubicCurve2D` ↔ facades with `Point2DFacade`s / 8 `Double1Adapter` attrs | |
| `PathAdapter` | 737 | `java.nio.file.Path` ↔ `String` (`path.toString()` / `Paths.get`) | machine-specific absolute paths are stored (`Book.path`, `SheetInput.path`, playlist `path`) |
| `MarshalLogger`, `UnmarshalLogger` | 686, 1168 | debug `Marshaller/Unmarshaller.Listener`s | log at **INFO** per object; only attached when `Sheet.Constants.useUnmarshalLogger` (`Sheet.java:1657`); `useMarshalLogger` (`:1703`) is declared but **never read** |
| `OmrSchemaOutputResolver` | 708 | `SchemaOutputResolver` | writes the single schema file `outputFileName` (ignores `namespaceURI`/`suggestedFileName`) — used by `Book.generateSchema` and `SchemaGeneration` (§11) |

## 4. The JAXB patterns used throughout the model

| Pattern | Where | Rule of thumb |
|---|---|---|
| `@XmlAccessorType(NONE)` + per-field `@XmlAttribute/@XmlElement` | all model classes | only annotated members persist; **a new field is transient unless annotated**. (`Skew` lacks the accessor annotation, `PageNumber`/`Params` rely on defaults — harmless today.) |
| **Private no-arg constructor** setting `final` fields to 0/null | `Book :325`, `SheetStub :253`, `Page :116`, `PageRef :127`, `SheetInput :1798`, `ImageHolder :59`, `StaffLine :101` … | JAXB writes the final fields reflectively **after** the ctor; the ctor value is a placeholder. Never read a `final` field in the no-arg ctor expecting the XML value. |
| `@XmlList` + `@XmlElement` | `SheetStub.doneSteps` (`EnumSet<OmrStep>`, written as one space-separated list of enum NAMES), `Staff.barlines/notes`, `SystemInfo.freeGlyphs` | element text is one whitespace-separated list |
| `@XmlID` / `@XmlIDREF` | ID owner = `AbstractEntity.id` (`util\AbstractEntity.java:63`, i.e. every `Glyph`, every `Inter`); referrers: `AbstractInter.glyph`, `StaffLine.glyph`, `Staff.barlines/notes/ledgers`, `Part.name/lyrics/slurs`, `SystemInfo.freeGlyphs`, `Measure.*`, `Voice`, `StaffHeader.clef/key/time`, `SlurInter`/`OctaveShiftInter` extensions | **IDs live in one document (`sheet#N.xml`) and one id space per sheet**; IDREFs cannot cross documents (so `book.xml` refers to pages by `(sheet, page)` numbers, never by IDREF). An IDREF must be marshalled **after** its target (§6.2 `propOrder`). |
| **Callbacks**: `beforeMarshal(Marshaller)`, `afterMarshal(Marshaller)`, `afterUnmarshal(Unmarshaller, Object parent)`, `beforeUnmarshal(…)` (private, discovered by reflection) | `Book:358,367,419`, `SheetStub:329,338,349`, `Staff:460,502`, `Scale:251`, `Skew:117`, `PageRef:165`, `SystemRef:71`, `PartRef:124`, `LogicalPart:166`, `Score:170` | `afterUnmarshal(…, Object parent)` is how child objects get their parent back-pointer (`PageRef.stub`, `SystemRef.pageRef`, `PartRef.systemRef`, `Score.book`, `Skew→Sheet`). **It fires before the object graph is complete** (IDREFs unresolved) — complete work in `afterReload` instead. |
| **Shadow field for a derived collection** | `Staff.ledgerMap` ↔ `ledgersValue`; `Book/SheetStub.parameters` ↔ `xmlParameters`; `Sheet.glyphIndex` ↔ private `getGlyphIndexContent()/setGlyphIndexContent()` | persistent form is a plain JAXB-friendly list built in `beforeMarshal`/getter and nulled in `afterMarshal`. |
| **XmlAdapter for an interface/foreign structure** | `LineInfo` → `StaffLine.JaxbAdapter` (`StaffLine.java:392-408`; class-level `@XmlJavaTypeAdapter` on the interface, `grid\LineInfo.java:39`); `SIGraph` → `SigValue.JaxbAdapter` (`sig\SigValue.java:343-385`); `Sheet.glyphIndex` → `GlyphListAdapter` (`Sheet.java:1751-1767`); `FilterParam` → `FilterParam.JaxbAdapter` | the persistent type is a concrete mirror class. |
| **`@XmlElementRefs` registry** | `SigValue.inters` (≈70 concrete `Inter` classes, `SigValue.java:197-269`), `SigValue.RelationValue.relation` (≈56 `Relation` classes, `:409-465`), `Part.staves` (`Staff`/`OneLineStaff`/`Tablature`, `Part.java:161-165`) | polymorphism is by **element name** (`@XmlRootElement` of each class). **Every new concrete Inter/Relation/Staff subtype MUST be added to the list** and carry a unique `@XmlRootElement`, or it cannot be stored/loaded; abstract classes are deliberately excluded ("No abstract!", `SigValue.java:193-194`). The list is ordered alphabetically "for easier review". |
| `@XmlType(propOrder=…)` | `SystemInfo` (`id, indented, stacks, parts, partGroups, freeGlyphs, sig`, `:93-95`) | pins element order so IDs precede IDREFs |
| Enum persistence | `OmrStep` (by name in `doneSteps`), `Shape`/enum attributes in inters, `ImageKey`/`TableKey` as map keys | **renaming or deleting an enum constant orphans old files** (the loader will fail/ignore on the unknown name); shape renames are handled by explicit shims (§9.4) |

## 5. `book.xml` anatomy (root `<book>`, class `Book`)

| Node | Source field | Notes |
|---|---|---|
| `@software-version` | `Book.version` | oldest valid sheet version at last store (`Book.java:2568-2573`) |
| `@software-build` | `Book.build` | commit hash |
| `@alias` | `alias` | |
| `@path` | `path` | input image path (absent for a compound book) |
| `@dirty` | `dirty` | written only if true |
| `<parameters>` | `xmlParameters` | pruned `BookParams`; children `music-font`, `text-font`, `input-quality`, `binarization`, `interline`, `barline-height`, `beam-thickness`, `ocr-languages`, `processing` (`Params.java:56-96`) |
| `<sheets-selection>` | `sheetsSelection` | |
| `<sheet number= version= invalid=>` ×N | `stubs` → `SheetStub` | children: `<input>{path,number}`, `<parameters>`, `<steps>` (name list), `<page id= movement-start= delta-measure-id=>` ×pages → `<last-time-rational>`, `<system>` ×systems → `<part name= logical-id= manual=>` ×parts → `<staff-configuration>` ×staves |
| `<score logicals-locked=>` ×S | `scores` | children `<logical-part id name abbreviation midi-program>` + `<staff-configuration>`, `<page sheet-number= sheet-page-id=>` |
| *(legacy, read-only)* `<music-font>`, `<text-font>`, `<input-quality>`, `<binarization>`, `<beam-specification>`, `<ocr-languages>`, `<processing>` directly under `<book>` / `<sheet>` | `old_*` | moved into `<parameters>` on load (§9.3), never re-emitted |

So **`book.xml` is the "skeleton"** (docs: "Skeleton of book hierarchy", `docs\_pages\reference\outputs\omr.md:56`): it holds enough (`PageRef/SystemRef/PartRef` + `PageNumber`s) to process following pages and compute scores **without loading any sheet**.

## 6. `sheet#N.xml` anatomy (root `<sheet>`, class `Sheet`)

### 6.1 Top level

`<sheet last-persistent-id="…">` → `<picture width height>` (with `<images>` map; legacy `<tables>`) → `<scale>` → `<skew slope>` → `<page id measure-count>` ×n → `<glyph-index><glyph id=…>…`. Element order is the field-declaration order in `Sheet` (`:177-202`, `:848`) — no `propOrder`.

- `<picture>` map shape: `EnumMap<ImageKey,ImageHolder>` with `@XmlElementWrapper("images")` and no `@XmlElement` ⇒ the default JAXB `Map` binding (`<entry><key>BINARY</key><value path="BINARY.png"/></entry>`; inferred, §UNCLEAR U1). A `DataHolder` serializes **only its `path` attribute** (`DataHolder.java:51-66`), root name `holder`.
- `<scale>`/`<skew>` — see `book-sheet-model.md` §5.1/§5.2 (the Javadoc of `Scale.java:122-140` contains a worked example).
- `<page>` → `<system id indented>` → children in `propOrder`: `<stack>` (MeasureStack), `<part id name merged-grand-staff>` (→ `<staff>`/`<one-line-staff>`/`<tablature>`, `<left-barline>`, `<measure>`, `lyric-lines`, `slurs`), `<part-group>`, `<free-glyphs>`, **`<sig>` last**.
- `<glyph-index>` = `GlyphList{ <glyph> … }` (`Sheet.java:1719-1746`) of the glyphs still referenced (GC-dependent, `book-sheet-model.md` §8.1).

### 6.2 `<sig>` — the SIG as `SigValue`

`SIGraph` is stored through `SigValue` (class-level `@XmlJavaTypeAdapter(SigValue.JaxbAdapter.class)`, `SIGraph.java:79`). `SigValue` (`:180-333`): `<inters>` — the concrete inters as **true definitions** (own `@XmlID`) — then `<relations>` of `<relation source="<interId>" target="<interId>">` + one child element naming the relation class (`RelationValue :394-492`). Reload sequence (`SigValue.populateSig :295-324`, called by `SIGraph.afterReload :190-205`): `sig.populateAllInters(inters)` → `inter.setSig` + `InterIndex.insert` → for each `RelationValue`, `sig.addEdge(index.getEntity(source), index.getEntity(target), relation)` **inside `try … catch (Throwable)` that only logs** (a relation whose endpoint is missing is dropped with an error line, not an exception) → replace every `StaffHolder` by the real staff (`mgr.getStaff(id-1)`). `AbstractInter` persists its staff as a plain int via a private property `staff="N"` (`AbstractInter.setStaffId :1592-1597`).

### 6.3 What is NOT persisted (rebuilt in `initTransients`/`afterReload`)

`InterIndex`, `StaffManager`, `SystemManager` contents, `LagManager`, all lags/sections (re-dispatched via `dispatchHorizontalSections/VerticalSections` only if GRID is done, `Sheet.java:389-392`), `Picture.tables/sources` caches, `Staff.ledgerLineMap`/`sideBars`/`area`, `Book.scores`' `Page` links, `SheetAssembly` and all UI objects. The `FilamentIndex` and `SheetDiff` are "resettable" transients.

## 7. Lazy binary holders: `DataHolder<T>` / `ImageHolder` / `RunTableHolder`

`DataHolder<T>` (`omr\sheet\DataHolder.java:53`, abstract, `@XmlRootElement("holder")`) is a *disk-backed lazy reference*:

| Member | Role |
|---|---|
| `pathString` (`@XmlAttribute path`, `final`) | file name **within the sheet folder** (`BINARY.png`) |
| `data` | the loaded object (transient) |
| `modified` | not yet on disk / differs from disk |
| `hasNoData` | load already attempted and found nothing (avoid retry storms); also set by `discard()` |
| `discarded` | remove the file at next store |

Lifecycle:
- **`getData(SheetStub)`** (`:128-173`): if `data == null && !hasNoData` → under `book.getLock()`: if `book.getBookPath() != null` → `book.openSheetFolder(n).resolve(pathString)` → if the entry exists, `load(InputStream)` (subclass) else `hasNoData=true`; then close the FS and `setModified(false)`. **No book path (never-saved book) ⇒ `hasNoData=true`.** Any exception → warn and return null; a failed `load` skips the FS close (⛔ §8.4).
- **`setData(data, modified)`** (`:272-281`): assign; non-null clears `hasNoData`.
- **`storeData(sheetFolder, oldSheetFolder)`** (`:324-357`): if data not in memory and an old folder is given → **copy the entry from the old zip** (`Files.copy`) unless the target already has it; else if `modified` → `deleteIfExists` + `store(OutputStream)` + `setModified(false)`; exceptions logged → returns `false` (the caller `Picture.store` uses the boolean only to decide whether to wash the legacy table).
- **`discard()`** (`:111-117`): `discarded=true; hasNoData=true` but **data left untouched** so open views keep working; `removeData(sheetFolder)` (`:250-261`) deletes the file at store time. The discarded holder **stays in `Picture.images`** (`Picture.store` never removes it — its `Iterator` is declared but `remove()` is never called, `Picture.java:1038-1066`), so the map entry (and its `path` attribute) is still written; harmless because the reload finds no entry and sets `hasNoData`.
- `ImageHolder` (`ImageHolder.java:46`): `T = BufferedImage`, `load = ImageIO.read`, `store = ImageIO.write(…, "png", os)` (return value ignored — a missing PNG writer for the image type would silently write nothing). Constructor `ImageHolder(ImageKey)` ⇒ `pathString = key + ".png"`.
- `RunTableHolder` (`RunTableHolder.java:46`): legacy, `T = RunTable`, JAXB-marshals the table as `<key>.xml`; its `JAXBContext` is a `static` field built unsynchronised (`:53,78-89`).

## 8. Store and load flows

### 8.1 Flags

`SheetStub.modified` (user/pipeline change → also `book.setModified(true)` + `book.setDirty(true)`, `SheetStub.java:1559-1567`) vs `SheetStub.upgraded` (data migrated on load, `setUpgraded`, `:1605`) vs `Book.modified`/`Book.bookUpgraded`. A sheet is (re)written iff `stub.isModified() || stub.isUpgraded()`; the book info iff `book.isModified() || book.isUpgraded()` (`Book.java:2491,2498`). `Sheet.store` clears both stub flags on success (`:1586-1587`); `storeBookInfo` clears `modified` and `bookUpgraded` (`:2579-2580`).

### 8.2 `Book.store(Path bookPath, boolean withBackup)` (`Book.java:2459-2554`)

```
Memory.gc()                                   // "to save on weak glyph references"
if (withBackup && file exists) FileUtil.backup(bookPath)      // RENAMES x.omr -> x.omr.backup_NN
lock; checkRadixChange(bookPath)
if (this.bookPath == null || sameAbsolutePath)        // ---- IN-PLACE branch
     root = (this.bookPath == null) ? ZipFileSystem.create(bookPath) : ZipFileSystem.open(bookPath)
     if (book modified|upgraded) storeBookInfo(root)                       // book.xml
     for stub: if (stub modified|upgraded) stub.getSheet().store(root/sheet#N, null)
     repository.storeRepository() if modified
else                                                  // ---- "Save As" branch (different path)
     root = ZipFileSystem.create(bookPath); storeBookInfo(root)
     oldRoot = Book.openBookFile(this.bookPath)                            // static, may return null
     for stub: copyTree(old/sheet#N -> new/sheet#N); if modified|upgraded: stub.getSheet().store(newFolder, oldFolder)
     oldRoot.getFileSystem().close()
this.bookPath = bookPath      // finally: root.getFileSystem().close(); unlock
```
Unmodified sheets are therefore **never re-read or re-written** on a plain Save: their zip entries are simply left alone. On Save-As they are byte-copied from the old zip.

**⛔ `withBackup=true` + same path.** `CLI.ProcessingTask` calls `book.store(BookManager.getDefaultSavePath(book), true)` for a *cancelled* batch book (`omr\CLI.java:969-972`), and `getDefaultSavePath` returns `book.getBookPath()` when set (`BookManager.java:598-605`). `FileUtil.backup` has already **moved** the existing `.omr` away (`Book.java:2467-2473`), so the in-place branch then calls `ZipFileSystem.open(bookPath)` on a non-existent file (empty env ⇒ no `create`) and fails ⇒ logged `error.storing.to`, nothing written; only the `.backup_NN` survives. Traced from source, not run (§UNCLEAR U2).

### 8.3 `SheetStub.storeSheet` / `swapSheet` (`SheetStub.java:1642-1700`)

`storeSheet()` (if modified/upgraded): lock book; `ZipFileSystem.open(BookManager.getDefaultSavePath(book))`; `book.storeBookInfo(root)` (so `book.xml` is re-written with this stub's step list **every time a sheet is stored**); `sheet.store(root/sheet#N, null)`; close FS. Requires the `.omr` to already exist (batch creates it at `createStubs` time, `CLI.java:850-861`; a GUI never-saved book makes `swapSheet`'s `catch` log and leave the sheet in memory). `swapSheet()` = store-if-needed, `sheet = null`, `Memory.gc()`, grey the tab.

`Sheet.store(sheetFolder, oldSheetFolder)` (`Sheet.java:1562-1592`): (1) if `picture != null`: `createDirectories`, `picture.store(...)` (each `ImageHolder`: discarded → `removeData`; else `storeData`; on success wash the legacy `<TableKey>.xml`); an `IOException` is only logged; (2) always write `sheet#N.xml` (delete-then-marshal); on success clear the stub flags. **A failed image write does not prevent `sheet#N.xml` from being written and the flags from being cleared** (partial store).

### 8.4 ⛔ Zip FS leaks on exception paths

The open/close pairs listed in §2.2 that are **not in `finally`** leak the zip FS if anything throws between open and close: `Book.loadBook` (`JAXBException` from a corrupt `book.xml`), `SheetStub.getSheet` (`JAXBException` from `Sheet.unmarshal`, immediately followed by `resetToBinary()` which opens *another* FS), `SheetStub.storeSheet`, `DataHolder.getData`, `Book.getStubsWithTableFiles`, the old-file FS in `Book.store`'s Save-As branch, and `PlayList`'s `srcRoot`. On Windows an unclosed zip FS keeps the `.omr` locked (cannot delete/rename/backup it until the JVM exits). The JDK zipfs only writes to disk at `close()`/sync (JDK behaviour, not Audiveris code), so a leaked *write* FS also means the changes never land.

### 8.5 Load: `Book.loadBook` → `SheetStub.getSheet` → `Sheet.afterReload`

1. `loadBook` (`:2994`): `Files.exists`, `ZipFileSystem.open`, `JAXBContext(Book)` → `um.unmarshal(book.xml)`; `LogUtil.start(book)`; lock; close FS; `book.initTransients(null, bookPath)` (version check → may return `false` ⇒ `null` returned, "book discarded"); **sheets are not loaded**.
2. `SheetStub.getSheet` (`:958-1033`, double-checked under `synchronized(this)`): LOAD not done ⇒ new empty `Sheet` (will read the *input image*); LOAD done ⇒ lock book, `openSheetFolder(n).resolve("sheet#N.xml")`, `Sheet.unmarshal(is)`, close FS, **`sheet.afterReload(this)`**, **`setVersionValue(TOOL_REF)`**, GUI tab colour. On `IOException|JAXBException` ⇒ warn + `resetToBinary()` (**the sheet's recognition results are discarded and recomputed from BINARY.png**, silently to the user beyond a log line).
3. `Sheet.afterReload` order — `StaffHolder.clearStaffHolders()` → `initTransients` → section dispatch (valid & GRID done) → `InterIndex` rebuild → **`SystemInfo.afterReload` per system** [`SIGraph.afterReload` (populate inters, relations, StaffHolder swap, `upgradeInters`) → `Staff.afterReload` ×staves → `Part.afterReload` ×parts (→ `Measure.afterReload`) → `MeasureStack.afterReload` ×stacks → sentence staff assignment → `OctaveShiftInter.afterReload` → `PartBarline`/`FermataInter` `upgradeOldStuff`] → `stub.checkSystems()` + `checkPartIds()` (latestStep ≥ GRID) → shape-rename shim (`< DRUM_NOTATION`). The whole method is one `try/catch(Exception)` (`Sheet.java:381,438`): **an exception in any step skips all following steps** and only logs `error.in Sheet.afterReload()`.

## 9. Version stamps and the upgrade machinery

### 9.1 `Version` (`omr\util\Version.java:48`)

`value`, `major`, `minor`, `patch`, `label`. Parses `5.2.1`, `5.2.1-beta`, `5.3`, `5.3-alpha`, `v5.2.1` (`:81-127`; a string with **no dot throws `IllegalArgumentException`**, `Integer.decode` throws `NumberFormatException` on non-numeric parts). `compareTo` ignores the label (`:134-150`); `compareWithLabelTo` adds an extra order: equal numbers ⇒ **no label > any label**, else `compareToIgnoreCase` of the labels (`:162-183`); `equals/hashCode` ignore the label too (`:188-235`). `UpgradeVersion extends Version` with an overridable `upgradeNeeded(SheetStub)` (default: `stub.getVersion() < this` by plain `compareTo`, `:300-314`).

### 9.2 Where versions are stored and compared

| Stamp | Field | Set | Used |
|---|---|---|---|
| book `@software-version` | `Book.version` | new book: `TOOL_REF` (`Book.java:1574-1575`); on each `storeBookInfo` = **min over valid stubs** of `stub.getVersionValue()` (null ⇒ book version) with `compareWithLabelTo` (`:2568-2573, 909-932`) | `Book.initTransients` → `Versions.check`; `getStubsWithOldVersion`; `SIGraph.upgradeInters` when a stub has no own version |
| book `@software-build` | `Book.build` | commit hash if null | informational |
| sheet `@version` | `SheetStub.versionValue` | **`TOOL_REF` right after a successful sheet load** (`SheetStub.java:1012`); `PlayList` copies from source | `Sheet.afterReload` (shape shim), `SIGraph.upgradeInters`, `UpgradeVersion.upgradeNeeded` |
| none inside `sheet#N.xml` | — | — | the sheet XML carries **no** version of its own; the stub in `book.xml` is the only record |

⭐ Consequence: a sheet whose XML is still in the OLD format but which has been *loaded* (not modified, no shim set `upgraded`) carries the new version in memory; if `book.xml` is rewritten for another reason that stub then records the current version although its `sheet#N.xml` on disk was never rewritten. This is safe only if every shim that changes in-memory data also calls `stub.setUpgraded(true)` (they do: `Sheet.java:418`, `SIGraph.java:1465`, `Picture.java:388`, `SystemInfo.java:367`) — except the unimplemented `INTERLEAVED_RESTS` upgrade below.

### 9.3 `Versions` (`omr\sheet\Versions.java:94`)

```java
CURRENT_SOFTWARE = new Version(WellKnowns.TOOL_REF);                       // :105   "5.12.0" today
INTER_GEOMETRY      = new UpgradeVersion("5.2.1");                         // :117   Point→Point2D, thickness+median for stems/ledgers/bars/brackets…
INTERLEAVED_RESTS   = new UpgradeVersion("5.2.3") { upgradeNeeded: stub.getVersion() < this && latestStep >= RHYTHMS };   // :122-136
DRUM_NOTATION       = new UpgradeVersion("5.3-beta");                      // :147   shape renames, new classifier file
UPGRADE_VERSIONS    = Arrays.asList(INTER_GEOMETRY, INTERLEAVED_RESTS, DRUM_NOTATION);   // :156-159, MANUALLY maintained
```
Javadoc rule (`:149-154`): *add every new version needing an upgrade, AND append it to `UPGRADE_VERSIONS` by hand.*

- `Versions.check(Version)` (`:187-199`): `PROGRAM_TOO_OLD` if the file's major > software major, or equal major and minor > software minor; otherwise `COMPATIBLE`. **Patch is ignored; `BOOK_TOO_OLD` is declared (`CheckResult`, `:505-509`) but never returned** — the `BOOK_TOO_OLD` branch in `Book.initTransients` (`Book.java:1583-1603`, which would offer to reset the book to BINARY, `Constants.resetOldBooks` default false) is dead code today.
- `getUpgrades(sheetVersion)` (`:284-299`): the list of `UPGRADE_VERSIONS` strictly newer (plain `compareTo`, label ignored) than the sheet — passed to every `Inter.upgradeOldStuff(List<Version>)`.
- Poll/Release: `poll(boolean manual)` (`:331-393`) asks `Releases.getLatestRelease()` on the cached-low executor with `checkTimeOut` (10 s), compares `CURRENT_SOFTWARE` with the GitHub tag, shows a dialog / log line; `Frequency {Always,Daily,Weekly,Monthly,Yearly,Never}` default **Weekly**, last date constant `1-Jan-2000` (`:515-532`). `Releases.getRepository` (`Releases.java:125-143`) is hard-wired to `GitHub.connectAnonymously()` → organization `WellKnowns.TOOL_NAME` ("Audiveris") → repository `WellKnowns.TOOL_ID` ("audiveris") — i.e. **the upstream project**, so a fork build checks upstream's releases (its own `5.12.0` vs upstream's latest tag). ⛔ `poll` dereferences `latest.getTagName()` (`:343`) without a null check although `getLatestRelease` returns `null` on `IOException` (`Releases.java:79-96`) — an NPE on the calling thread (only `Timeout/Interrupted/ExecutionException` are caught).

### 9.4 Catalogue of backward-compat shims (all run on LOAD)

| Shim | Trigger / where | Effect |
|---|---|---|
| Legacy per-book/per-sheet params | `Book.migrateOldParams :1804-1840`, `SheetStub.migrateOldParams :1326-1357` (called by `initParameters`) | `old_*` → `parameters.*`, sets `bookUpgraded` / `stub.upgraded` via `upgradeParameters()` (`Book.java:2750-2759`, `SheetStub.java:1731-1740`) |
| Run-table XML → PNG image | `Picture.convertOldTables :381-393` (from `Picture.initTransients`) | reads `BINARY.xml`/`HEAD_SPOTS.xml`, `setTable` ⇒ image holders modified; stub upgraded; `<tables>` set to null; old `.xml` washed on next store |
| `Book.getStubsWithTableFiles` | `Book.java:1351-1388` | scans the zip for `<TableKey>.xml` in each `sheet#N` ⇒ stub counts as "to upgrade" |
| `small-staff` scale | `Scale.afterUnmarshal :251-259` | `smallInterlineScale = oldSmallScale.interlineScale` |
| `line-count` list | `PartRef.afterUnmarshal :124-136`, `LogicalPart.afterUnmarshal :166-176` | → `StaffConfig(count,false)` |
| Missing `SystemRef`s/`PartRef`s | `SheetStub.checkSystems :369-381`, `SystemInfo.getRef :1027-1046`, `Part.getRef :914-930` (null) | rebuilds refs from the loaded sheet (forces a sheet load) |
| Part ids vs logical ids | `Sheet.checkPartIds :502-517` | `part.setId(logicalId)`, `stub.setModified(true)` |
| Flag/accent shape renames | `Sheet.checkShapesRenamed :527-553` (if `stub < DRUM_NOTATION` by `compareWithLabelTo`) | `FLAG_n_UP→FLAG_n_DOWN` (n=1..5), `STRONG_ACCENT→MARCATO`; `stub.setUpgraded(true)` |
| Inter geometry (`INTER_GEOMETRY`) | `SIGraph.upgradeInters :1449-1467` → `Inter.upgradeOldStuff(upgrades)` in `AbstractBeamInter :1006`, `AbstractStaffVerticalInter :104`, `AbstractVerticalConnectorInter :94`, `ArpeggiatoInter :261`, `LedgerInter :426`, `SlurInter :1036`, `StemInter :944` | e.g. `StemInter`: missing `width` ← glyph thickness or default; legacy `oldTop/oldBottom` integer points → `median` (+0.5 x, +1 y on bottom), then `computeArea` |
| Old barlines, fermatas | `SystemInfo.afterReload :344-364` (`PartBarline.upgradeOldStuff`, `FermataInter.upgradeOldStuff`, class `OldStaffBarline`) | |
| Old beam groups | `StemsStep` prolog (`OldBeamGroup` → `BeamGroupInter`, per `architecture-and-pipeline.md` §4) | |
| `StaffHolder` placeholders | `Staff.StaffHolder`, `SigValue.populateSig` | resolve int `staff="N"` to staves |
| Failed sheet load | `SheetStub.getSheet :1025-1029` | `resetToBinary()` |

**⛔ `INTERLEAVED_RESTS` is a stamp, not an upgrade.** Its `upgradeNeeded` flags every stub whose latest step ≥ RHYTHMS and version < 5.2.3 as "to upgrade" (`Versions.java:122-136`; counted by `Book.getStubsWithOldVersion :1324-1341`), but the code that would act on it in `Sheet.afterReload` is **commented out** (`Sheet.java:423-437`, and it even uses a non-existent `compaTo`). `Book.upgradeStubs` loads and `swapSheet`s such a stub, but nothing sets `upgraded`, so `swapSheet` does not store it (`SheetStub.java:1674`) and the sheet is "to upgrade" again on every open (until it is modified for another reason).

**⛔ CLI `-upgrade` / `Book.Constants.batchUpgradeBooks` probably does nothing.** `Book.upgradeStubs()` iterates the **field** `stubsToUpgrade` (`Book.java:2782`), which is only assigned by `getStubsToUpgrade()` (GUI prompt / `StubDependent.java:433`) or at the end of `initTransients` (`:1623`) — a point never reached on the normal path for a loaded book, because with `checkBookVersion=true` (default) every switch arm returns first (`:1616-1618`). The CLI calls `book.upgradeStubs()` directly (`CLI.java:875-877`); the `NullPointerException` is swallowed by the method's own `catch (Exception)` and logged as `error.upgrading.stubs` (`Book.java:2804-2806`). Traced, not run (§UNCLEAR U3).

### 9.5 Triggers of the upgrade

- GUI: when a sheet is first displayed, `StubsController` checks `!book.promptedForUpgrade() && !getStubsToUpgrade().isEmpty()` and asks "Should we upgrade and store the whole book in background?" (`StubsController.java:391-393, 758-801`); the answer runs `Book.upgradeStubs()` in a `SwingWorker`. Menu action: `BookActions.java:2907`.
- Batch: `-upgrade` CLI flag (`CLI.java:700-702, 875-877`) or constant `Book.batchUpgradeBooks` (default **false**, `Book.java:3109-3111`).
- `Book.upgradeStubs` (`:2773-2811`): for each stub: `stub.getSheet()` (load ⇒ shims), then `storeSheet()` for the GUI-current stub else `swapSheet()` (= store + dispose); removes them from `stubsToUpgrade`.

## 10. Compatibility policy, checklists and risks

### 10.1 Rules the code implies

1. **Forward**: a book whose `software-version` is a newer major, or the same major with a newer minor, is rejected (`PROGRAM_TOO_OLD`; GUI warning `too.old.audiveris`, `Book.java:1605-1614`). Newer *patch* versions load silently.
2. **Backward**: every older file must still unmarshal with the *current* classes. Hence deprecated members stay annotated until their content is migrated; migrations are **idempotent** and flip a stub/book `upgraded` flag.
3. **No schema version attribute and no per-sheet version in the XML** — compatibility is inferred only from the stub `version` (§9.2). Never rely on a feature version stored elsewhere.
4. Old and new written files are the same format; there is no "export for older Audiveris" path.

### 10.2 Checklist — adding a persisted field to a model class

1. Annotate (`@XmlAttribute`/`@XmlElement`) — default must be what an **old file** yields when the node is absent (use `BooleanPositiveAdapter`/`IntegerPositiveAdapter` for "absent = false/0").
2. If it holds a reference to an entity, use `@XmlIDREF` **and** keep the target marshalled earlier (`propOrder`).
3. If its absence needs computing, do it in `afterReload` (graph complete), not `afterUnmarshal`.
4. If you change the *meaning* of existing data, add an `UpgradeVersion` to `Versions` **and to `UPGRADE_VERSIONS`**, implement it in the relevant `Inter.upgradeOldStuff`/shim, and call `stub.setUpgraded(true)`.
5. A new concrete `Inter`/`Relation`: unique `@XmlRootElement`, register in `SigValue` (§4), add to the right `for*` sets for edit re-processing (`architecture-and-pipeline.md` §3.6).
6. Never rename/remove an `OmrStep` or other enum constant stored by name.
7. Regenerate/inspect the schema (`genSchemaDoc`, §11) and the `book-sheet-model.md` tables.

### 10.3 Test coverage

`app\src\test\java\org\audiveris\omr\sheet\ParametersMarshalTest.java:44` (parameters stay readable while another thread marshals the book), `run\RunTableBindingTest.java`, and a set of JAXB experiments under `app\src\test\java\org\audiveris\omr\jaxb\` (`basic`, `facade`, `itf`, `refs`, `table`). **There is no round-trip test of a whole `Book`/`Sheet` and no sample `.omr` fixture** (`Glob **/*.omr` is empty).

### 10.4 Risk list (all ⛔ items, with sections)

Zip FS leaks on exceptions (§8.4) · backup-then-open-same-path (§8.2) · `Jaxb.marshal(Path)` without truncation (§3.3) · shared static `NumberFormat` in `Double{1,3,5}Adapter` (§3.4) · `BOOK_TOO_OLD` unreachable (§9.3) · `INTERLEAVED_RESTS` upgrade is a no-op (§9.4) · CLI `-upgrade` NPE (§9.4) · release poll NPE + upstream-only repo (§9.3) · `Sheet.afterReload` single blanket `try` (§8.5) · failed sheet load silently resets to BINARY (§8.5).

## 11. Schema generation and the docs

- **Runtime:** `Book.generateSchema(String file)` (`Book.java:2889-2897`) → `getJaxbContext().generateSchema(new Jaxb.OmrSchemaOutputResolver(file))`. The standalone entry point is `omr\misc\SchemaGeneration.main(className, outputFile)` (`SchemaGeneration.java:63-85`): `Class.forName(className)` → static `getJaxbContext()` by reflection → `context.generateSchema(...)`. Works for any class exposing `public static JAXBContext getJaxbContext()` (`Book`, `Sheet`, `PlayList`).
- **Build:** the `:schemas` sub-project (`settings.gradle` includes it unless `-PisFlatpak=true`; `schemas\build.gradle`), main task **`genSchemaDoc`** (needs `:app:classes`):
  1. `genPlainSchemaBook|Sheet|PlayList` (`JavaExec` of `SchemaGeneration`, classpath = app runtime) → `build\plain\schema1|2|3.xsd` (`:286-307`);
  2. `injectJavadoc` (`JavaExec` of `org.audiveris.schema.SchemaAnnotator` over `app\src\main\java\org\audiveris\omr`; uses `org.codehaus.mojo:jaxb2-maven-plugin:3.3.0` as a library, "could not make it work" as a plugin, `:18-20, 232-243`) → `build\annotated`;
  3. `completeSchema<Book|Sheet|PlayList>`: prepend `dev\headers\schemaHeaderFor<Cls>.xsd`, collect `src="doc-files/…"` image names → `build\output\<Cls>.xsd`;
  4. `copyIndexFile` (`dev\index.html`) + `copyImages` (only the PNGs named in the schemas/index, flattened from every `doc-files` folder in the app sources, e.g. `sheet\doc-files\SheetBinding.png`, `Book-vs-Sheet.png`);
  5. `GenHtml<Cls>` via **`xsltproc`** + `xs3p.xsl` (skipped with a banner if `xsltproc` is missing; on Windows run through `cmd /c`);
  6. `genArchive` → `Audiveris_Schemas_Doc-<version>.zip`.
  Helper classes: `schemas\src\main\java\org\audiveris\schema\{SchemaAnnotator, MyXsdAnnotationProcessor, MyXsdGeneratorHelper, MyJavaDocExtractor, MyDomHelper, XsltTransformer}.java`. Prereq per `schemas\README.md`: JDK, Git, Gradle, `xsltproc`.
- **What the Javadoc injection means for contributors:** the `.xsd`/HTML documentation text **is** the field Javadoc of the persisted classes (including the `<img src="doc-files/…">` references) — rewording a model field's Javadoc changes the published schema docs.
- The user-facing reference page is `docs\_pages\reference\outputs\omr.md` (zip file table at `:54-61`); it says "a `Score` actually contains `PageRef` instances" whereas the code uses `PageNumber` (`Score.pageNumbers`) resolved to `PageRef`s — doc/code drift.
- Not part of the `.omr`: the **play-list** XML (`<play-list><excerpt><path/><sheets-selection/></excerpt>…`, `PlayList.java:62-82, 413-457`, schema `schemaHeaderForPlayList.xsd`), used by Split & Merge to build a *compound* `.omr` (`book-sheet-model.md` §7).

## Cross-subsystem dependencies

- → `book-sheet-model.md` — what each persisted class contains (§1-§6), invariants between `PageRef`/`Page` indices.
- → `architecture-and-pipeline.md` — when store/swap/reset happen (batch auto-swap, `-save`, `Book.reachBookStep`), `OmrStep` by-name persistence (§3.1), `ReductionStep` glyph pruning.
- → `constants-and-params.md` — `Constant.Boolean checkBookVersion/resetOldBooks/batchUpgradeBooks/processAllStubsInParallel` (`Book.Constants`), `Versions.Constants` (poll frequency/date/timeout), `Sheet.Constants` (marshal loggers), `ProcessingSwitches` (`keepGrayImages`, `indentations`).
- → `image-run-lag-glyph.md` — `RunTable`/`RunTableFactory`, `Picture` sources, `GlyphIndex`/`WeakGlyph`, legacy table XML.
- → `sig-inters-and-relations.md` — `SigValue` registry, `Inter.upgradeOldStuff`, `AbstractEntity` ids, `SigListener`.
- → `steps-grid-headers.md` / `steps-stems-beams-heads-ledgers.md` — `StaffLine`/`LineInfo` creation, `HeadsStep` HEAD_SPOTS discard, `StemsStep` `OldBeamGroup` migration.
- → `app-startup-cli-and-config.md` — `-upgrade`, `-save`, batch store/backup, `WellKnowns.TOOL_REF`.
- → `build-gradle-and-dependencies.md` — JAXB artifacts, `ProgramId` generation, `schemas` sub-project wiring; → `packaging-ci-and-release.md` (`Audiveris_Schemas_Doc` zip, release polling); → `testing-and-regression.md` (JAXB tests, no `.omr` fixture).
- → `ui-swing.md` — `StubsController.promptForUpgrades`, `BookActions` save/save-as/upgrade actions.

## Non-obvious gotchas

- ⭐ **Closing the zip file system is the "commit".** Treat every `ZipFileSystem.open/create` as needing `try { … } finally { fs.close() }`; the existing code often does not (§8.4).
- ⭐ **`book.xml` is rewritten on every `SheetStub.storeSheet`** (it carries the stub's `doneSteps`/`pageRefs`), not just on an explicit Save (`SheetStub.java:1652`) — a batch run that swaps each sheet therefore keeps `book.xml` current at every swap.
- ⭐ **Version-stamp on load, not on save.** `SheetStub.versionValue` becomes `5.12.0` as soon as the sheet is loaded (§9.2); only upgrade shims that call `setUpgraded(true)` guarantee a rewrite.
- ⭐ **Geometry is quantized on save** (`Double1Adapter` etc.): an `.omr` re-saved by a new build may differ in the 2nd decimal; do not diff `sheet#N.xml` byte-for-byte across versions to detect behavioural change.
- ⭐ **Absolute machine paths are persisted** (`Book.path`, `SheetInput.path`, playlist `path`): an `.omr` moved to another machine keeps a dead input path ⇒ `Picture.getGrayImage` returns null once GRAY was discarded (`Picture.java:530-553`); recognition data and `BINARY.png` still load.
- ⭐ **Unknown XML is ignored, unknown enum values are not.** JAXB skips unknown elements/attributes (forward-tolerant at the node level) but an unknown `OmrStep`/`Shape` name in an `@XmlList`/attribute fails that node's conversion — the reason `PROGRAM_TOO_OLD` exists.
- ⭐ **A discarded `GRAY` holder is still listed** in `<picture><images>` after store (§7); do not treat the presence of the map entry as the presence of the file — use `Picture.hasNoGrayImage()` / `hasNoData`.
- ⭐ Debug loggers (`MarshalLogger`/`UnmarshalLogger`) log every object at INFO — never enable on a real sheet (`Sheet.Constants.useUnmarshalLogger`).
- ⛔ **Zip FS leaks** (§8.4), **backup-before-open** (§8.2), **`Jaxb.marshal(Path)` without `TRUNCATE_EXISTING`** (§3.3, concretely hits `PlayList.store`), **static `NumberFormat`** in the `Double*Adapter`s (§3.4), **`BOOK_TOO_OLD` dead**, **`INTERLEAVED_RESTS` no-op**, **CLI `-upgrade` NPE**, **`Versions.poll` NPE + upstream-only repository** (§9).
- ⛔ `ZipFileSystem.create` does `Files.createDirectories(path.getParent())` (`:79`): a bare relative file name has no parent ⇒ `NullPointerException` (callers in practice pass absolute paths from `BookManager`).
- ⛔ `Book.openBookFile(Path)` (static) returns `null` on failure and the Save-As branch uses the result unchecked (`Book.java:2518-2521`) ⇒ NPE masked by the blanket `catch (Exception)` + `error.storing.to`.

## UNCLEAR — needs verification

- **U1.** The *rendered* XML of the `images`/`tables` map wrappers (`<entry><key/><value/>`), the exact element names of nested model classes, and the order of `<sheet>` children are derived from annotations/JAXB defaults only. Resolve by running `:schemas:genPlainSchemaSheet` or unzipping a real `.omr` (none in the repo).
- **U2.** ⛔ backup-then-open (§8.2) is a source trace; confirm that `FileSystems.newFileSystem(path, emptyEnv)` on a missing file throws on this JDK (Corretto 25), and whether a cancelled batch really reaches `store(…, true)` with `bookPath` already set.
- **U3.** ⛔ CLI `-upgrade` NPE (§9.4): confirm that no other code assigns `Book.stubsToUpgrade` before `upgradeStubs()` on the CLI path (e.g. via `BookManager.loadBook`, `Book.getValidStubs`, a listener). Only `Book.java:1623`, `getStubsToUpgrade`, and the two GUI callers were found by grep.
- **U4.** Whether JAXB (`jaxb-impl 2.3.1`) on Java 25 emits `--add-opens`/reflective-access warnings for the reflectively-set `final` fields and for the private `beforeMarshal/afterUnmarshal` callbacks (project runs with module-path flags set in the start script; `app\build.gradle` `applicationDefaultJvmArgs` not read).
- **U5.** The JDK `zipfs` write-at-`close()` / temp-file-and-replace behaviour cited in §8.4 is JDK knowledge, not verified against the JDK 25 sources here.
- **U6.** Provenance: which of the persistence behaviours here (pruned `<parameters>` copy, `GlyphIndex.originals`, i18n of messages) are upstream vs fork-specific. `git log` on `Book.java` shows recent commits `2ef1a4fe4 "Marshal a pruned copy of the parameters instead of nullifying the live structure"`, `8197b075f`, i18n commits and `31b416eff "Normalize all the line endings"`; no `git blame` of the fork's own divergence from `upstream/development` was done.
- **U7.** `RunTable`'s own JAXB form (legacy `<key>.xml`, `RunTableBindingTest`) and `Sheet.sample()/annotate()` side files were not read.
- **U8.** Whether `Jaxb.marshal(…, Path, …)` callers other than `Book/Sheet/PlayList` (classifier/sample/shortcut stores listed in §3.3) delete the target first.
- **U9.** `DataHolder.storeData` when `!hasDataReady()` and no `oldSheetFolder` (plain in-place store of a never-loaded holder): nothing is written and nothing is checked — assumed correct because the entry already exists in the zip; not exercised.

---
*Authoring basis:* read in full or in relevant part — `omr\util\Jaxb.java` (entry points, adapters list, loggers, resolver), `ZipFileSystem.java`, `Zip.java`, `Version.java`, `FileUtil.backup`, `CustomXMLStreamWriter` (header/ctor), `omr\sheet\Book.java` (JAXB fields, callbacks, `initTransients`, version check, `getStubsToUpgrade/WithOldVersion/WithTableFiles`, `store`, `storeBookInfo`, `upgradeStubs`, `loadBook`, `openBookFile`s, `generateSchema`, `Constants`), `SheetStub.java` (fields, callbacks, `getSheet`, `storeSheet`, `swapSheet`, `migrateOldParams`, `SheetInput`), `Sheet.java` (fields, `afterReload`, `store`, `unmarshal`, shims, `GlyphList*`), `Picture.java` (maps, `convertOldTables`, `getSource`, `setImage/setTable`, `store`), `DataHolder.java`, `ImageHolder.java`, `RunTableHolder.java`, `Versions.java` (all but the Swing panels' layout), `Releases.java`, `PlayList.java`, `Params.java`, `Scale.java`/`PartRef.java`/`LogicalPart.java` callbacks, `SigValue.java`, `SIGraph.afterReload/upgradeInters`, `StemInter.upgradeOldStuff`, `AbstractEntity`, `AbstractInter.setStaffId`, `Staff.java` (callbacks, `LedgersEntry`, `StaffHolder`), `StaffLine.JaxbAdapter`, `SystemInfo.afterReload`, `CLI.java` (`-upgrade`, store/backup block), `StubsController` (upgrade prompt), `omr\misc\SchemaGeneration.java`, `schemas\build.gradle`, `schemas\README.md`, `docs\_pages\reference\outputs\omr.md`, `settings.gradle`, `gradle.properties`, `buildSrc\…\audiveris-commons.gradle:21`, `app\build.gradle` (JAXB deps, `ProgramId` generation), `WellKnowns` (`TOOL_*`), `OMR.java` constants, `ParametersMarshalTest`. **Not read:** `SchemaAnnotator` and the other `schemas\src` helper classes (described from `build.gradle` only), the Gradle-generated `app\build\generated-src` contents beyond `ProgramId.java`, `xs3p.xsl`, `index.html`, the per-inter `@Xml*` field lists of the ~70 `Inter` classes, `RunTable`. **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
