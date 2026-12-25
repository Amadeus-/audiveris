# Audiveris — Utilities & Math (leaf helper libraries)

> **What this file is.** Scope: the **leaf helper packages** every other subsystem leans on — `omr\util\*` (≈66 files incl. `util\param\` 4 + `util\resources\` 7 `.properties`), `omr\math\*` (31 files), `omr\log\*` (6 files) and `omr\misc\*` (11 files, the maintenance/dev tools). What each does, which are load-bearing, and the behaviors that bite. The ML view of `math\NeuralNetwork` lives in `classifier-and-shapes.md`; thread-pool *usage* in the pipeline is `architecture-and-pipeline.md` §7; JAXB schema/format use of `Jaxb` is `persistence-omr-format.md`. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified for every file/line cited with `path:line` (the four loggers/appenders, `OmrExecutors`, `BasicIndex`, `Jaxb`, `Zip*`, `Rational`, `Population`, `Trimmable`, `Param`, `Translator`, `NeuralNetwork`, `GeoUtil.iou`, `LineUtil` core were read); the many small string/int/file helpers were signature-inventoried only (listed in the footer and `## UNCLEAR`). Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.git\`, `.gradle\`, `app\dev\icons`. Test helper `BaseTestCase` is under `app\src\test\java\org\audiveris\omr\util\`, **not** `src\main`. `UIThread` is `omr\ui\util\UIThread.java`, **not** `omr\util`. `ClassUtil` is in `omr\util`, **not** `omr\misc`.

## 0. 60-second orientation

- **Nothing here depends on the pipeline** (except `log\*` → `Book`/`SheetStub`, `util\BasicTask` → `OmrGui`, `util\BasicIndex` → `Glyph`/`ShapeSymbol`/`Inter`/selection events — a few upward leaks, see gotchas). Everything else is a leaf: safe to read in isolation.
- ⭐ **Four things are genuinely load-bearing:** (1) `OmrExecutors` — the 3 thread pools every parallel step runs on (§1); (2) `Jaxb` + `Trimmable` + `BasicIndex` — the JAXB persistence plumbing for `.omr` (§2, §3); (3) `ZipFileSystem` — how `.omr` and classifier zips are opened (§4); (4) `Translator`/`ResourceUtil` — every user-visible string and log message (§7).
- ⭐ **`Entity` → `AbstractEntity` → `Glyph`/`Inter`/`Section`** and **`EntityIndex` → `BasicIndex` → private `GlyphIndex.WeakGlyphIndex`/`FilamentIndex`/`BasicLag`/`InterIndex`**: the ID-keyed registry pattern behind the whole SIG and glyph model (§3).
- ⭐ **`Rational`** is the music-time currency (note durations, measure expectations) — immutable, always reduced, `int`-backed with **no overflow guard on `plus`/`times`** (§5.1).
- ⭐ **`Param<E>`** = the 3-level scoped setting (global → book → sheet) with parent inheritance (§6) — `constants-and-params.md` owns the semantics; here is the base class.
- ⭐ **Logging** is logback, configured by a 4-step cascade in `LogUtil.initialize`; per-book/per-sheet context is MDC keys `BOOK`/`SHEET` printed as `[%X{BOOK}%X{SHEET}]` (§8).
- ⛔ Verified bug in a leaf: **`GeoUtil.iou` returns `1.0` for two rectangles disjoint on *both* axes** (proved by running it, §5.3). Latent only (callers mostly pre-check), but real.
- 🛠 **Dev tools in `misc\`** are plain `main`s / `java File.java`-runnable; only `CheckTranslations` and `SchemaGeneration` are wired into Gradle (§9).

## 1. `OmrExecutors` — the thread pools (`omr\util\OmrExecutors.java`)

Static singleton, three lazily-created pools in a `Pool` wrapper (`:386-473`):

| Accessor | Pool | Size | Priority | Created by | Used for (verified callers) |
|---|---|---|---|---|---|
| `getLowExecutor()` `:134` | `Lows` `:365` name `"low"` | fixed `cpuCount+1` (**1** if parallelism off) | `Thread.MIN_PRIORITY` (`:373`) | `Executors.newFixedThreadPool` | per-system step fan-out: `step\AbstractSystemStep.java:174` `invokeAll(tasks)` |
| `getHighExecutor()` `:121` | `Highs` `:343` name `"high"` | fixed `cpuCount+1` (1 if off) | `Thread.NORM_PRIORITY` (`:351`) — **"high" is only *normal*** | `newFixedThreadPool` | run-table building: `run\RunsRetriever.java:195` |
| `getCachedLowExecutor()` `:108` | `CachedLows` `:201` name `"cachedLow"` | unbounded cached | `MIN_PRIORITY` (`:207`) | `newCachedThreadPool` | background/one-shot: `Main.java:369` (CLI books `invokeAll`), `Book.java:1995`, `SheetStub.java:517`, `Versions.java:337`, `StubsController.java:356`, `MainGui.java:616`, `ShapeClassifier.java:47` + `PartwiseBuilder.java:278` (eager static-init loads) |

- **Parallelism switch:** `defaultParallelism` (`:62`, `Default extends Param<Boolean>` `:240-287`) wraps constant `useParallelism` (default **true**, `:227`). It is read **at pool creation** (`:350`, `:372`) — flipping it later does not resize an existing pool.
- **Thread factory** (`Factory` `:292-337`): names `"<pool>-thread-N"`, same `ThreadGroup` as caller, **forces non-daemon** (`:327-329`) — so a stuck pool thread keeps the JVM alive (this is why `shutdown` must be called).
- **Lifecycle:** `Main.java:170` calls `restart()` (`:158`, sets `creationAllowed=true`) at start; `Main.java:282` calls `shutdown()` (`:172-193`) — sets `creationAllowed=false` **first**, then `close()`s each active pool (`Pool.close` `:401-435`: `shutdown()` → `awaitTermination(graceDelay=60 s)` → `shutdownNow()` on timeout, returns `false`). After shutdown, `getPool()` throws **`ProcessingCancellationException("Executor closed")`** (`:452-456`) — so a late background task dies loudly instead of recreating a pool.
- `Constants` `:220-235`: `printEnvironment` (false), `useParallelism` (true), `graceDelay` (60 s).
- Cross-ref: `architecture-and-pipeline.md` §7 (who calls what, EDT vs workers).

## 2. `Jaxb` — marshalling helpers + adapters (`omr\util\Jaxb.java`, 1185 lines)

**Why it exists:** JAXB (`javax.xml.bind`, `jaxb-api 2.3.1` + `jaxb-impl 2.3.1` — see build file) cannot annotate JDK types (`Point`, `Rectangle2D`, `CubicCurve2D`, `Path`…), so `Jaxb` hosts `XmlAdapter`s + hidden "Facade" classes. For *own* classes the doc says put the adapter in the class itself (`:67-71`).

### 2.1 Static entry points

- `marshal(Object, OutputStream, JAXBContext)` `:103-113` and `marshal(Object, Path, JAXBContext)` `:128-141` — both wrap output in **`CustomXMLStreamWriter`** (`util\CustomXMLStreamWriter.java`: fixes JAXB's built-in indentation that stops after 8 levels, `:33-35` javadoc) with `JAXB_FORMATTED_OUTPUT=true`, UTF-8.
- `unmarshal(InputStream|Path, JAXBContext)` `:155-181`.
- ⛔/⭐ **`marshal(Path)` opens with `Files.newOutputStream(path, CREATE)` (`:133`) — `CREATE` alone, no `TRUNCATE_EXISTING`.** If the target already exists and is *longer* than the new content, the tail of the old file survives → corrupt XML. **Every verified caller deletes first** (`Sheet.java:1581` `Files.deleteIfExists(structurePath)`; `Book.java:2576` `Files.deleteIfExists(bookInternals)`). Unverified for `SheetContainer.java:310`, `TribeList.java:122`, `SampleSheet.java:364/380`, `RunTable.java:1256`, `PlayList.java:257`, `ShapeShortcuts.java:277`, `SheetAnnotations.java:169` — see `## UNCLEAR` U2.

### 2.2 Adapter inventory (all `public static class … extends XmlAdapter`, line = declaration)

| Adapter | Line | Java ↔ XML | Behavior to remember |
|---|---|---|---|
| `AtomicIntegerAdapter` | 191 | `AtomicInteger` ↔ `Integer` | — |
| `BooleanPositiveAdapter` | 216 | `Boolean` ↔ `Boolean` | marshals **only `true`** (false → attribute omitted → `null` → unmarshals as `false`) — the "sparse booleans" trick that keeps `.omr` small |
| `CubicAdapter` (+ private `CubicFacade`) | 248 | `CubicCurve2D` | coordinates via `Double1Adapter` (≤1 decimal) |
| `DimensionAdapter` | 377 | `Dimension` | facade |
| `Double1Adapter` / `Double3Adapter` / `Double5Adapter` | 449 / 488 / 527 | `Double` ↔ `String` | `NumberFormat(Locale.US)`, no grouping, **max 1/3/5 fraction digits** (**lossy**: round-trip is not bit-exact) |
| `IntegerPositiveAdapter` | 567 | `Integer` ↔ `String` | marshals only values **> 0**; absent → unmarshals as `0` |
| `Line2DAdapter` | 599 | `Line2D` | facade |
| `MarshalLogger` / `UnmarshalLogger` | 686 / 1168 | `Marshaller.Listener` / `Unmarshaller.Listener` | `logger.info("GL …")` per object — debugging only |
| `OmrSchemaOutputResolver` | 708 | `SchemaOutputResolver` | single fixed output file; ignores `namespaceURI`/`suggestedFileName` (`:720-728`) |
| `PathAdapter` | 737 | `Path` ↔ `String` | `Paths.get(str)` |
| `Point2DAdapter` / `PointAdapter` | 768 / 856 | `Point2D` / `Point` | facades |
| `Rectangle2DAdapter` / `RectangleAdapter` | 942 / 1038 | `Rectangle2D` / `Rectangle` | facades |
| `StringIntegerAdapter` | 1136 | `Integer` ↔ `String` | **required for `@XmlID`** (JAXB IDs must be strings) — `AbstractEntity.id` uses it (`AbstractEntity.java:63-66`) |

Fan-out: `Double1/3/5Adapter` referenced in 14 other files (`Scale`, `Skew`, `StaffLine`, `AbstractInter`, `LedgerInter`, `HeadStemRelation`, `Support`, `SymbolInfo`…).

- ⛔ **Suspected thread-safety defect:** each `DoubleNAdapter` keeps one **static shared `NumberFormat`** (`:452`, `:491`, `:530`) and calls `nf.format(d)` (`:467`, `:506`). `NumberFormat` is **not thread-safe**. `.omr` save happens per sheet and the CLI processes books/sheets in parallel pools (§1) → concurrent `marshal` can interleave and emit garbled numbers. Not reproduced; see hand-back.

## 3. Entity / index family (`util\Entity`, `AbstractEntity`, `EntityIndex`, `BasicIndex`, `Entities`, `Vip`)

- **`Entity`** (`Entity.java:33`) extends `Vip` — minimal contract: `getId/setId`, `getFullId`, `getBounds` (a **copy**), `contains(Point)`, `dumpOf()`.
- **`AbstractEntity`** (`:46`) — `@XmlAccessorType(NONE)`, `@XmlID id` (via `Jaxb.StringIntegerAdapter`), transient `vip`; `toString` = `<localized simple name>#<id> {<internals()>}` and **swallows any `Throwable` from `internals()`** (`:167-173`) replacing it with `<invalid-internals>`. `getLocalizedName()` (`:106`) resolves the class simple name through its own bundle `util\resources\AbstractEntity*.properties` (en/de/fi/fr/ro/zh/zh_TW). Subclasses: `AbstractWeightedEntity`(→`Glyph`), `BasicSection`, `AbstractInter`.
- **`EntityIndex<E>`** (`EntityIndex.java:42`) — ID-keyed registry: `register`(assign next id), `insert`(id already set), `remove`, `getEntity(id)`, `getIdAfter/Before`, `getContained/Containing/IntersectedEntities`, VIP ids, `EntityService` (selection). IDs are **strictly positive**; 0 = "no entity".
- **`BasicIndex<E>`** (`BasicIndex.java:63`) — `ConcurrentSkipListMap<Integer,E> entities` (`:78`, sorted by ID, thread-safe) + `AtomicInteger lastId` (`:84`, **shared** — passed to ctor `:106`, so several indexes can draw from one counter).
  - `register` `:367-385` (idempotent if id≠0; `generateId` = `lastId.incrementAndGet()` `:122`); `insert` `:262-276` (throws `IllegalArgumentException("Entity has no ID")` on id 0 — used when reloading); `reset` `:400-404` (**`lastId=0`** + clear).
  - `getIdAfter/Before` `:176-222` scan linearly over `[id±1 … lastId]` calling `isValid` — O(n) per navigation key press; `getIdAfter(0)` returns the first valid id.
  - `publish(entity, hint)` `:345-361`: posts an `EntityListEvent` **via `SwingUtilities.invokeLater`**; silently drops a removed `Inter` (`:348`) — a leak of `sig` and Swing into `util`.
  - JAXB: `IndexAdapter` `:481`, private `IndexValue` `:508` with `@XmlElementRefs({Glyph, ShapeSymbol})` (`:510-511`) and `MapAdapter` `:524` (map ⇄ flat list). ⚠️ The `@XmlElementRefs` hard-code only `Glyph` + `ShapeSymbol`; other indexes (`InterIndex`, `BasicLag`, `FilamentIndex`) evidently override persistence — who actually marshals through `MapAdapter` is **UNCLEAR U3**.
  - VIP: `setVipIds("12,34")` → `IntUtil.parseInts` → entities flagged `setVip(true)` on register/insert (`:272-275`, `:379-382`) — the standard debug lever (`vipSheets`/`vipGlyphs`-style constants elsewhere).
- Concrete subclasses seen on disk: `glyph\GlyphIndex` (`implements EntityIndex<Glyph>`; private inner `WeakGlyphIndex extends BasicIndex<WeakGlyph>` at `:573` — glyphs held by **weak** reference, hence `Memory.gc()` before save, §10), `glyph\dynamic\FilamentIndex`, `lag\BasicLag` (`BasicIndex<Section>`), `sig\InterIndex` (`BasicIndex<Inter>`).
- **`Entities`** (`Entities.java:39`) — static filters over an `Iterator<E>`: `containedEntities(rect)`, `containingEntities(point)`, `intersectedEntities(rect)`, `getBounds`, `ids(...)`, `containsVip`.
- **`Vip`** (`Vip.java`) — `isVip/setVip`; the project-wide "print extra debug for this object" flag.

## 4. Zip file systems (`ZipFileSystem`, legacy `Zip`)

- **`ZipFileSystem`** (`ZipFileSystem.java:47-112`) — the **only** way `.omr` books and classifier/sample zips are opened. `create(Path)` `:71-87`: **`Files.deleteIfExists(path)`** → `createDirectories(parent)` → `FileSystems.newFileSystem(path, {create:true})` → returns root path `fs.getPath(fs.getSeparator())`. `open(Path)` `:102-111` same without create. Contract: **caller must `root.getFileSystem().close()`** (javadoc `:42-43`) — leaking it leaves the `.omr` locked (Windows can't delete/rename it).
- ⭐ `create` **deletes an existing file first** — `Book.java:2485/2511`, `PlayList.java:115`, `BasicClassifier.java:535`, `SampleRepository.java:1829-1831` rely on it for "overwrite"; a crash between delete and close = data loss unless `Book.store(..., withBackup)` first renamed the old file via `FileUtil.backup` (see `persistence-omr-format.md` §8.2).
- Callers (verified by grep): `classifier\BasicClassifier` (3), `classifier\SampleRepository` (8), `sheet\Book` (6), `sheet\PlayList` (2), `sheet\SheetStub.java:1651`.
- **`Zip`** (`Zip.java:52`) — javadoc `:48` literally says **"No longer used."** Zero callers in `src` (grep `Zip\.(create|isEmpty)`). Dead; `createInputStream`/`isEmpty` also leak the `ZipFile`. Candidate for deletion; don't resurrect.
- Runtime requirement: the `jdk.zipfs` module must be in the custom JRE (`packaging\build.gradle:108`) — see `build-gradle-and-dependencies.md` §9.

## 5. `omr\math\*` — numerics & geometry

### 5.1 Inventory (31 files)

| Class | Role | Notes / where used |
|---|---|---|
| `Rational` | immutable reduced `int` fraction (**see 5.2**) | durations, `MeasureStack`/`Voice`/`Slot` time |
| `GCD` | `gcd`/`lcm` of ints (`GCD.java:52-159`) | `Rational`; `gcd` doc says "positive or zero" |
| `Population` | online mean/variance (sum, sum²) | `Population.java:37`; **`BIASED=false` ⇒ n−1 (unbiased) variance** `:45,142-159`; `excludeValue` `:80` |
| `Barycenter` | weighted centroid accumulator (`Barycenter.java:31`) | — (users not traced) |
| `Histogram<K>` | sorted `TreeMap<K,Integer>` buckets, peak/max finders | `ScaleBuilder`, `ClustersRetriever` |
| `IntegerFunction` + `HiLoPeakFinder` | y=f(x) over int domain; peak = "Hi derivative … Lo derivative" range | `ScaleBuilder`, `KeyBuilder`, `StemScaler`, `HeaderTimeBuilder`, `KeyExtractor` |
| `Range` | `(min, main, max)` int triplet for a peak | `Range.java:45` |
| `Projection` | interface: cumulated values on an axis | `StaffProjector` |
| `GeoUtil` | rect/line helpers: `center`, `iou`, `ptDistanceSq`, `touch`, `xGap/xOverlap/yGap/yOverlap`, `xEmbraces/yEmbraces` | ⛔ `iou` bug, §5.3 |
| `LineUtil` | `slope`, `intersection*`, `xAtY/yAtX`, `bisector`, `rotation`, `translate` | §5.4 |
| `PointUtil` | `Point`/`Point2D` vector algebra (`add`, `addition`, `subtraction`, `dotProduct`, `length`, `middle`, `rounded`, `boundsOf`) | — |
| `AreaUtil` | `Area` builders: `horizontal/verticalParallelogram`, `verticalRibbon`, `verticalCore`(reads a `ByteProcessor`) | stems/beams/ledger corridors |
| `CubicUtil` | bezier helpers: `pointAtT`, `getMidPoint`, `yAtX`, `getEndVector1/2`, `createCurve` | `SlurInter`, `GlyphSlurInfo` |
| `GeoPath` | `Path2D.Double` + helpers | base of `NaturalSpline` |
| `NaturalSpline` | natural cubic spline (curves between knots as béziers; 2nd derivative 0 at ends; degenerates to quadratic/line for 3/2 knots, `:54-57`) | **staff lines**: `StaffLine`, `LineInfo`, `LinesRetriever`, `StaffFilament`, `StaffManager`, `NoteHeadsBuilder`, `CurvedFilament`, `StaffEditor`; `getFirstPoint` returns a **copy** (`:96-103`) |
| `ReversePathIterator` | reversed `PathIterator` | `StaffManager`, `SystemManager`, `NoteHeadsBuilder` |
| `Circle`, `Ellipse`, `Parabola`, `Polynomial` | curve fits (circle arc of points; Fitzgibbon/Halir ellipse; parabola; poly) | `Circle` → slurs (`SlursBuilder`, `CircleModel`); `Polynomial` → `BasicLegendreExtractor` (moments) |
| `Line` + `BasicLine` | line interface (curved allowed: Y from X, any orientation); `BasicLine` = regression that switches horizontal/vertical equation (`BasicLine.java:38-40`) | — (users not traced) |
| `PointsCollector` | accumulate points (optionally within an absolute ROI) | — |
| `Clustering` | **Expectation-Maximization clustering** (X. Philippeau's implementation, `:12-15`) | `KeyColumn` |
| `InjectionSolver` | min-cost injection of a domain into a co-domain given a pairwise distance | `ChordsMapper` (rhythm) |
| `IntegerFunction`, `TableUtil` | `TableUtil` = dump/store of `Table`s for debugging | — |
| `GeoOrder` | enum of geometric orderings | — |
| `PoorManAlgebra` | minimal `INDArray`/`DataSet`/… **stand-ins for Nd4j/DL4J** (`:32-37`: "temporary use in Audiveris 5.x … remove dependency … 64-bit") | `AbstractClassifier`, `BasicClassifier`, `BasicNorms`; `format` uses locale-sensitive `String.format("%.2f")` (`:55-58`) |
| `NeuralNetwork` | in-house 1-hidden-layer back-prop net (**see 5.5**) | only `BasicClassifier` (`:178` ctor, `:397` unmarshal) |
| `doc-files\Peaks.uxf` | UMLet diagram | not shipped (`jar` excludes `**/doc-files/**`) |

### 5.2 `Rational` (`Rational.java`)

- Invariants (`:37-41`): reduced (`gcd==1`) and **den ≥ 1**. Constructor `:106-127` throws `IllegalArgumentException("Denominator is zero")`; reduction via `GCD.gcd(num, den)` (signed — works because the signs cancel on `num/=gcd; den/=gcd`, then `den<0` is flipped).
- Constants `ZERO ONE TWO HALF QUARTER ONE_OVER_FOUR(dup of QUARTER) TWO_OVER_THREE THREE_OVER_TWO MAX_VALUE(=Integer.MAX_VALUE/1)` (`:55-79`).
- `compareTo` `:154-177` has a **`BigInteger` fallback on overflow**; `equals` is `compareTo==0` (`:226-233`); `hashCode` `:248` is on reduced `(den,num)` — consistent.
- ⛔ `plus` `:352-363` and `times` `:388-391` compute `num*den` in **`int` with no overflow check** (the BigInteger care in `compareTo` is not mirrored). Long dotted/tuplet chains or large denominators (e.g. product of several 1/64·1/3 …) can overflow silently and produce a wrong-but-valid-looking `Rational`.
- `Rational.gcd(a,b)` `:461-469` is **not a rational gcd**: it returns `1/lcm(a.den,b.den)` (or `b` if `a==0`). It yields the largest *unit-fraction* that divides both, assuming numerators are irrelevant (used to find a common time grid). `gcd(3/4)` (single value, via `ZERO` seed) returns `3/4` but `gcd(3/4, 3/4)` returns `1/4` — inconsistent by construction; do not use as math gcd.
- `decode("3/4"|"5")` `:418-429` (`Integer.decode`, so `0x`/octal prefixes parse); `intValue/longValue` use **`Math.rint`** (banker's rounding), not truncation (`:261-264`, `:283-286`). `JaxbAdapter` `:479` marshals as `"num/den"`.

### 5.3 `GeoUtil` — ⛔ `iou` bug

`GeoUtil.iou(Rectangle one, Rectangle two)` (`GeoUtil.java:116-131`):

```java
final Rectangle inter = one.intersection(two);
final int interArea = inter.width * inter.height;
if (interArea == 0) return 0;
...
return (double) interArea / unionArea;
```

`java.awt.Rectangle.intersection` of **disjoint** rectangles returns a rectangle with **negative** `width`/`height`. When they are disjoint on **both** axes the product of two negatives is a positive `interArea`. **Verified by running** `one=(0,0,10,10)`, `two=(20,20,10,10)` on JDK 25: `inter=[x=20,y=20,width=-10,height=-10]`, `iou=1.0`. Callers: `NoteHeadsBuilder.java:1180` and `SigReducer.java:1807` pre-check `intersects` (safe); `KeyInter.java:1361` breaks when x-disjoint (so only y-disjoint possible → negative area → `< minIou`, safe); **`SigReducer.java:1523` has no visible pre-check** (a `compatible()` skip and a `mirrors` skip only) — reachable only if the surrounding loop does not already bound by box overlap; not traced (U4). Fix is one line (`if (!one.intersects(two)) return 0`) — **not applied**.

### 5.4 `LineUtil` (`LineUtil.java`)

- All `intersection*` return `Point2D.Double` and **never `null`**: parallel/coincident lines give `den==0` ⇒ `±Infinity`/`NaN` coordinates (`:190-208`); callers must test `isNaN/isInfinite`.
- `getSlope` (`:151,167`) = Δy/Δx (vertical ⇒ ±∞); `getInvertedSlope` (`:101-139`) = Δx/Δy (horizontal ⇒ ±∞). Skew in the pipeline is stored as a slope; "inverted" is used for near-vertical things (stems, bars).
- `rotation(line, middle)` `:384-393` = `4·atan(sagitta/halfChord)` — the **central angle of a circular arc** through the 3 points; zero-length chord ⇒ `Infinity`/`NaN`. Used by `LinesRetriever.purgeCurvedFilaments` (`maxFilamentRotation` 0.1 rad — see `steps-grid-headers.md` §4.2) and slur checks.

### 5.5 `NeuralNetwork` (`math\NeuralNetwork.java`) — lives in `math`, owned by the classifier

(ML view/training/sample flow → `classifier-and-shapes.md`.) What's here, so the math is findable:

- Architecture: **input → 1 hidden → output, sigmoid** (`sigmoid` `:557-560`; `forward` `:270-292` always `sigmoid(sum)`; ReLU `:438-455` is **dead** — the calls are commented `///` at `:290,638,651`). Weights are `double[][]` with **bias in column 0** (`ws[0]`, `:286`). `sigmoidDif(out)` = `out·(1−out)` takes the **already-activated output** (`:571-574`).
- Training `train(...)` `:598+`: online (batch=1) SGD with momentum; **learning rate decays linearly to ~0** over the run (`rate = learningRate·(epochs−epoch+1)/epochs`, `:625`); **L2 "weight decay" is applied as `w *= (1 − rate·lambda)` after *every pattern update* and also to the bias terms** (`:626`, `:660,668,678,686`) — i.e. per-sample, not per-epoch, and includes biases; unusual vs textbook L2. Stoppable via `stop()` (`:582`); progress via `TrainingMonitor` listeners.
- Init: `static Random random` (`:778`) — **unseeded by default**; `setSeed(long)` `:789-792` replaces it (not thread-safe, global). `createMatrix(r,c,amplitude)` `:805-821` fills `±amplitude`.
- Persistence: JAXB XML `<neural-network>` — attributes `input-size hidden-size output-size learning-rate momentum lambda epochs-total`, `input-labels`/`output-labels` (`StringArray` `:863`), `hidden-weights`/`output-weights` row lists; `marshal(OutputStream)` `:422-425` (via `Jaxb.marshal`), `unmarshal(InputStream)` `:848-856`. The shipped network is `app\res\basic-classifier.zip`.

## 6. `util\param\*` + `Navigable` + `Trimmable`

- **`Param<E>`** (`param\Param.java:45`) — a value with optional **specific** value and a **parent** chain. `getValue()` `:132-145`: specific if non-null else `parent.getValue()` else `null`. `setSpecific` `:220-237` returns `true` only if the value actually changed (callers use that to decide on modified/redo). `scope` is `GLOBAL_SCOPE`("Global") or a book/stub object (`:50,68`), `@Navigable(false)`. Subclasses: `IntegerParam`, `StringParam`, `ConstantBasedParam<E,C extends Constant<E>>` (a Param backed by an application `Constant`, e.g. `OmrExecutors.Default`). Persisted via `@XmlAccessorType(NONE)` subclasses; **`parent` is transient** — after unmarshal a `Param` has no parent until the owner re-links it (`setParent`, `setScope` "needed after unmarshalling" `:202-209`). UML: `util\param\doc-files\Param.png/.uxf`.
- **`@Navigable`** (`Navigable.java:42`) — runtime field annotation `@Navigable(false)` hides a field from `BookBrowser`'s tree. **69 files / 101 uses**; the `BookBrowser` reflection (`sheet\ui\BookBrowser.java`) reads it.
- **`Trimmable`** (`Trimmable.java:40`) — reflective: `beforeMarshal(obj)` nulls every `@Trimmable.Collection` field whose `isEmpty()` is true (`:93-113`); `afterMarshal(obj)` re-instantiates it via the **no-arg constructor of the declared field type** (`:63-79`) → annotation valid **only on concrete types** (`ArrayList`, not `List`; javadoc `:120-122`). Callers: `Measure.java:161-267` (12 fields), `:461`/`:545`; `MeasureStack.java:196`, `:347`/`:391`. Purpose: omit empty `<tag/>` containers from XML.
  - ⛔ `beforeMarshal` does `isEmptyMethod.invoke(collection)` (`:106`) with **no null check** — a `@Collection` field already `null` ⇒ `NullPointerException` on marshal (the contract is "after unmarshal/construct it's non-null"). Only `getDeclaredFields()` of the **runtime class** (`:67,100`) — a subclass instance does not trim its superclass's annotated fields.

## 7. `Translator` / `ResourceUtil` — i18n plumbing

- **Bundle convention** (`ResourceUtil.getBundle` `:60-66`): for class `p.q.Foo` the bundle is **`p.q.resources.Foo`** (`.properties` in a sibling `resources\` folder, e.g. `omr\util\resources\AbstractEntity.properties`). Translators: `new Translator(Foo.class)` per class, `new Translator()` = the global `GlobalMessages` bundle (`Translator.java:56-63`, lazily cached in a non-synchronized static `:45`).
- `Translator.trans(key)` `:115-128`: **logs `ERROR` if the key contains a space** (`:118-120`, "Obvious fix, to be removed ASAP"), and on `MissingResourceException` **logs ERROR and returns the key itself**. `trans(key, args…)` goes through `ResourceUtil.format`.
- ⭐ `ResourceUtil.format` `:79-84` **doubles every single quote** before `MessageFormat.format` ("single quotes are preserved"). So a pattern already containing `''` becomes `''''` and prints two quotes; and you cannot use MessageFormat quoting (`'{'`) in these `.properties`. `CheckTranslations` (§9) knows this.
- BSAF (`org.jdesktop.bsaf`) separately reads the **same `.properties` trees** at runtime for actions/resources — that is why `app\build.gradle:238-239` puts `**/*.properties` from `src\main\java` into the jar resources.

## 8. `omr\log\*` — logging

| Class | Role |
|---|---|
| `LogUtil` (`:64`) | static: logback bootstrap + MDC + per-book file appender |
| `LogGuiAppender` (`:40`) | logback appender → static `ArrayBlockingQueue<ILoggingEvent>(10_000)` (`:49-53`); `append` = `offer` + `OMR.gui.notifyLog()` (`:61-68`); GUI drains via `pollEvent()` |
| `LogPane` (`:62`) | Swing pane that renders the queue; created `MainGui.java:215` |
| `LogStepAppender` (`:38`) | appender that calls `StepMonitoring.animate()` per INFO+ event — **never registered** (no Java or `res` reference) ⇒ dead |
| `LoggingStream` (`:27`) | `ByteArrayOutputStream` that flushes to a logger (stdout/stderr redirection, from Nick Stephen) — **no callers** ⇒ dead |

- **`LogUtil.initialize(CONFIG_FOLDER, RES_URI)`** `:201-280` (called from `WellKnowns.java:194`, i.e. earliest static init) — 4-step cascade, first hit wins and sets system property `logback.configurationFile`: (1) existing `-Dlogback.configurationFile` file; (2) `<CONFIG_FOLDER>\logback.xml`; (3) `logback.xml` from the `res` folder / jar (jar copy extracted to a temp file, `deleteOnExit` `:232-244`); (4) **programmatic minimal config**: CONSOLE appender, `INFO`, pattern `"%-5level %caller{1} [%X{BOOK}%X{SHEET}] %msg%n%ex"` (`:256-279`). Messages emitted before logging is ready are queued in `messages` (`Message(level,key,args)` `:392-422`, translated lazily, `allInitialMessages()` `:184`).
- **Config files:** `app\res\logback.xml` is only an *example user file* that `<include>`s `res/logback-elements.xml` (jar) or `file="res/logback-elements.xml"` (dev) (both `optional`); `logback-elements.xml` defines `CONSOLE` (pattern `%-5level [%X{BOOK}%X{SHEET}] %25replace(%file){'\.java$',''} %-4line | %msg%n%ex`), `root INFO`, and silences `org.nd4j.*` + `org.reflections.Reflections` to WARN (**nd4j is no longer a dependency** — stale lines). FILE and GUI appenders are intentionally **not** in XML: added in code.
- **File appender** `addFileAppender` `:130-154` (called `Main.java:212`): `FILE`, `append=false`, `WellKnowns.LOG_FOLDER\<yyyyMMdd'T'HHmmss>.log`. **Per-book** `addAppender(name, folder)` `:100-122` (`CLI.java:843`; removed `CLI.java:982` via `removeAppender` `:290`): file `<name>-<yyyyMMdd'T'HHmm>.log` — **minute resolution**; two same-name books started in the same minute share a path (`append=false` ⇒ second truncates the first's log). `addGuiAppender` `:163-174` only `if gui` (`Main.java:219`).
- **MDC:** keys `BOOK`/`SHEET` (`:69,72`). `LogUtil.start(book|stub)` `:305-333` sets them **only when not on the EDT** (`SwingUtilities.isEventDispatchThread()` guard) — so GUI-thread log lines have no `[book#sheet]` tag; `stopBook/stopStub` `:341-361` mirror. Worker threads must call `start`/`stop` themselves (steps do, via `AbstractSystemStep`/`SheetStub.doStep`).
- `toLevel` `:372-382`: unknown string ⇒ `INFO` (silent).

## 9. `omr\misc\*` — maintenance tools (dev only, not shipped features)

| Tool | `main`? | Purpose | Wired into |
|---|---|---|---|
| `CheckTranslations` (`:97`, author Lucas0623z) | yes; JDK-only, runnable as `java app/src/main/java/org/audiveris/omr/misc/CheckTranslations.java [--locales=fr,zh] [--details] [--markdown=f.md] [--strict] [folder]` | per-locale coverage, missing/obsolete keys, **errors** (bad `MessageFormat` patterns, arg-count mismatch vs English, BOM, invalid UTF-8, orphan translation) and warnings; exit 0 unless `--strict` | Gradle `checkTranslations` (`app\build.gradle:611-621`, `-PcmdLineArgs="--locales=fr,zh --details"`); doc `app\internationalization.md:407` |
| `SchemaGeneration` (`:41`) | yes (`className outputFile`) | `Class.forName` → reflect static `getJaxbContext()` → `generateSchema(OmrSchemaOutputResolver)`; works for any class with `public static JAXBContext getJaxbContext()` (`Book`, `Sheet`, `PlayList`) | `schemas\build.gradle:299` (`genPlainSchema*`) — `persistence-omr-format.md` §11 |
| `DocCheck` (`:48`) | yes | checks handbook cross-links | none (manual) |
| `IconCheck` (`:51`) | yes | checks small/large Crystal icons referenced from BSAF `.properties` against `app\dev\icons` | none |
| `ProjectEncoding` (`:59`) | yes | generates NetBeans `encoding-fragments.xml` so every `.properties` uses project encoding (instructions cite a NetBeans 31 path of the original author) | none; IDE-specific |
| `AlignValues` (`:50`) | yes (`main` `:290`, hard-codes `./src/main/java/org/audiveris/omr`) | pretty-aligns `.properties` values | none (writes `*.aligned`; ignored by `.gitignore`) |
| `RunPartCheck`, `RunSmallStaffCheck`, `RunTablatureCheck` | batch checkers over many books (tablature locations etc.) | none |
| `Debug` (`:51`) | — | "temporarily inject some debugging … in sync with `user-actions.xml`" | none; keep empty |

Run the single-file ones with the build's JDK 25 (`+Build+.bat` uses `C:\Dev\+JDK25+`), working dir = `app\` for the default `src/main/java/...` folder resolution.

## 10. The rest of `omr\util\*` — inventory (grouped)

| Group | Classes | Notes |
|---|---|---|
| **Concurrency / tasks** | `OmrExecutors` (§1), `Concurrency` (`isThreadSafe()` marker), `BasicTask<T,V>` (BSAF `Task` bound to `OmrGui.getApplication()`, `BasicTask.java:45-48`), `VoidTask` (`BasicTask<Void,Void>`), `PathTask`, `PathListTask` (used by `sheet\ui\BookActions` ×13, `SplitAndMerge`, `GuiActions`, `Trainer`…), `WeakPropertyChangeListener` (weak wrapper to avoid listener leaks) | `BasicTask` constructor needs a live GUI app — **cannot be constructed headless** |
| **Entities / ids** | `Entity`, `AbstractEntity`, `EntityIndex`, `BasicIndex`, `Entities`, `Vip`, `IdUtil` (ID strings = letters+digits like `G123`, `O-678`; `compare/increment/decrement/getPrefix/getIntValue`), `Navigable`, `Trimmable`, `InstancesWatcher<E>` (leak-hunt helper, no callers), `TreeNode` (score-tree node) | §3 |
| **I/O** | `ZipFileSystem` (§4), `Zip` (dead), `FileUtil` (`avoidExtensions`, `backup`, `copyTree`, `deleteAll`/`deleteDirectory`, `getExtension`, `getNameSansExtension`, `walkDown`, deprecated `copy`), `UriUtil`, `XmlUtil` (`stripNonValidXMLCharacters`), `CustomXMLStreamWriter`, `WindowsRegistry`, `PathHistory`/`SheetPathHistory`/`AbstractNameHistory`/`PersistentStringSet`/`SheetPath` (recent-files lists persisted in `java.util.prefs`) | see notes below |
| **Text / ints / bytes** | `StringUtil` (`codesOf`, `compare` (natural order), `parseStrings`, `shrink`), `IntUtil` (`parseInts`, `toCsvString`), `NaturalSpec` (spec of non-negative increasing naturals: `decode/encode/normalized/isIncreasing/getCounts`), `RegexUtil` (`escape`, `group`, `getGroup`), `ByteUtil` (`fill`, `raz` on `ByteProcessor`), `LabeledEnum`, `NamedDouble`, `Tipped` | — |
| **Containers** | `Pair`, `PairPredicate`, `Table` (rectangular `byte/short/int` array interface), `Wrapper<T>`, `WrappedBoolean/Double/Integer` (out-params), `Arrangements`, `BrokenLine` (broken line from a modifiable sequence of points, `BrokenLine.java:49-51`) | — |
| **Debug / meta** | `Dumping` (package-relevance-filtered reflective dump; `new Dumping().dump(this)` appears in ~20 builders' debug paths, e.g. `LinesRetriever.java:2308`, `BarsRetriever.java:2883`), `Dumper` (brute-force reflective `toString`, incl. `Dumper.Html` for `BookBrowser` `:657`), `StopWatch` (`start(label)/stop/print`, ms table; **not thread-safe**), `Clock` (`getDate/getElapsed/resetTime`), `Memory` (`gc()`, `free/total/occupied`, `getValue()` runs `gc()` first), `ClassUtil` (`getCallingFrame`, `load(File)`, `loadLibrary(String)` catch-all `Throwable`⇒`false`, `nameOf`), `ChartPlotter` (JFreeChart frame), `Version` (components of a version string, "quoting semantic versioning" per its javadoc; referenced from `Versions`, `Book`, `PlayList`, `SIGraph`) | — |
| **i18n** | `Translator`, `ResourceUtil` (§7) | — |
| **Platform** | `WindowsRegistry` — `query(args…)` shells **`cmd.exe /c reg query …`** (`WindowsRegistry.java:74`), reads merged stdout+stderr in `WellKnowns.FILE_ENCODING`; **only caller `image\Ghostscript.java:114`** (finding the Ghostscript install). No timeout on `waitFor`. | Windows-only; exceptions other than IO/Interrupted rethrown |
| `HorizontalSide`, `VerticalSide` | enums for left/right and top/bottom sides of staves, lines, system boundaries (javadoc `HorizontalSide.java:25`, `VerticalSide.java:25`) | — |

Notes: `FileUtil.backup(Path)` (`:112-133`) renames `x` → `x.backup_NN` for the first free `NN` ≤ `BACKUP_MAX`; returns **`null`** when all are taken or on IO error (caller must handle). `FileUtil.copyTree` (`:167-201`) fails on an existing target *file* (`Files.copy` without `REPLACE_EXISTING`). `Memory.gc()` is only a request (`:65-69`); `Book.java:523,2462` and `SheetStub.java:1682` call it deliberately **before saving** so `WeakGlyph` references of unused glyphs are cleared (comment `Book.java:2462`).

## 11. Test support (`app\src\test\...\util`)

`BaseTestCase` (`app\src\test\java\org\audiveris\omr\util\BaseTestCase.java:32`) — JUnit-3-style `TestCase` base (on `junit:junit:4.13.2`): `assertNears(msg,a,b[,maxDiff=1e-5])` (prints "Comparing …"), `checkException`, `print`, a no-op `testDummy`, and a `runTest` override that banners each test. Math unit tests live in `app\src\test\...\math`. Build side: see `build-gradle-and-dependencies.md` §12 and `testing-and-regression.md`.

## Cross-subsystem dependencies

- → `architecture-and-pipeline.md` §7 (Threading model): `OmrExecutors` call sites, `ProcessingCancellationException`, EDT rules (`@UIThread`, `BasicIndex.publish`).
- → `persistence-omr-format.md`: `Jaxb` adapters, `ZipFileSystem`, `Trimmable`, `BasicIndex` JAXB (`MapAdapter`), `SchemaGeneration`.
- → `constants-and-params.md`: `Param`/`ConstantBasedParam`, `Constant`/`ConstantSet` (the `Constants` blocks seen in `OmrExecutors`), `Navigable(false)` on `scope`.
- → `classifier-and-shapes.md`: `NeuralNetwork`, `PoorManAlgebra` (Nd4j stand-ins), `basic-classifier.zip`, `ZipFileSystem` use in `BasicClassifier`/`SampleRepository`.
- → `app-startup-cli-and-config.md`: `LogUtil.initialize` (`WellKnowns:194`), `Main.java:170/212/219/282`, `CLI.java:843/982`, config folder `logback.xml`.
- → `book-sheet-model.md` / `sig-inters-and-relations.md`: `AbstractEntity` → `Glyph`/`Inter`/`Section`; `InterIndex`/`GlyphIndex`/`BasicLag` over `BasicIndex`; VIP ids.
- → `rhythm-measures-voices.md`: `Rational`, `InjectionSolver` (`ChordsMapper`), `Trimmable` on `Measure`/`MeasureStack`.
- → `steps-grid-headers.md`: `HiLoPeakFinder`/`IntegerFunction`/`Histogram` in `ScaleBuilder`, `NaturalSpline`/`LineUtil.rotation` in `LinesRetriever`.
- → `text-ocr-tesseract.md`: `ClassUtil.load/loadLibrary` (native lib loading helpers), `WindowsRegistry`→`Ghostscript` (PDF input).
- → `build-gradle-and-dependencies.md`: `checkTranslations` task, `jdk.zipfs`/`jdk.unsupported` JRE modules (zip fs, PDFBox), `*.properties` resource inclusion, `logback`/`jaxb` deps.
- → `testing-and-regression.md`: `BaseTestCase`, `math\` tests.
- → `contributing-and-conventions.md`: `CheckTranslations` as the translation gate; Allman + `//---//` banners are the house style these files all follow.

## Non-obvious gotchas

- ⭐ **"high" pool is NORM priority** and "low" is MIN (`OmrExecutors:351/373`); the cached pool is also MIN. There is **no** above-normal pool. With parallelism disabled both fixed pools have **1** thread but `invokeAll` inside a task running on the same pool can then **deadlock** — don't nest `invokeAll` on the same pool (steps use *low*, run-building uses *high*, background uses *cachedLow* — keeping them separate is what avoids this).
- ⭐ **Non-daemon pool threads** (`OmrExecutors:327-329`): a program that forgets `OmrExecutors.shutdown()` never exits. CLI paths rely on `Main.java:282`.
- ⭐ **`ZipFileSystem.create` deletes first** and the FS **must be closed** (`root.getFileSystem().close()`), or the `.omr` stays locked on Windows.
- ⭐ **`ResourceUtil.format` doubles `'`** → don't write MessageFormat-quoted text in `.properties`; `Translator.trans` flags keys with spaces.
- ⭐ **`Double1/3/5Adapter` are lossy by design** (1/3/5 decimals) — a re-saved `.omr` is textually stable but not bit-identical to in-memory doubles; regression baselines (`testing-and-regression.md`) are built on the marshalled text.
- ⭐ **`@Trimmable.Collection` = concrete field types only**, and `afterMarshal` must run or the field stays `null` after a save (`Measure.java:461`, `MeasureStack.java:347`).
- ⭐ **MDC is not set on the EDT** — GUI-thread log lines carry no `[BOOK SHEET]` tag.
- ⭐ **`Rational.gcd` ≠ gcd** (unit-fraction grid, §5.2); `Rational.intValue` rounds (`rint`), not truncates.
- ⭐ **`Population.getVariance` is the unbiased (n−1) estimator** (`BIASED=false`); `n==1 ⇒ 0`; `getMeanValue/getVariance` on an empty population **throw** `RuntimeException("Population is empty")` (`:116,146`) — guard with `getCardinality()`.
- ⭐ **`NeuralNetwork` weights start unseeded** — retraining is non-reproducible unless `NeuralNetwork.setSeed` is called first (global static).
- ⛔ **`GeoUtil.iou` bug** (§5.3) — `1.0` for rectangles disjoint on both axes. (Hand-back #1)
- ⛔ **`Jaxb.marshal(Path)` is `CREATE`-only** (`Jaxb.java:133`, no `TRUNCATE_EXISTING`): safe only because callers delete first; a future caller that doesn't will leave stale tail bytes. (Hand-back #2, low)
- ⛔ **`DoubleNAdapter` shared static `NumberFormat`** (`Jaxb.java:452,491,530`) is not thread-safe under parallel marshalling. (Hand-back #3, unreproduced)
- ⛔ **`Trimmable.beforeMarshal` NPE on a null `@Collection` field** (`Trimmable.java:106`). (Hand-back #4, low)
- ⛔ **`Rational.plus/times` int overflow unchecked** (`Rational.java:362,390`) while `compareTo` is overflow-aware. (Hand-back #5, low)
- ⛔ **`LogUtil.addAppender` minute-resolution log name** (`LogUtil.java:111`) + `append=false` ⇒ same-name books in one minute overwrite each other's log. (Hand-back #6, low)
- ⛔ **`LogGuiAppender` silently drops events when the queue is full** (`offer` return ignored, `:63`; cap 10 000, `:49`) — e.g. a very chatty run with the GUI not draining. (Hand-back #7, low)
- Dead code: `util\Zip`, `log\LogStepAppender`, `log\LoggingStream`, `util\InstancesWatcher`, `math\NeuralNetwork.relu/reluDif`, `misc\Debug`/`ProjectEncoding` (IDE-specific). `logback-elements.xml` still configures `org.nd4j.*` loggers though nd4j is gone.
- Layering leaks worth knowing before refactoring `util`: `BasicIndex` imports `Glyph`, `ShapeSymbol`, `Inter`, `SelectionHint`, `SwingUtilities`; `BasicTask` imports `OmrGui`; `LogUtil` imports `Book`/`SheetStub`. `util` is **not** a clean leaf.

## UNCLEAR — needs verification

- **U1.** The ≈35 small helpers in `util\` (`StringUtil`, `IdUtil`, `NaturalSpec`, `Version`, `Table` implementations, `UriUtil`, `PersistentStringSet`, `Clock`, `Dumper`/`Dumping` internals, `BrokenLine`, `Arrangements`, `ChartPlotter`, `AbstractNameHistory`) were **signature-inventoried and header-read only**; behavior claims about them above come from javadoc + signatures, not a line-by-line trace.
- **U2.** Whether `SheetContainer:310`, `TribeList:122`, `SampleSheet:364/380`, `RunTable:1256`, `PlayList:257`, `ShapeShortcuts:277`, `SheetAnnotations:169` delete the target before `Jaxb.marshal(Path)` (the `CREATE`-without-truncate hazard, §2.1) — only `Sheet` and `Book` were checked.
- **U3.** Which `BasicIndex` subclasses actually marshal through `MapAdapter`/`IndexValue` given its `@XmlElementRefs` list only `Glyph` and `ShapeSymbol` (`BasicIndex.java:510-511`) — `InterIndex`/`BasicLag`/`FilamentIndex` persistence paths were not traced.
- **U4.** Reachability of the `GeoUtil.iou` bug at `SigReducer.java:1523` (is the loop already bounded by `leftBox.intersects(rightBox)` / an x-sorted early-`break`?). The unit-level bug itself is proven.
- **U5.** `OmrExecutors` nested-`invokeAll` deadlock risk with parallelism disabled is **reasoned, not reproduced**.
- **U6.** The DoubleNAdapter data-race is a **reading**, not an observed corruption; whether sheets are actually stored concurrently (vs serially under a book lock) was not traced.
- **U7.** Provenance: no claim is made about which of these files are fork-only vs upstream; `git log` was run only to confirm HEAD `5159b6414`. `CheckTranslations` is attributed to `Lucas0623z` by its own `@author` tag, not by git.
- **U8.** Remaining `math\` internals not traced: `Circle` fit solver, `Ellipse` Halir algorithm, `InjectionSolver`, `Clustering` EM, `HiLoPeakFinder.findPeaks`, `Histogram` peak/max finders, `IntegerFunction` derivative/`Projection` impls, `BasicLine` regression, `Barycenter`, `PointsCollector`, `AreaUtil.verticalCore`.

---
*Authoring basis:* read in full — `util\OmrExecutors`, `Memory`, `WindowsRegistry`, `ZipFileSystem`, `Zip`, `Navigable`, `Entity`, `AbstractEntity`, `BasicIndex`, `Trimmable`, `Translator`, `ResourceUtil`, `StopWatch`, `Concurrency`, `BasicTask`, `param\Param`; `log\LogUtil`, `LogGuiAppender`, `LogStepAppender`, `LoggingStream` (head); `math\Rational`, `GCD`, `Population`, `PoorManAlgebra` (head), `SchemaGeneration`; `res\logback.xml`, `res\logback-elements.xml`. Read in part — `util\Jaxb` (all entry points, `Double1/3Adapter`, `IntegerPositiveAdapter`, `PathAdapter`, `OmrSchemaOutputResolver`, loggers, `StringIntegerAdapter`; facades skimmed by signature), `FileUtil` (avoidExtensions/backup/copy/copyTree), `ClassUtil` (load/loadLibrary), `math\NeuralNetwork` (class doc, fields, `forward`, `train`, `setSeed`, `createMatrix`, `unmarshal`), `LineUtil` (slope/intersection/rotation), `GeoUtil` (`iou`…`touch`), `NaturalSpline` (head), `Histogram` (head), `HiLoPeakFinder` (head), `misc\CheckTranslations` (class doc + patterns), `BaseTestCase`. Signature/Javadoc-header inventory only — all remaining `util\`, `math\`, `misc\` classes. Verified empirically — `GeoUtil.iou` (`IouTest.java` run on `C:\Dev\+JDK25+\jdk25.0.5_1`). Cross-checked call sites by grep (`OmrExecutors`, `ZipFileSystem`, `Trimmable`, `Jaxb.marshal`, `GeoUtil.iou`, `Dumping`, `WindowsRegistry`, `NeuralNetwork`, `extends BasicIndex`). **Live source wins over this Guide** — re-verify `path:line` cites before editing (line numbers drift with every upstream sync).
