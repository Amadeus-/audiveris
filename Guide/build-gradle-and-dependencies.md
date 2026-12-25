# Audiveris — Gradle Build & Dependencies

> **What this file is.** Scope: how the **Gradle build** produces the application — root `build.gradle`, `settings.gradle` (6 subprojects), `gradle.properties`, the `buildSrc` convention plugin `audiveris-commons.gradle`, `app\build.gradle` (dependencies, native OCR libraries, `generateProgramId`, font downloads, jar/resources, JVM args, start scripts, tests, utility tasks), and the fork's two batch scripts (`+Build+.bat`, `+Update (from upstream)+.bat`). The **jlink/jpackage installer path, CI workflows, flatpak, schemas and docs subprojects** are owned by `packaging-ci-and-release.md` — only their build-file seams are noted here. Test content/regression semantics → `testing-and-regression.md`. **Live source wins over this Guide** — versions (`1.5.13`, `3.7.2`, …) churn with every upstream sync. Depth: ✅ source-verified for every file/line cited with `path:line`; Gradle was **not executed** for this pass (read-only), so task-graph claims are from the script text. Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.git\`, `.gradle\`, `app\dev\icons` (the one `app\dev` subtree that matters here is `app\dev\scripts`). ⚠️ `app\private\` **does not exist** in this checkout (the optional-tasks hook, §11, simply finds nothing).

## 0. 60-second orientation

- **Build recipe (fork, Windows):** `C:\Dev\+Audiveris+\+Build+.bat` → JDK 25 from `C:\Dev\+JDK25+` → `gradlew --no-daemon :packaging:collectJars :packaging:customJre` → direct `jpackage --type app-image` → `dist\Audiveris\Audiveris.exe` (§13). Plain developer build: `gradlew build -x test` (what CI runs, `.github\workflows\build-and-test.yml:66`); fast jar only: `gradlew :app:jar` → `app\build\jar\audiveris.jar`.
- **Subprojects** (`settings.gradle:30-45`): `app` (the program), `flatpak` (always included), and — unless `-PisFlatpak=true` — `docs`, `packaging`, `schemas`. Root `build.gradle` is **empty** (the `taskinfo` plugin line is commented out, `build.gradle:12-16`).
- **Single sources of truth:** application version `project.version = '5.12.0'` in `buildSrc\...\audiveris-commons.gradle:21`; Java level `theMinJavaVersion = 25` and `theTessdataTag = 4.1.0` in `gradle.properties:9-10`. A change to either needs follow-ups in **docs/CI/scripts** (§2).
- ⭐ **Java 25 is mandatory to *build*.** No toolchain block exists: `java { sourceCompatibility = JavaLanguageVersion.of(theMinJavaVersion) }` (`audiveris-commons.gradle:82-84`) compiles with **whatever JDK runs Gradle** (`JAVA_HOME`), so a JDK < 25 fails at `javac` (inference from `-source 25`; not run). That is why `+Build+.bat` pins `JAVA_HOME` to `C:\Dev\+JDK25+\<jdk>` for its own process only.
- ⭐ **Everything native (Leptonica/Tesseract) arrives as prebuilt Bytedeco JARs** on Windows x86_64 — no local compile (§5). OCR *language data* (`tessdata`) is **not** part of the build.
- ⭐ **`ProgramId.java` is generated** from `git log` into `app\build\generated-src` and compiled in (§6) — a build without a git checkout fails.
- ⭐ **Three places hold the JVM flags and must be kept in sync by hand:** `app\build.gradle:286-305`, `packaging\build.gradle:207-221`, and `+Build+.bat:76-83` (§9).
- ⭐ Wrapper: Gradle **9.8.2** (`gradle\wrapper\gradle-wrapper.properties`, `distributionUrl=…gradle-9.8.2-bin.zip`, with a pinned `distributionSha256Sum`).

## 1. Project layout — `settings.gradle`, `buildSrc`, root

| File | What it does |
|---|---|
| `settings.gradle:18-24` | `pluginManagement.repositories`: **local** `app/build/dependencies` and `dependencies` (offline Flatpak mirrors) **then** `gradlePluginPortal()` |
| `settings.gradle:27` | `rootProject.name = 'Audiveris'` → feeds `programName` (`audiveris-commons.gradle:56`) |
| `settings.gradle:30-46` | `include 'app'`, `'flatpak'`; `docs`, `packaging`, `schemas` **skipped** when `startParameter.projectProperties['isFlatpak'] == 'true'` (prints "Initialization. isFlatpak is set…") |
| `buildSrc\build.gradle` | plugin `groovy-gradle-plugin` + `gradlePluginPortal()` — turns `buildSrc\src\main\groovy\audiveris-commons.gradle` into a **precompiled script plugin with id `audiveris-commons`** |
| `buildSrc\src\main\groovy\audiveris-commons.gradle` | the convention plugin (§3); applied by `app`, `packaging`, `schemas` (`id 'audiveris-commons'`); `docs`/`flatpak` apply only `base` |
| `build.gradle` (root) | empty `plugins {}` block (commented-out `org.barfuin.gradle.taskinfo`, "temporarily commented out for Flatpak") |
| `gradlew`, `gradlew.bat`, `gradle\wrapper\` | standard wrapper (9.8.2) |

## 2. `gradle.properties` (`gradle.properties`, 38 lines)

| Key | Value | Consumers |
|---|---|---|
| `theMinJavaVersion` | `25` | `audiveris-commons.gradle:81-83` (`sourceCompatibility`); `app\build.gradle:495` (start-script token); `flatpak\build.gradle:82` (`openjdk25`); **every CI workflow** (`setup-java`, via `steps.all.outputs`) |
| `theTessdataTag` | `4.1.0` | **CI only** — `build-and-test.yml:47` → `TESSDATA_TAG` cache key + `.github\install-tessdata.sh`. The Gradle build never reads it |
| `systemProp.file.encoding` | `utf-8` (`:5`) and `UTF-8` (`:37`) — **duplicated** | JVM default charset for Gradle |
| `org.gradle.jvmargs` | `-Dfile.encoding=UTF-8` | daemon JVM |
| `flathubDir` | `../org.audiveris.audiveris` | `flatpak\build.gradle:22` |
| `netbeans.*` | IDE formatter settings | none (NetBeans only) |

- ⭐ **CI parses `gradle.properties` with a regex** (`build-and-test.yml:34-37`: any `key = value` line becomes a step output). Keep `key = value` format; a rename of `theMinJavaVersion`/`theTessdataTag` silently breaks `setup-java`/tessdata caching.
- ⭐ `.gitignore:91` lists `gradle.properties` ("temporary fix") **but the file is tracked** (`git ls-files` shows it) — the ignore rule has no effect on a tracked file; local edits show in `git status`.
- ⛔ **Version drift (upstream state):** `docs\_config.yml:140` `audiveris_functional_version: "5.11"` vs `project.version = '5.12.0'`; both files carry "REMINDER: also update …" comments (`gradle.properties:7`, `audiveris-commons.gradle:20`). `master_java_version: 25` (`docs\_config.yml:143`) currently matches. (Hand-back #1, doc-only)

## 3. The convention plugin — `audiveris-commons.gradle` (84 lines)

- `plugins { id 'java' }` (`:11-13`). **`project.version = '5.12.0'`** (`:21`) — this is the number `+Build+.bat` scrapes (§13) and `ProgramId.PROGRAM_VERSION` embeds.
- **Host/target detection (`:24-53`):** `hostOSName` = `macosx` if `os.name` starts "mac os x", else the lower-cased **first word** of `os.name` (`"Windows 11"` → `windows`); `hostOSArch` maps `amd64|x86-64|x86_64`→`x86_64`, `aarch64`→`arm64`, `arm`→`armhf`, i3/4/5/686→`x86`; `hostOS = "<name>-<arch>"` (here `windows-x86_64`); **`-PtargetOS=<name-arch>` overrides** `targetOS` (default = `hostOS`). `targetOS` selects the Bytedeco native classifier (§5) — it does **not** cross-compile Java.
- **Identity (`:55-60`):** `programName`=`Audiveris`, `programId`=`audiveris`, `companyName`=`Audiveris Ltd.`, `companyId`=`AudiverisLtd` — the `companyId`/`programId` pair is the user-config folder name `…\AudiverisLtd\audiveris` (`app-startup-cli-and-config.md`).
- **Java (`:66-84`):** compile encoding UTF-8 for `compileJava`/`compileTestJava`; **`-Xlint:deprecation`** added to *every* `JavaCompile` of every project (`:71-78`, `-Xlint:unchecked` left commented); `sourceCompatibility = JavaLanguageVersion.of(theMinJavaVersion)`. There is **no `toolchain {}` and no `--release`**.

## 4. Dependencies (`app\build.gradle:97-164`)

Repositories (`:72-91`): `mavenCentral()`, **JBoss** `https://repository.jboss.org/maven2` (comment: "Required to obtain non-free JAI" → `javax.media:jai-core`), `mavenLocal()`; when `-PisFlatpak=true` **only** the offline `../dependencies` repo (`// TODO: check this!`, `:77`).

Plugins (`:11-20`): `audiveris-commons`, `application`, `io.github.jwharm.flatpak-gradle-generator 1.8.0`, `de.undercouch.download 5.7.0` (the font-download tasks, §7).

`implementation(...)` set (versions as of this snapshot):

| Area | Coordinates |
|---|---|
| **OCR natives** | `org.bytedeco:javacpp:1.5.13`, `org.bytedeco:leptonica:1.87.0-1.5.13`, `org.bytedeco:tesseract:5.5.2-1.5.13` (+ per-OS classifier jars at **runtime**, §5) |
| **Music XML** | `org.audiveris:proxymusic:4.0.3` (MusicXML 4 JAXB binding — from Maven Central, `text`/`score` export) |
| **PDF / images** | `org.apache.pdfbox:pdfbox:3.0.6`, `pdfbox-io:3.0.6`, `org.apache.pdfbox:jbig2-imageio:3.0.4`; `com.itextpdf:itextpdf:5.5.13.2` (**iText 5, AGPL**); `com.github.jai-imageio:jai-imageio-core:1.4.0` + `jai-imageio-jpeg2000:1.4.0`; `javax.media:jai-core:1.1.3` (JBoss repo); `net.imagej:ij:1.54p` (ImageJ — `ByteProcessor`, the pixel workhorse of `ij.process.*`) |
| **Math / graph** | `gov.nist.math:jama:1.0.3` (matrices), `org.jgrapht:jgrapht-core:1.5.2` (SIG graph) |
| **UI** | `com.formdev:flatlaf:3.7.2`, `com.jgoodies:jgoodies-forms:1.9.0`, `org.jdesktop.bsaf:bsaf:1.9.2` (Swing Application Framework — actions/resources/tasks), `org.bushe:eventbus:1.4` (selection/event bus), `org.jfree:jfreechart:1.5.6` (charts), `net.java.dev.jna:jna:5.14.0` (used by `Audiveris.java` for Windows Unicode argv) |
| **XML / JAXB** | `javax.xml.bind:jaxb-api:2.3.1`, `com.sun.xml.bind:jaxb-core:2.3.0.1`, `jaxb-impl:2.3.1` (**listed in both `implementation` and `runtimeOnly`**, `:107`, `:133` — redundant) — JAXB is **not** in the JDK since 11, hence these |
| **CLI / log / misc** | `args4j:args4j:2.37`, `ch.qos.logback:logback-classic:1.4.14`, `org.slf4j:slf4j-api:2.0.17`, `org.apache.directory.studio:org.apache.commons.io:2.4` (an OSGi repackage of **commons-io 2.4**, used by `FileUtils` in `LogUtil`), `org.commonmark:commonmark:0.27.0`, `org.kohsuke:github-api:1.330`, `org.reflections:reflections:0.10.2`, `net.jcip:jcip-annotations:1.0` |
| **test** | `junit:junit:4.13.2`, `org.jgrapht:jgrapht-ext:1.5.2`, `io.github.java-diff-utils:java-diff-utils:4.12` |

- ⭐ **No Nd4j/DL4J** — replaced by `math\PoorManAlgebra` + `math\NeuralNetwork` (`utilities-and-math.md` §5); `logback-elements.xml` still names the old `org.nd4j.*` loggers.
- Dependency versions are **inline string literals** in one `implementation(...)` call (no version catalog) — bump with a text edit; Flatpak builds additionally need the offline mirror regenerated (`flatpakGradleGenerator`, §11).
- Version vars at the top (`:26-28`): `ext.tessVersion='5.5.2'`, `leptVersion='1.87.0'`, `jcppVersion='1.5.13'` — **keep the three consistent with each other** (Bytedeco publishes `<lib>-<javacppVersion>` pairs; a mismatch is a `NoSuchMethodError`/missing-jar at run time, not a Gradle error).

## 5. Native OCR libraries — prebuilt vs local JNI (`app\build.gradle:30-64`, `136-225`)

- `hasPrebuiltJni = targetOS in ['linux-x86_64','linux-arm64','macosx-x86_64','macosx-arm64','windows-x86_64']` (`:36-37`). `javacppPlatforms` (`:40-41`) = platforms JavaCPP *can* build for but Bytedeco doesn't ship: `freebsd-x86_64, linux-x86, linux-armhf, linux-ppc64le, linux-riscv64, windows-x86, windows-arm64`.
- **`useLocalJni`** (`:51-54`): `-PlocalJni=true|false` if given; else **true only if** no prebuilt exists **and** `targetOS` is in `javacppPlatforms` **and** both headers exist: `<localBase>/include/leptonica/allheaders.h` and `<localBase>/include/tesseract/version.h` (`:49-50`). `localBase` = `-PlocalBase=…` else `/usr` on Linux, `/usr/local` elsewhere (`:47-48`). Otherwise → **"OCR-less build"**.
- **Prebuilt path (our Windows build):** `runtimeOnly("org.bytedeco:leptonica:1.87.0-1.5.13:windows-x86_64", "org.bytedeco:tesseract:5.5.2-1.5.13:windows-x86_64")` (`:139-142`). Those jars carry the DLLs *and* the transitive native deps; `javacpp` extracts them to its cache at first use. If `targetOS` is unsupported and no local headers: `logger.warn("No prebuilt OCR libraries for …")` (`:144`) and the build **still succeeds** — OCR fails at run time (`text-ocr-tesseract.md`).
- **Linux trick** (`:157-164`): on `targetOS == linux-x86_64` (and not local JNI) **also** add the `linux-arm64` classifiers so one Linux package covers both CPUs.
- **Local JNI path** (`:166-225`, only when `useLocalJni`): configuration `jniBuilder` (+javacpp/leptonica/tesseract sources), one `JavaExec` task per preset — `buildJniJavacpp`, `buildJniLeptonica`, `buildJniTesseract`, main class `org.bytedeco.javacpp.tools.Builder`, args `-properties <targetOS> -Dplatform.includepath=<localBase>/include -Dplatform.linkpath=<localBase>/lib -d build/jni/stage/org/bytedeco/<name>/<targetOS> <preset class glob>` — then `jniJar` (`bytedeco-<targetOS>.jar` in `build\jni`) added as `runtimeOnly`. Inputs include the installed header/lib files so an OS package upgrade re-triggers it. **Never used on this Windows machine.**
- ⭐ **Bytedeco/Tesseract versions are pinned, not floating** — to upgrade Tesseract/Leptonica change `ext.*Version` (`:26-28`) and re-test `omr\text\tesseract\*` (the `TesseractOrder`/`TesseractOCR` API is JavaCPP-generated and version-sensitive; see `text-ocr-tesseract.md`, and the OCR-seam note in `architecture-and-pipeline.md` §8).

## 6. `generateProgramId` — git → `ProgramId.java` (`app\build.gradle:394-486`)

Chain: `compileJava.dependsOn('generateProgramId')` (`:486`) → `generateProgramId` (`:456`) `dependsOn 'checkCommit'` (`:459`), `onlyIf { project.hasProperty('commitChanged') }` (`:460`).

1. **`getCommit`** (`:396-407`, `Exec`): `git log -n1 --pretty=%H -- :^../flatpak/flathub` (commit of the newest change **excluding** the flathub folder) → stored in `app.ext.commit`.
2. **`createBuildFolder`** (`:409-420`) ensures `app\build\`.
3. **`checkCommit`** (`:423-453`): compares with `app\build\commit.properties`; sets `app.ext.commitChanged='true'` if the file is missing or the hash differs; **always rewrites** the cache file.
4. **`generateProgramId`** writes `app\build\generated-src\org\audiveris\omr\ProgramId.java` — an `interface` with six `public static final String` constants: `COMPANY_NAME`, `COMPANY_ID`, `PROGRAM_NAME`, `PROGRAM_ID`, `PROGRAM_VERSION`, `PROGRAM_BUILD` (= the commit hash). `sourceSets.main.java.srcDir 'build/generated-src'` (`:233-236`) compiles it.

On this machine at the snapshot the generated file reads `PROGRAM_VERSION = "5.12.0"`, `PROGRAM_BUILD = "7baaf62ad44e…"` — **not** HEAD `5159b6414…`, i.e. the last Gradle build predates the HEAD commit; the next build regenerates it (hash changed).

- ⭐ **Needs `git` on PATH and a real checkout** — `getCommit` is an `Exec` with `commandLine = "git log …".split(' ')`; a source tarball without `.git` fails the whole build.
- ⭐ **Dirty working tree is invisible:** only the *last commit hash* is recorded. Uncommitted edits don't change `PROGRAM_BUILD` and don't force regeneration. On the fork, `PROGRAM_BUILD` is a **fork** commit hash (shown by the program's About/version — `app-startup-cli-and-config.md`).
- ⛔ **Stale-generated-source trap:** `onlyIf commitChanged` is keyed on `commit.properties`, not on the existence of `ProgramId.java`. Deleting only `build\generated-src` (not all of `build\`) leaves `commit.properties` unchanged ⇒ `generateProgramId` is **skipped** ⇒ `compileJava` fails with "cannot find symbol `ProgramId`". `gradlew clean` (removes all of `build\`) is safe. (Hand-back #2, low)
- `ProgramId` is the *only* generated source; `Constants`/`Param` defaults do not come from it.

## 7. Fonts downloaded at build time (`app\build.gradle:327-351`)

| Task | Source | Destination | Notes |
|---|---|---|---|
| `downloadBravura` | `https://github.com/steinbergmedia/bravura/releases/download/bravura-1.480/Bravura.otf` (`BravuraText.otf` line commented) | `app\res\` | `overwrite false` — skipped if present |
| `downloadJazzPerc` | `https://ttfonts.net/sfonts/2/20683_JazzPerc.ttf` | `app\res\JazzPerc.ttf` | `overwrite false`, `tempAndMove true`; **third-party host, not an official source** |

`classes { dependsOn 'downloadBravura'; dependsOn 'downloadJazzPerc' }` (`:348-351`) — so **a plain `compile`/`jar` needs network on the first build**. Both fonts are `.gitignore`d (`.gitignore:36-38`: `Bravura.otf`, `BravuraText.otf`, `JazzPerc.ttf`) and **present on disk** here (`app\res\Bravura.otf`, `JazzPerc.ttf`), so offline rebuilds work. The other fonts (`Leland.otf`, `FinaleJazz*.otf`, `MusicalSymbols.ttf`, `Primus.ttf`) are **tracked** in git. Both task comments say "Remember to also update Flatpak `org.audiveris.audiveris.template.yml`" (the flatpak manifest duplicates the URLs). Font→symbol-table semantics → `ui-swing.md` / `classifier-and-shapes.md`.

- ⛔ If `ttfonts.net` is down/changes the file, a **clean clone cannot build** (no mirror, no checksum on either download task). (Hand-back #3, supply-chain/robustness)

## 8. The jar & resources (`app\build.gradle:231-253`, `354-375`)

- **`sourceSets.main`**: Java from `src/main/java` + `build/generated-src`; **resources** from `src/main/java` filtered to `**/*.properties` (BSAF/`Translator` bundles at runtime) and `**/icon-*.png`, plus `dev/icons` `**/*.png` (Crystal icons, "needed at runtime in `build/resources/main`"). `test` = `src/test/java`.
- **`jar`** (`:354-375`): output `app\build\jar\audiveris.jar` (`archiveFileName = programId + ".jar"`, `destinationDirectory 'build/jar'`); excludes `**/doc-files/**`; **`from(file('res')) { into 'res' }` (`:363-365`) copies the whole `app\res\` folder into the jar under `res/`** — fonts, `basic-classifier.zip`, `logback*.xml`, `drum-set.xml`, `system-actions.xml`, `shape-shortcuts.xml`, icons, splash, `alias-patterns.xml`, `ISO639-3.xml`. At run time code finds them via the `RES_URI` (jar vs dev folder) in `WellKnowns`/`UriUtil`. Because `downloadBravura/JazzPerc` write into `res\`, **the jar silently omits the fonts if the download didn't run before `jar`** (it does, via `classes`).
- **Manifest:** `Built-By`/`Specification-Title/Vendor/Version`/`Implementation-Version` and **`Main-Class: <mainClass>`** where `ext.mainClass` defaults to **`programName` = `Audiveris`** (`:60-66`) — the default-package class `app\src\main\java\Audiveris.java`, which only delegates to `org.audiveris.omr.Main.main(fixWindowsArgs(args))`. Override with `-PmainClass=…` (affects `application.mainClass`, jar manifest, `packaging`'s `mainClass`).
- The jar is **not fat**: dependencies are separate jars (collected by `:packaging:collectJars`, §13 / `packaging-ci-and-release.md` §1).
- `javadoc` (`:536-548`): title `Audiveris-<version> API`, overview `src/main/java/overview.html`, copies `**/*.png` into `build/docs/javadoc`; `Xdoclint:none` set for all projects (`:551-559`, guarded by an always-true `isJava8Compatible()`).

## 9. JVM arguments & the custom-JRE module list — the triple-copy hazard

`application { … }` (`app\build.gradle:280-306`) sets `applicationDefaultJvmArgs` (used by `run`, `installDist` start scripts, and passed to tests, §12):

| Flag | Why |
|---|---|
| `--add-exports=java.desktop/sun.awt.image=ALL-UNNAMED` | "limitations brought by Java 9+ (Jigsaw)" — the code reaches into `sun.awt.image` |
| `--enable-native-access=ALL-UNNAMED` | JavaCPP/JNA native access without warnings (JDK 24+ makes this mandatory-ish) |
| `-Dsun.java2d.uiScale.enabled=true` | HiDPI/scaling on Linux Wayland (GNOME/KDE) |
| `-Dfile.encoding=UTF-8`, `-Dstdout.encoding=UTF-8`, `-Dstderr.encoding=UTF-8` | enforce UTF-8 (the code and `.properties` rely on it) |
| *(macOS only)* `--add-exports=java.desktop/com.apple.eawt=ALL-UNNAMED` | BSAF reflective `com.apple.eawt.Application`; without it a noisy `IllegalAccessException` and a dead macOS "Quit" item |

Heap flags are **not** in `applicationDefaultJvmArgs`; they live only in `tasks.run` (`minHeapSize='512m'`, `maxHeapSize='8g'`, `:310-312`) and in the installer options.

- ⚠️ **The comment at `app\build.gradle:283` says it plainly: "the same arguments should be copied into the `javaOptions` of `packaging/build.gradle`"** — and `packaging\build.gradle:206` says "Check consistency with `applicationDefaultJvmArgs`". Today the copies **agree** (`packaging\build.gradle:207-214` = the same 6 flags **plus** `-Xms512m -Xmx8G`; macOS variant `:220-222`). **Any new JVM flag must be added in all three places**: (1) `app\build.gradle` `applicationDefaultJvmArgs`, (2) `packaging\build.gradle` `javaOptions`, (3) **`+Build+.bat`** `--java-options` lines (`:76-83`), because the fork's app-image is made by calling `jpackage` directly (it does *not* go through the packaging project's `jpackage` task). Forgetting (2)/(3) yields an installed/app-image build that **behaves differently from `gradlew run`** (e.g. `IllegalAccessError` on `sun.awt.image`, mojibake). Cross-ref `packaging-ci-and-release.md` §1/§2.
- **Custom JRE module list** (`packaging\build.gradle:107-108`): `java.base, java.datatransfer, java.desktop, java.naming, java.xml` + `jdk.accessibility, jdk.crypto.ec, jdk.localedata, jdk.unsupported, jdk.zipfs` (comments `:97-101`: `jdk.unsupported` needed by PDFBox's `Cleaner`; `jdk.zipfs` = the zip file-system provider that `ZipFileSystem` needs for `.omr`; `jdk.localedata` for non-US locales; `jdk.crypto.ec` fixes `SSLHandshakeException`). A new dependency that needs another JDK module (e.g. `java.sql`, `java.logging`, `jdk.httpserver`) will pass `gradlew run` (full JDK) but **fail only in the jlink'd runtime** — see UNCLEAR U3.

## 10. Start scripts (`app\build.gradle:488-504`, `app\dev\scripts\*`)

- `tasks.withType(CreateStartScripts)` sets `applicationName = rootProject.name` (→ `Audiveris` / `Audiveris.bat`), and **before** generation copies the two templates from `dev/scripts/` into `build/` while replacing the token `THE_MIN_JAVA_VERSION` with `theMinJavaVersion` (25), then points `unixStartScriptGenerator.template` / `windowsStartScriptGenerator.template` at those copies.
- `custom-windowsStartScript.txt:74-89`: `set /a min_java_version=THE_MIN_JAVA_VERSION`; parses `"%JAVA_EXE%" -fullversion` (`for /f tokens^=2-5 delims^=.-_^"` → `version=%%j`); **if `version < min` prints WARNING (3 lines), `pause`, and `goto fail` — i.e. aborts with exit 1**. Finds Java via `JAVA_HOME` else `java.exe` on PATH; honors `JAVA_OPTS` and `AUDIVERIS_OPTS` (`${optsEnvironmentVar}`).
- `custom-unixStartScript.txt:239`: `min_java_version="THE_MIN_JAVA_VERSION"` — the same abort logic for POSIX.
- ⭐ The check protects only the **script** launch path (`installDist`/`distZip`); a double-clicked jpackage app-image bundles its own JRE and bypasses it. The `+Build+.bat` output (`dist\Audiveris\Audiveris.exe`) is therefore *not* guarded by these scripts.
- ⛔ `tasks.register('debug', JavaExec)` sets **`mainClass = mainClass`** (`:527`) — inside the task closure the right-hand `mainClass` resolves to the task's own property, so it is a **self-assignment**: the debug task has no main class unless one is supplied on the command line. Dead-ish helper. (Hand-back #4, trivial)

## 11. Utility / optional tasks (`app\build.gradle`)

| Task | Lines | Purpose |
|---|---|---|
| `run` (built-in, customized) | 310-325 | heap 512m–8g; `-PjvmLineArgs=a,b` → `jvmArgs`; `-PcmdLineArgs=x,y` → program args (comma-separated — **no commas inside an arg**) |
| `printTemplates` | 597-607 | runs `org.audiveris.omr.image.TemplateFactory` (head-template printout); `-PcmdLineArgs` |
| `checkTranslations` | 611-621 | runs `omr\misc\CheckTranslations` (`workingDir = projectDir`), e.g. `gradlew checkTranslations -PcmdLineArgs="--locales=fr,zh --details"`; **never fails the build** unless `--strict` (`utilities-and-math.md` §9) |
| `flatpakGradleGenerator` (plugin task) | 565-585 | writes `build\dependencies.json` + downloads into `dependencies\` for the offline Flatpak build; exposed as `sharedConfiguration` artifact for the `flatpak` project |
| `getCommit` / `checkCommit` / `createBuildFolder` / `generateProgramId` | 394-486 | §6 |
| `downloadBravura` / `downloadJazzPerc` | 329-346 | §7 |
| **private hook** | 591-594 | `fileTree("$projectDir/private").include('*.gradle').each { apply from: file }` — ability to drop **uncommitted** `app\private\*.gradle` task files (the author's "save" tasks). **`app\private\` does not exist here**, so the hook is a no-op. `.gitignore:58` ignores a **root-level** `private/*`, **not** `app/private/` — a file placed in `app\private\` would show as untracked (relevant if the fork wants local-only tasks) |

## 12. Tests (`app\build.gradle:377-392`, `508-522`)

- Sources `app\src\test\java` (subfolders `glyph image jaxb math moment run score sheet sig text ui util` + `CLITest.java`, `XmlExportRegressionTest.java`). JUnit **4.13.2** (also JUnit-3-style `BaseTestCase`, `utilities-and-math.md` §11).
- `tasks.test` excludes `**/org/audiveris/omr/jaxb/basic/**` and `…/jaxb/facade/**` (helper classes "not meant for JUnit", `:379-380`).
- **`-Pregression=<mode>`** (`:382-391`): `no_test` ⇒ exclude `**/*XmlExportRegressionTest*`; `test_update` ⇒ `environment("AUDIVERIS_UPDATE_BASELINE","true")` (regenerates the baseline); `test` or **absent** ⇒ the regression test **runs**. CI wiring: `build-and-test.yml:8-16,72-78` (`workflow_dispatch` input, default `no_test`; `./gradlew test -Pregression=${{ inputs.regression }}`; on a plain `push` the input is empty ⇒ `-Pregression=` matches none of the branches ⇒ the regression test **runs** — inference, see U4). Details/baseline format → `testing-and-regression.md`.
- Second `test {}` block (`:508-522`): `testLogging` (failed events, full exceptions, stack traces, `showStandardStreams = true`); **`systemProperty 'audiveris.jvmArgs', application.applicationDefaultJvmArgs.join(',')`** — tests that spawn a separate Audiveris JVM re-use the app's JVM flags; **`audiveris.user.folder` = `app\build\test-user`** — hermetic config (tests never touch `%APPDATA%\AudiverisLtd`). The in-process test JVM itself does **not** get `--add-exports`.
- Also `tasks.withType(Test)` sets `file.encoding=UTF-8` (`:270-272`), `Copy`/`ProcessResources` `filteringCharset='UTF-8'` (`:265-277`).

## 13. The fork's batch scripts (repo root; added in commit `5159b6414` "Add fork setup scripts (+Update from upstream, +Build)")

### 13.1 `+Build+.bat` (110 lines) — "build the fork into a self-contained jpackage app-image"

1. `JAVA_HOME` is **cleared**, then set (this process only) to the first folder under **`C:\Dev\+JDK25+\`** that contains `bin\java.exe` (`:15-24`); requires `bin\jpackage.exe` (`:25-28`); prepends it to `PATH`. Machine JDK 17 / env vars are never changed. (On disk: `C:\Dev\+JDK25+\jdk25.0.5_1`.)
2. `cd /d C:\Dev\+Audiveris+`; **`APPVER`** = token 2 of the line starting `project.version` in `buildSrc\...\audiveris-commons.gradle`, split on `'` (`:39`) — fragile: it depends on the exact `project.version = '5.12.0'` text format.
3. Deletes `packaging\build\jars`, `custom-jre`, `image` (`:47-49`) — **required**, because `:packaging:collectJars` and `:packaging:customJre` are guarded by `onlyIf folder-does-not-exist` (`packaging\build.gradle:79-81,93-95`) and would otherwise reuse stale jars/JRE.
4. `call gradlew.bat --no-daemon :packaging:collectJars :packaging:customJre` (`:53`) → compiles `app` (`:app:classes` → downloads fonts if missing, generates `ProgramId`), copies `audiveris.jar` + **all runtime-classpath jars** into `packaging\build\jars`, and `jlink`s `packaging\build\custom-jre` (§9 module list).
5. Calls **`jpackage --type app-image`** directly (`:64-83`): `--name Audiveris --app-version %APPVER% --vendor audiveris.org --description "Optical Music Recognition" --input packaging\build\jars --main-jar audiveris.jar --main-class Audiveris --runtime-image packaging\build\custom-jre --icon app\res\icon-256.ico --win-console --dest packaging\build\image` + the JVM options (`--add-exports…`, `--enable-native-access…`, `-Dsun.java2d.uiScale.enabled=true`, UTF-8 ×3, **`-Xms512m -Xmx8G`**). Reason (comment `:61-62`): the packaging project's own `jpackage` task can only do MSI/EXE installers and **needs WiX**; `--win-console` keeps stdout usable for CLI/batch. No `--file-associations`/`--win-menu`/license — app-image only.
6. Verifies `packaging\build\image\Audiveris\Audiveris.exe` exists, removes old `dist\Audiveris`, **`xcopy`s the image to `C:\Dev\+Audiveris+\dist\Audiveris\`**, prints `BUILD OK: …\dist\Audiveris\Audiveris.exe`. Exit code 1 on any failure. `dist\*` and `*.exe` are `.gitignore`d (`.gitignore:32,22`).
- This is the artifact the user points the local Reprise at (the *portable/uncompressed* build, no installer). Installer path (WiX, `gradlew :packaging:jpackage -PinstallerType=…`) is upstream's, owned by `packaging-ci-and-release.md`.

### 13.2 `+Update (from upstream)+.bat` (160 lines) — two-branch sync

Branch model (header comment): **`development` = PRISTINE mirror of `upstream/development` (never a fork commit); `reprise` = all fork work.** Flow `upstream/development → development → reprise`.

1. `git fetch upstream`; `git checkout reprise`; record `DEV_BEFORE`/`RM_BEFORE`.
2. **`git fetch upstream development:development`** — fast-forward-only update of the local `development` ref without checking it out; if it can't fast-forward ⇒ `:devnotff`: warns that something was committed to `development` (it must stay pristine), **changes/pushes nothing**, exit 1.
3. If `development` moved, **`git push origin development` immediately** (before the merge) so the mirror always publishes even when the merge conflicts.
4. `git merge --no-edit development` into `reprise`; conflict ⇒ `:conflict` (resolve, commit, build, push manually; **nothing pushed**).
5. If anything changed: prompt `Build-verify reprise before pushing it (JDK 25 jpackage build)? [Y/n]` → `call +Build+.bat`; on success prompt `Push build-verified reprise to origin now? [Y/n]` → `git push origin reprise`. Build failure / decline / missing `+Build+.bat` ⇒ **reprise is NOT pushed** and a manual-push note is printed. No-change ⇒ `:nochange`.
- ⭐ **Policy encoded:** `reprise` is only pushed after a green *build* (not tests). `development` is pushed unconditionally. There are **no submodules and no overlay patch** step (explicitly absent vs the Reprise bat).
- ⭐ **`:nochange` never offers a push** — if local `reprise` is *ahead of* `origin/reprise` from earlier unpushed commits and upstream has nothing new, the script reports "Already up to date" and skips the push prompt; push those by hand.
- ⭐ The merge strategy is plain `git merge` (not rebase) ⇒ upstream `5.12.x` bumps land as merge commits; conflicts most likely in `audiveris-commons.gradle` (version), `app\build.gradle`, `docs\_config.yml`, `gradle.properties` when upstream changes versions the fork also touched.
- `%DEV_BEFORE:~0,9%` style 9-char hash display; `pause` before exit. Run from any directory (`cd /d`).

## 14. Other subprojects' build files (seams only)

| Subproject | File | Seam to know |
|---|---|---|
| `packaging` | `packaging\build.gradle` (312 lines) | plugins `base`, `audiveris-commons`, `org.panteleyev.jpackageplugin 2.0.1`; tasks `collectJars` (`dependsOn :app:classes`, copies `app.tasks.jar` + `app.sourceSets.main.runtimeClasspath`), `customJre` (`jlink`), `jpackage` (`dependsOn customJre, collectJars`; `-PinstallerType=`), `mac*` icon tasks, `linuxGetName/Version`; needs **WiX 3+** (Windows), `fakeroot` (Linux), `imagemagick`+`iconutil` (macOS). → `packaging-ci-and-release.md` §1 |
| `schemas` | `schemas\build.gradle` (415 lines) | applies `audiveris-commons`; `genPlainSchema{Book,Sheet,PlayList}` run `omr.misc.SchemaGeneration`, `injectJavadoc` (`org.audiveris.schema.SchemaAnnotator`), `xsltproc` HTML; main task `genSchemaDoc`. → `persistence-omr-format.md` §11 |
| `docs` | `docs\build.gradle` (35 lines) | `base`; `handbookPdf`/`handbookPdfLocalhost` = `sh ./pdf/pdf-build.sh` (needs `sh`) |
| `flatpak` | `flatpak\build.gradle` (129 lines) | `base`; depends on `:app:classes` + `:app:flatpakGradleGenerator`; `flathubDir` property; `OPEN_JDK = openjdk25` from `theMinJavaVersion` |

## Cross-subsystem dependencies

- → `packaging-ci-and-release.md`: §9 JVM-flag triple-copy and jlink module list; `+Build+.bat` vs the `jpackage` task; `.github\workflows\*` (they read `gradle.properties`, run `./gradlew build -x test` / `test -Pregression`).
- → `testing-and-regression.md`: `-Pregression=no_test|test|test_update`, `AUDIVERIS_UPDATE_BASELINE`, `audiveris.user.folder`, `audiveris.jvmArgs` system properties.
- → `app-startup-cli-and-config.md`: `Audiveris.java` → `Main`; `ProgramId` constants; `companyId/programId` config folder; start-script Java check; `RES_URI` jar-vs-dev `res` lookup (`WellKnowns`).
- → `text-ocr-tesseract.md`: Bytedeco `tesseract`/`leptonica` versions & the native-library selection (§5); `tessdata` is runtime data, tag `4.1.0` only for CI.
- → `classifier-and-shapes.md`: `app\res\basic-classifier.zip` is jar-packaged via `res\` (§8); Nd4j removal.
- → `persistence-omr-format.md`: JAXB 2.3.x deps (§4), `schemas` project, `SchemaGeneration`.
- → `utilities-and-math.md`: `checkTranslations` task, `jdk.zipfs`/`jdk.unsupported` modules, `*.properties` resource inclusion, `BaseTestCase`.
- → `ui-swing.md`: FlatLaf/BSAF/JGoodies/eventbus, fonts (`Bravura`, `Leland`, `MusicalSymbols`, `Primus`, `JazzPerc`).
- → `contributing-and-conventions.md`: `-Xlint:deprecation` on, UTF-8 everywhere, Java 25 baseline.

## Non-obvious gotchas

- ⭐ **First build needs network** (Bytedeco + all Maven deps + `Bravura.otf` from GitHub + `JazzPerc.ttf` from `ttfonts.net`). After one success, fonts live in `app\res\` (ignored by git) and deps in `~\.gradle\caches`.
- ⭐ **`+Build+.bat` is the only thing that sets JDK 25.** Running `gradlew` from a shell whose `JAVA_HOME` is JDK 17 fails. `--no-daemon` is deliberate (so the per-process `JAVA_HOME` can't leak into a reused daemon).
- ⭐ `collectJars`/`customJre` **skip if their output folder exists** (`packaging\build.gradle:79-81,93-95`) — running them by hand after a dependency bump reuses **stale jars**; `+Build+.bat` deletes the folders first for this reason.
- ⭐ **Version number lives in `audiveris-commons.gradle:21`** and `+Build+.bat` regex-scrapes it; reformatting that line breaks the build script (`[ERROR] Could not determine project.version`).
- ⭐ **`ProgramId` build hash = last commit hash**, not working-tree state (§6) — a fork build made from uncommitted edits is indistinguishable from its HEAD.
- ⭐ **`-PlocalJni` is a Linux/FreeBSD concern** — irrelevant on this Windows x86_64 fork; don't touch lines 166-225 when changing OCR versions.
- ⭐ **`app\res` is bundled wholesale** into the jar (`:363`): dropping any file there (even a stray large `.zip`) ships it.
- ⛔ **`debug` task self-assigns `mainClass`** (`app\build.gradle:527`). (Hand-back #4)
- ⛔ **`ProgramId` regeneration is keyed on `commit.properties`, not on the file** (§6). (Hand-back #2)
- ⛔ **Unpinned third-party font download** (`ttfonts.net`, no checksum) (§7). (Hand-back #3)
- ⛔ **Docs version drift** `_config.yml` 5.11 vs 5.12.0 (§2). (Hand-back #1)
- Redundant: `jaxb-impl` in both `implementation` and `runtimeOnly`; `systemProp.file.encoding` set twice in `gradle.properties`; `ext.mainClass` default is the *class name string* `"Audiveris"`.

## UNCLEAR — needs verification

- **U1.** **Gradle was not run.** Task ordering (`classes → downloadBravura/JazzPerc`, `compileJava → generateProgramId → checkCommit → getCommit`) and the "JDK < 25 fails" claim are read from scripts / reasoned, not observed. Verify with `gradlew :app:tasks --all` / `:app:jar --dry-run` and a deliberate JDK 17 attempt in a throwaway shell.
- **U2.** How `sourceCompatibility = JavaLanguageVersion.of(25)` (a `JavaLanguageVersion`, not a `JavaVersion`) is coerced by Gradle 9.8.2, and whether it sets `-source/-target 25` or `--release 25` — the fork *does* build with it (an `audiveris.jar` and `dist\Audiveris` exist), but the exact javac flags were not captured (`gradlew -i :app:compileJava` shows them).
- **U3.** Whether the **jlinked custom JRE** is missing any module the code needs at run time (`java.logging`, `java.sql`, `java.prefs` — `PathHistory`/`PersistentStringSet` use `java.util.prefs`, `jdk.httpserver`, `java.management`…). The list in `packaging\build.gradle:107-108` omits `java.prefs`/`java.logging`/`java.management` explicitly; they may be pulled in transitively by `java.desktop`'s `requires` closure under `jlink`, but this was **not verified** (`jlink --list-modules` on the built `packaging\build\custom-jre`, or run the app-image headless with `-batch`).
- **U4.** CI `push` runs: whether `-Pregression=` (empty value) really leaves `XmlExportRegressionTest` enabled (inference from `app\build.gradle:382-391`), and whether the baseline exists for the fork.
- **U5.** `app\dev\tessdata` / `.github\install-tessdata.sh` contents and which `traineddata` versions the OCR needs at run time — only the *tag* property was traced.
- **U6.** Offline/Flatpak repository behavior (`maven { url = '../dependencies' }` "TODO: check this!") — not exercised.
- **U7.** Whether `git log -n1 -- :^../flatpak/flathub` behaves as intended when the working directory is `app\` (pathspec is relative to the Exec `workingDir`, which is `app`) on the fork (the **`flatpak\flathub` folder exists?**) — result on disk is a valid hash (`commit.properties` present), so it works at least here.
- **U8.** Provenance: no claim is made about which build-file lines are fork-only vs upstream. The only git-verified fact is that **`+Build+.bat` and `+Update (from upstream)+.bat` were added by `5159b6414`**, the current HEAD. Everything else (e.g. whether `theMinJavaVersion = 25`, Gradle 9.8.2, `localJni`, the `res` copy are upstream) needs `git log -S`/`git blame` per item.

---
*Authoring basis:* read in full — `build.gradle`, `settings.gradle`, `gradle.properties`, `gradle\wrapper\gradle-wrapper.properties`, `buildSrc\build.gradle`, `buildSrc\src\main\groovy\audiveris-commons.gradle`, `app\build.gradle` (all 621 lines), `app\dev\scripts\custom-windowsStartScript.txt`, `+Build+.bat`, `+Update (from upstream)+.bat`, `.gitignore`, `docs\build.gradle`, `.github\workflows\build-and-test.yml` (lines 1-90), generated `app\build\generated-src\org\audiveris\omr\ProgramId.java`, `app\src\main\java\Audiveris.java`. Read in part — `packaging\build.gradle` (header, `collectJars`, `customJre`, `jpackage` options `:14-110`, `:184-243`), `schemas\build.gradle` (header + task grep), `flatpak\build.gradle` (task grep), `custom-unixStartScript.txt` (grep of version/JAVA_HOME lines), `docs\_config.yml` (version keys). Verified on disk — `app\private` absent; `app\res` fonts present/ignored; `git ls-files` for `gradle.properties`, `+Build+.bat`, `+Update (from upstream)+.bat`; `git log` for `5159b6414`; `C:\Dev\+JDK25+\jdk25.0.5_1`; `app\build`, `dist\Audiveris`, `packaging\build\{jars,custom-jre,image}` exist. **Not executed:** Gradle. **Live source wins over this Guide** — re-verify `path:line` cites before editing.
