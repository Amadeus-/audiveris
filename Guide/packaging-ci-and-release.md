# Audiveris — Packaging, CI & Release

> **What this file is.** Scope: everything that turns the Gradle build into shippable artifacts and automation — `packaging\build.gradle` (jlink custom JRE + `jpackage`, the `org.panteleyev.jpackageplugin`), the **fork's `+Build+.bat` jpackage app-image workaround**, the Scoop / winget publishing path, `flatpak\` (manifest template, Flathub dependency generation), `schemas\` (XSD + xs3p HTML doc generation), the `docs\` handbook / PDF build, and the 9 `.github\workflows\*`. It documents HOW artifacts are produced and published, not what the app does. **Live source wins over this Guide** — workflow YAML, action majors and runner labels churn fast; re-verify before editing. Depth: ✅ source-verified for every file cited with `path:line` (all 9 workflows, `packaging`/`flatpak`/`schemas`/`docs` build files, both fork `.bat`s read in full); external behavior (GitHub/Flathub/winget/Scoop side) is unverified and listed in `## UNCLEAR`. Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.git\`, `.gradle\`, `app\dev\icons`. Gradle wiring (plugins, dependencies, `settings.gradle`) is in `build-gradle-and-dependencies.md`; test CI details are in `testing-and-regression.md`.

## 0. 60-second orientation

- **Five Gradle sub-projects** (`settings.gradle:30-45`): `app` (always), `flatpak` (always), and `docs` + `packaging` + `schemas` **only when `-PisFlatpak` is not `true`** (`:35-46`) — the flatpak build deliberately drops them.
- **Single source of truth for versions:** app version = `project.version = '5.12.0'` (`buildSrc\src\main\groovy\audiveris-commons.gradle:21`); Java = `theMinJavaVersion = 25` and `theTessdataTag = 4.1.0` (`gradle.properties:9-10`). Every workflow re-reads `gradle.properties` into step outputs (`grep|sed >> $GITHUB_OUTPUT`) so the Java version is never duplicated in YAML. `docs\_config.yml` is the **one** place that must be hand-synced (`audiveris_functional_version`, `master_java_version`; reminders at `audiveris-commons.gradle:20` and `gradle.properties:8`).
- **Upstream release path** = manual: run workflow `draft-release.yml` → it builds installers on a matrix + handbook PDF + schema-doc ZIP → drafts a GitHub release (draft + prerelease, `draft-release.yml:196-204`) → a human edits/publishes it → publishing triggers `publish-winget.yml` (and Scoop autoupdate). Nothing publishes automatically.
- **Installers are per-OS, built on that OS** (`packaging\build.gradle:7-8`): `jlink` custom JRE → `jpackage` (MSI/EXE, DMG/PKG, DEB/RPM). The task is `:packaging:jpackage`.
- ⭐ **THE FORK DOES NOT USE `:packaging:jpackage`.** On Windows the plugin can only emit `DEFAULT`/`EXE`/`MSI` (`packaging\build.gradle:251-257`; MSI default `:256`, needs **WiX**). There is **no app-image option** in that task. Our fork's `+Build+.bat` therefore runs only `:packaging:collectJars` + `:packaging:customJre` and then calls the JDK's `jpackage.exe --type app-image --win-console` **directly** (§2). Output: `C:\Dev\+Audiveris+\dist\Audiveris\Audiveris.exe`.
- **Fork CI reality:** none of the release/publish workflows are meaningful on `Amadeus-/audiveris` (they hard-code `Audiveris/audiveris` URLs, need `WINGET_PAT` / `FLATHUB_TOKEN` secrets). Only `build-and-test.yml` (on every push) is the fork's CI. Fork build+update are the two local `.bat`s (§2, and `contributing-and-conventions.md` §7).

## 1. `packaging\build.gradle` — jlink + jpackage (upstream path)

Plugin block (`:30-38`): `audiveris-commons`, `base` (for `clean`), and **`org.panteleyev.jpackageplugin` `2.0.1`**. Imports `ImageType` (`:40`).

### 1.1 Tasks

| Task | Lines | What it does |
|---|---|---|
| `linuxGetName` / `linuxGetVersion` (Exec) | `:54-74` | `lsb_release -s -i` / `-s -r` → `pkg.ext.osname` (lower-cased) / `pkg.ext.option` — only wired as `dependsOn` inside the `linux {}` block (`:277-278`). |
| `collectJars` (Copy) | `:76-89` | `dependsOn ':app:classes'`; copies `app.tasks.jar` **plus** `app.sourceSets.main.runtimeClasspath` into `build\jars`. ⚠️ `onlyIf` the folder **does not exist** (`:79-81`) — a second run silently skips (stale jars). |
| `customJre` (Exec) | `:91-109` | `jlink --output build/custom-jre --no-header-files --no-man-pages --strip-debug --add-modules <set>`; same `onlyIf` folder-absent guard (`:93-95`). |
| `macImagemagick`/`macCreateFolder`/`macSimple*`/`macDouble*`/`macSimples`/`macDoubles`/`macListIcons`/`macConvertIcons` | `:111-182` | macOS icon pipeline: `brew install imagemagick`; `magick` resizes `app\...\ui\resources\icon-256.png` to 16..512 (+@2x) into `build\macos.iconset`; `iconutil --convert icns` → `build\Audiveris.icns`. Needs `magick` + `iconutil`. |
| `jpackage` (plugin task, configured) | `:185-312` | See §1.3. |

### 1.2 The jlink module set (`:97-108`)

`java.base, java.datatransfer, java.desktop, java.naming, java.xml` **+** `jdk.accessibility` (Assistive Technologies), `jdk.crypto.ec` (fixes `SSLHandshakeException`), `jdk.localedata` (non-US locales — needed by the i18n work), `jdk.unsupported` (**pdfbox calls `jdk.internal.ref.Cleaner`**), `jdk.zipfs` (zip filesystem provider — `.omr` is a zip). ⚠️ A new library needing another JDK module (e.g. `java.sql`, `jdk.httpserver`) will **work in `gradlew run` but fail in the packaged app** — add it here and in `+Build+.bat`'s runtime image (which uses the same `customJre` output, so one edit covers both).

### 1.3 The configured `jpackage` task (`:185-312`)

- `dependsOn 'customJre'`, `'collectJars'` (`:186-187`); `input = build\jars`, `destination = build\dist`, `runtimeImage = build\custom-jre` (`:189-194`).
- Identity: `appName = programName` (`Audiveris`), `vendor = "audiveris.org"`, `appDescription = "Optical Music Recognition"`, `appVersion = version`, `mainJar = programId + ".jar"` (`audiveris.jar`), `mainClass = app.ext.mainClass` (`Audiveris`), `licenseFile = root LICENSE`, `fileAssociations = dev\omr.properties` (`.omr` → app) (`:196-204`).
- **`javaOptions`** (`:207-214`) — `--add-exports=java.desktop/sun.awt.image=ALL-UNNAMED`, `--enable-native-access=ALL-UNNAMED`, `-Dsun.java2d.uiScale.enabled=true`, `-Dfile.encoding=UTF-8`, `-Dstdout.encoding=UTF-8`, `-Dstderr.encoding=UTF-8`, `-Xms512m`, `-Xmx8G`. 🔗 Comment `:206` + `app\build.gradle:283`: these **must be kept in sync by hand** with `applicationDefaultJvmArgs` in `app\build.gradle` (no shared variable). macOS adds `--add-exports=java.desktop/com.apple.eawt=ALL-UNNAMED` (`:220-222`).
- **`installerType`** (`-PinstallerType=XXX`, `:224-234`): parsed via `ImageType.valueOf(upper)`; per-OS validity checked inside `windows {}`/`mac {}`/`linux {}` blocks.
  - `windows {}` (`:236-258`): icon `app\res\icon-256.ico`, `winDirChooser`, `winMenu`, `winShortcutPrompt`, `winShortcut` all `true`; `winPerUserInstall` commented out (`:242`). **`winConsole = (option == "Console")`** where `option` = `-Poption=Console` (`:245-247`). Allowed types `DEFAULT|EXE|MSI`, **default `MSI`** (`:251-257`).
  - `mac {}` (`:260-274`): `dependsOn 'macConvertIcons'`, `macPackageIdentifier = "org.audiveris.app"`; `DEFAULT|DMG|PKG`.
  - `linux {}` (`:276-289`): icon `icon-256.png`, `linuxShortcut`; `DEFAULT|DEB|RPM`.
- **`doLast` rename** (`:291-311`): every file in `build\dist` renamed `<programName>-<version>-<osname><option>-<hostOSArch><suffix>` e.g. `Audiveris-5.10.0-windowsConsole-x86_64.msi`. 🔗 The Scoop/winget workflows and the Scoop `autoupdate` URL **grep for these exact names** (`build-scoop.yml:57`, `publish-winget.yml:30`) — don't change the pattern casually.

### 1.4 Prerequisites (`packaging\build.gradle:18-21`)

All OSes: `jlink`, `jpackage` (JDK 14+ tools). Windows: **WiX 3+** (for MSI/EXE). Linux: `fakeroot`. macOS: `[image]magick`, `iconutil`. Cross-building is not supported ("must be run on the same OS", `:8`).

## 2. The fork's `+Build+.bat` — app-image without WiX (⭐ fork-only)

`C:\Dev\+Audiveris+\+Build+.bat` (109 lines, added by `5159b6414`). Why it exists: §0 — the plugin task cannot produce an app-image. Flow (line numbers in the `.bat`):

| Step | Lines | Detail |
|---|---|---|
| JDK pin | `:13-30` | `REPO=C:\Dev\+Audiveris+`; finds the folder under **`C:\Dev\+JDK25+\*`** containing `bin\java.exe`, checks `jpackage.exe` exists, prepends it to `PATH`. **Process-scoped only** — machine JDK 17 / env vars untouched. |
| Version | `:37-44` | `findstr /b /c:"project.version" audiveris-commons.gradle` → token 2 split on `'` → `APPVER` (e.g. `5.12.0`). ⚠️ breaks if that line is reformatted (e.g. `project.version="5.12.0"` or a `//` prefix). |
| Clean | `:47-49` | `rmdir` `packaging\build\{jars,custom-jre,image}` — **necessary because `collectJars`/`customJre` skip when their folder exists** (§1.1). |
| Gradle | `:53-57` | `gradlew.bat --no-daemon :packaging:collectJars :packaging:customJre`. |
| jpackage | `:64-83` | `jpackage --type app-image --name Audiveris --app-version %APPVER% --vendor audiveris.org --description "Optical Music Recognition" --input packaging\build\jars --main-jar audiveris.jar --main-class Audiveris --runtime-image packaging\build\custom-jre --icon app\res\icon-256.ico --win-console --dest packaging\build\image` + the **same 8 `--java-options`** as `packaging\build.gradle:207-214` (minus the macOS-only one). `--win-console` = console launcher so stdout/stderr work for CLI/`-batch`. |
| Verify | `:88-91` | `Audiveris.exe` must exist in `packaging\build\image\Audiveris`. |
| Stage | `:94-105` | removes + recreates `dist\Audiveris` (fails with "is Audiveris still running?" if locked), `xcopy /E /I /Q /Y`. |

Result: `dist\Audiveris\Audiveris.exe` (+ `runtime\` bundled JRE + `app\` jars). `dist\*` and `*.exe` are in `.gitignore` (`:32`, `:22`) so the staged app-image is never committed. 🔗 The Reprise-side integration (pointing Reprise's Preferences at this exe) is outside this repo; an **installer/MSI for the fork is explicitly deferred** — when it is done, either install WiX and use `:packaging:jpackage -PinstallerType=MSI`, or extend `+Build+.bat` with `--type msi`.
⚠️ Option drift risk: the `.bat` **duplicates** the `jpackage` options by hand; if upstream edits `javaOptions` (`packaging\build.gradle:207-214`) or `mainJar`/icon, the `.bat` will silently diverge — the `+Update (from upstream)+.bat` build-verify will still pass because it only checks `Audiveris.exe` exists.

## 3. Publishing channels (documented in `packaging\README.md`)

| Channel | Mechanism | Trigger / secret |
|---|---|---|
| **GitHub Release** | `draft-release.yml` job `global-upload` → `softprops/action-gh-release@v3` (`draft: true`, `prerelease: true`, `generate_release_notes`, `:194-204`); human then edits/tags/publishes (`packaging\README.md:88-107`). | manual `workflow_dispatch` |
| **winget** | `publish-winget.yml`: downloads `wingetcreate.exe`, reads `releases/latest` of `Audiveris/audiveris`, picks the **first `.msi` asset**, `wingetcreate update audiveris.org.Audiveris --submit … --token WINGET_PAT` → PR to `microsoft/winget-pkgs` (`:19-41`). | `release: published` + manual; secret `WINGET_PAT` |
| **Scoop (Extras bucket)** | After the first manifest exists, **Scoop's own `autoupdate`** keeps it current (`packaging\README.md:131-143`). `build-scoop.yml` builds the **first** manifest `audiveris.json` (version, `extract_dir: Audiveris`, `bin: Audiveris.exe`, `checkver.github`, `autoupdate…windowsConsole-x86_64.msi`) from the latest release's **`Console` MSI** + its `digest` (`:13-67`) and uploads it as artifact `scoop-manifest.zip`; a human PRs it to `ScoopInstaller/Extras`. | `release: published` + manual |
| **Flathub** | `flatpak.yml` job `flathub-pr` pushes generated files to a branch of `flathub/org.audiveris.audiveris` and opens a PR (`:83-159`). | `release`/`pull_request`/manual; secret `FLATHUB_TOKEN` (+ optional `BASE_BRANCH`) |

PAT creation recipe (classic token, scopes `repo`+`workflow`, stored as repo secret) is in `packaging\README.md:201-231`. ⚠️ README says "`FLATPAK_PAT` (or perhaps `FLATHUB_TOKEN` ?)" (`:205`) — the workflow actually uses **`FLATHUB_TOKEN`** (`flatpak.yml:88`).

## 4. `.github\workflows\*` — all 9

| Workflow (`name:`) | Trigger | Runner | What it does (key lines) |
|---|---|---|---|
| `build-and-test.yml` ("Build & Test Audiveris") | **every `push`** + `workflow_dispatch` (input `regression`: `no_test` (default) / `test` / `test_update`, `:4-16`) | ubuntu-latest | Checkout `@v7` → read `gradle.properties` → `setup-java@v5` zulu `theMinJavaVersion` → set `TESSDATA_TAG` → **cache** `TESSDATA_PREFIX` (`~/.config/AudiverisLtd/audiveris/tessdata`) keyed `os-tessdata-<tag>-eng` → `.github\install-tessdata.sh eng` on cache miss → `setup-gradle@v6` → `./gradlew build -x test` → if `test_update`: `AUDIVERIS_UPDATE_BASELINE=true` into `$GITHUB_ENV` (`:72-75`) → `./gradlew test -Pregression=${{ inputs.regression }}` (`:77-78`) → on failure upload `app/build/reports/tests`, `app/build/test-results`, `/tmp/xml-export-*/` (`:80-89`). `permissions: contents: read`. Details → `testing-and-regression.md` §4. |
| `draft-release.yml` ("Draft release") | `workflow_dispatch` | matrix + ubuntu | 4 jobs: **`build-installer`** matrix (`ubuntu-latest`, `ubuntu-22.04` [issue #805 `libasound2t64`], `macos-latest` [arm64], `macos-15-intel` [x64], `windows-latest` option `""`, `windows-latest` option `Console`, `:18-27`) runs `./gradlew --info jpackage -Poption=<opt>` and uploads `packaging/build/dist/*` as `installer-<os><option>`; **`build-handbook-pdf`** (installs **PrinceXML 16-1** `.deb`, `./gradlew :docs:handbookPdf`); **`build-schema-doc`** (installs `xsltproc`, `:schemas:genSchemaDoc`); **`global-upload`** (needs all three) downloads 8 artifacts into `./artifacts` and drafts the release. `permissions: contents: write`; env `FORCE_JAVASCRIPT_ACTIONS_TO_NODE24`. |
| `build-schema-doc.yml` | `workflow_dispatch` | ubuntu-latest | Standalone copy of the `build-schema-doc` job: `./gradlew --info :schemas:genSchemaDoc` → artifact `schema-doc` (`schemas/build/distributions/*`). `contents: write`. |
| `handbook-pdf.yml` ("Build handbook PDF") | `workflow_dispatch` | ubuntu-latest | Standalone copy of the PDF job (`:docs:handbookPdf`); ⚠️ its `upload-artifact` step has **no `name:`** (`:29-34`) → default artifact name `artifact`. |
| `build-scoop.yml` ("Build scoop manifest") | `release: published` + manual | windows-latest | PowerShell builds `audiveris.json` from `releases/latest` (§3); needs `jq` on the runner (`:64`). |
| `publish-winget.yml` ("Publish on Windows repository") | `release: published` + manual | windows-latest | `wingetcreate` submission (§3). Perms `actions/contents/pull-requests: write`. |
| `flatpak.yml` ("Build flatpak package") | `pull_request`, `release`, `workflow_dispatch` | ubuntu-latest + container | Job **`java-dependencies`** → `./gradlew --info -P flathubDir=flathub initFlathub` → artifact `flathub-content` (`flathub/`). Job **`flatpak`** (container `ghcr.io/flathub-infra/flatpak-github-actions:gnome-48`, `--privileged`; matrix **x86_64 on ubuntu-24.04**, **aarch64 on ubuntu-24.04-arm**, `fail-fast: false`) runs `sed` to swap the manifest repo URL to `${{ github.repository }}` (`:70-72`) then `flatpak-builder@v6` building a `.flatpak` bundle. Job **`flathub-pr`** pushes + opens the Flathub PR **only if `FLATHUB_TOKEN` is set** (`:99`). |
| `purge-auto.yml` ("Periodic purge of workflow runs") | cron `0 0 1 * *` (monthly) + manual | ubuntu-latest | `Mattraks/delete-workflow-runs@v2`, `retain_days: 30`, `keep_minimum_runs: 6`. |
| `purge-manual.yml` ("Manual purge of workflow runs") | `workflow_dispatch` | ubuntu-latest | Same action with inputs `days` (30), `minimum_runs` (6), workflow-name pattern, state filter, conclusion filter (incl. a synthetic "Unsuccessful:" option mapped via `startsWith` to `action_required,cancelled,failure,skipped`, `:60-65`), `dry_run`. |

`.github\install-tessdata.sh` (41 lines): `sh`, requires **exactly one** language arg, `TESSDATA_PREFIX` and `TESSDATA_TAG` env, then `wget` of `https://github.com/tesseract-ocr/tessdata/raw/${TESSDATA_TAG}/<lang>.traineddata` into `$TESSDATA_PREFIX`. Also `.github\ISSUE_TEMPLATE\bug_report.md` (asks for the **Help | About** dialog content, OS, version, source-vs-installer). There is **no** PR template, CODEOWNERS or dependabot config.

⭐ Action majors in use (2026-12): `actions/checkout@v7`, `setup-java@v5`, `cache@v6`, `upload-artifact@v7`, `download-artifact@v8`, `gradle/actions/setup-gradle@v6`, `softprops/action-gh-release@v3`, `flatpak-builder@v6`. JDK distribution is **Zulu** everywhere.

## 5. `flatpak\` — Linux package + Flathub

Files: `flatpak\build.gradle`, `flatpak\README.md`, `flatpak\dev\org.audiveris.audiveris.template.yml`, `flatpak\res\org.audiveris.audiveris.{desktop,metainfo.xml}`. (Legacy: `dev\flatpak\{README.md,create-flatpak-dependencies.py}` — see gotchas.)

- **`genDependencies`** (`flatpak\build.gradle:46-61`): depends on `:app:classes` + **`:app:flatpakGradleGenerator`** (plugin `io.github.jwharm.flatpak-gradle-generator 1.8.0`, `app\build.gradle:16,566-575`) which writes `app\build\dependencies.json`; copies it into `flathubDir`. The `sharedConfiguration` artifact (`app\build.gradle:577-585`) is how `flatpak` consumes `app`'s file.
- **`genManifest`** (`:71-93`): expands `dev\org.audiveris.audiveris.template.yml` with `OPEN_JDK=openjdk<theMinJavaVersion>`, `GRADLE_URL/NAME/SHA256` (from `gradle\wrapper\gradle-wrapper.properties`), `COMMIT` (= `app.ext.commit`, i.e. `git log -n1 --pretty=%H -- :^../flatpak/flathub`, `app\build.gradle:396-407`); renames `*.template.yml` → `*.yml`.
- **`initFlathub`** (`:96-108`): `dependsOn genDependencies, genManifest`; copies `res\*` into `flathubDir`.
- **`buildFlatpak`** (Exec, `:111-129`): `onlyIf` host is Linux; runs `flatpak-builder --force-clean build org.audiveris.audiveris.yml` with **`workingDir 'flathub'`** (i.e. `flatpak\flathub`).
- **Template** (`flatpak\dev\...template.yml`): runtime `org.freedesktop.Platform` `25.08`; sdk-extension `${OPEN_JDK}`; command `Audiveris`; `finish-args`: network, ipc, x11, `xdg-documents`, `xdg-pictures`, `--persist=~/.audiveris`, `JAVA_HOME=/app/jre`, `MALLOC_CHECK_=0` (`:23-36`). Build module runs the wrapper **offline**: `./gradlew -PisFlatpak=true --offline distTar` (`:67`), then untars the distribution to `/app`. Sources: the repo at `${COMMIT}`, the Gradle zip, **Bravura.otf** (v1.480, sha256 pinned) and **JazzPerc.ttf** into `app/res` (`:84-95`), `.desktop`, `.metainfo.xml`, `dependencies.json`. ⚠️ Comment `:84-85`: the font URLs/hashes must be **kept in step with `downloadBravura` / `downloadJazzPerc`** in `app\build.gradle` (`:329-350`) — manual sync.
- `-PisFlatpak=true` flips `app\build.gradle:73-78` to an **offline-only repository** (`../dependencies`, marked `TODO: check this!`) and `settings.gradle:35-36` to skip docs/packaging/schemas.
- Flathub PR content: `org.audiveris.audiveris.yml` + `.metainfo.xml` + `.desktop` + `dependencies.json` (`flatpak\README.md:29-38`).
- Per-release flatpak edits (`flatpak\README.md:65-71`): `app\build.gradle` version/tag, `theMinJavaVersion`, wrapper properties (if the JDK needs a newer Gradle: both `distributionUrl` **and** `distributionSha256Sum`), and the release notes in `flatpak\res\org.audiveris.audiveris.metainfo.xml`. The **tag must point at the right commit** (move with `git tag -d` / re-tag / `git push --force origin <tag>`, `:72-89`).
- Tesseract languages: **none bundled** in the installers (`packaging\README.md:36-37`); flatpak language handling is not defined in the files read (UNCLEAR).

## 6. `schemas\` — XSD + HTML doc of `.omr` XML

`schemas\build.gradle` (header comment `:6-90` = full task order). Purpose: generate the 3 XSDs (Book → `schema1.xsd`, Sheet → `schema2.xsd`, PlayList → `schema3.xsd`, `:285-288`) and HTML docs for `book.xml` / `sheet#N.xml` / `PlayList.xml`. Main task **`genSchemaDoc`** (`:127-137`, group Documentation).

Pipeline (each `.each { map }` loop at `:288-401` stamps out per-class tasks):
1. `createFolders` (`:139-160`) → `build\{plain,annotated,output,output\doc-files}`.
2. `genPlainSchema<Cls>` (JavaExec, `:294-306`): **`org.audiveris.omr.misc.SchemaGeneration`** (in `app`) on the app runtime classpath writes plain JAXB schemas (no JavaDoc). → `genPlainSchemas`.
3. `injectJavadoc` (JavaExec, `:232-243`): `org.audiveris.schema.SchemaAnnotator` (`schemas\src\main\java\org\audiveris\schema\`: `SchemaAnnotator`, `MyXsdAnnotationProcessor`, `MyXsdGeneratorHelper`, `MyJavaDocExtractor`, `MyDomHelper`, `XsltTransformer`) calls **`jaxb2-maven-plugin 3.3.0` as a plain library** to merge JavaDoc from `app\src\main\java\org\audiveris\omr` into the plain XSDs (`:5-6` of the header: the maven plugin "could not be made to work" directly). A `debug` JavaExec twin exists (`:246-255`).
4. `completeSchema<Cls>` (`:311-360`): prepends `schemas\dev\headers\schemaHeaderFor<Cls>.xsd` at the first line containing `element`, records `src="doc-files/…"` image names → `build\output\<Cls>.xsd`.
5. `checkIndexFile`/`copyIndexFile`/`copyImages` (`:177-230`): `dev\index.html` → output; **only PNGs actually linked** from index/headers/XSDs are copied (flattened) from `app\src\main\java` + `schemas\dev` into `build\output\doc-files` (this is why `app` source trees contain `doc-files` PNGs).
6. `checkXsltProc` + `GenHtml<Cls>` (Exec, `:257-398`): **`xsltproc`** with `xs3p.xsl` and `--stringparam title/printNSPrefixes/xmlDocWidth(50)/useTypeShortcut/useMarkdown`; Windows wraps in `cmd /c`. **If `xsltproc` is absent the build still succeeds but emits no HTML** (`:272-277`); ⚠️ in that case `commandLine(args)` is given an *empty/only-`cmd /c`* list on Windows (`args` has no `xsltproc` entry) — see gotchas.
7. `genArchive` (Zip, `:404-415`) → `build\distributions\Audiveris_Schemas_Doc-<version>.zip`.

Local use: `gradlew clean genSchemaDoc` (`schemas\README.md:67-87`); Windows `xsltproc` from zlatkovic.com (3 binaries on `Path`), Linux `apt install xsltproc`. Deps (`:108-116`): `args4j 2.33`, `jaxb-api 2.3.1`, `maven-plugin-api 3.9.11`, `maven-plugin-annotations 3.5.1`, `jaxb2-maven-plugin 3.3.0`.

## 7. `docs\` — Jekyll handbook + PDF

- `docs\` = a **Just the Docs** Jekyll site (`docs\README.md:88`), `_pages\{tutorials,guides,reference,explanation}` (the four Diátaxis-style parts, `README.md:56-63`), images under `_pages\assets\images` (~700 files), `_config.yml`, `404.html`, `Gemfile`.
- **Web deploy** is **GitHub Pages** via the standard `pages-build-deployment` workflow, triggered by pushes to `docs\` on **`master`** (`README.md:122-127`); locally `cd docs; bundle exec jekyll serve --incremental` → `http://localhost:4000/audiveris/`.
- **PDF**: `docs\build.gradle` registers `handbookPdf` (`:21-27`) and `handbookPdfLocalhost` (`:29-35`) as Exec of **`sh ./pdf/pdf-build.sh [localhost]`** (cwd `docs\`), each `dependsOn deletePdf`. The script (`docs\pdf\pdf-build.sh:32-94`) `curl`s the **published** site (`https://audiveris.github.io`, or `localhost:4000`), `grep -P`s the first `<nav>`, builds a `catalog.txt` URL list, prepends `pdf\pdf-nav-style.css`, and runs **`prince --no-warn-css --page-size=legal --input-list=catalog.txt -o build/pdf/Audiveris_Handbook.pdf`**. Needs `curl grep head perl sed tail` + **PrinceXML** (free for non-commercial) + `sh` — i.e. Linux/WSL/Cygwin, **not native Windows**.
- ⚠️ The PDF is built from the **live published site**, not from the local `docs\` tree (unless `handbookPdfLocalhost`) → the PDF can lag the checked-in Markdown.

## Cross-subsystem dependencies

- `build-gradle-and-dependencies.md` — `app\build.gradle` (dependency set, `flatpakGradleGenerator`, `downloadBravura/JazzPerc`, `tasks.test`/regression flag), `settings.gradle`, `audiveris-commons.gradle`, `gradle.properties`.
- `testing-and-regression.md` — the `build-and-test.yml` regression input and `AUDIVERIS_UPDATE_BASELINE`.
- `persistence-omr-format.md` — what `schemas\` documents (`Book`/`Sheet`/`PlayList` JAXB roots, `SchemaGeneration`).
- `app-startup-cli-and-config.md` — `WellKnowns`, the `AudiverisLtd\audiveris` user folder (the CI tessdata cache path) and `applicationDefaultJvmArgs` mirrored in `javaOptions`.
- `text-ocr-tesseract.md` — `theTessdataTag`, `TESSDATA_PREFIX`, bytedeco prebuilt Tesseract/Leptonica JNI (bundled in the jars → in the app-image).
- `contributing-and-conventions.md` — the fork's two-branch model; `+Update (from upstream)+.bat` calls `+Build+.bat` as its build-verify step (§7 there).

## Non-obvious gotchas

- ⭐ **`:packaging:jpackage` cannot make an app-image** (Windows: DEFAULT/EXE/MSI only; MSI default; WiX required). The fork uses `+Build+.bat` (§2). Don't "fix" it by passing `-PinstallerType=APP_IMAGE` — the Windows block throws `Illegal installerType for Windows` (`packaging\build.gradle:251-253`).
- ⛔ `collectJars`/`customJre` are `onlyIf` **folder-absent** (`:79-81`, `:93-95`): re-running gradle after a source change reuses **stale jars** and a stale JRE. `+Build+.bat` deletes both first (`:47-49`); a manual `gradlew :packaging:jpackage` needs `:packaging:clean` first.
- ⛔ `+Build+.bat` reads the version with `findstr /b /c:"project.version"` (`:39`) — an upstream reformat of `audiveris-commons.gradle:21` makes the build abort with "Could not determine project.version".
- ⛔ **Duplicated JVM options in three places** (`app\build.gradle` `applicationDefaultJvmArgs`, `packaging\build.gradle:207-214`, `+Build+.bat:76-83`) plus the test default list (`XmlExportRegressionTest.java:130-135`). `-Xmx8G` in the package vs the user's RAM is a real knob (an 8 GB heap request on a small machine).
- ⛔ **`flatpak\build.gradle` flathub-dir inconsistency:** `flathubDir` defaults to `../org.audiveris.audiveris` relative to the **repo root** (`gradle.properties:31`, `flatpak\build.gradle:22-23`); CI overrides it to `flathub` at repo root (`flatpak.yml:38`); but `buildFlatpak` hard-codes `workingDir 'flathub'` = `flatpak\flathub` (`:122`), and `flatpak\README.md:18-27` + `project-structure.md:74` describe `flatpak\flathub` as a **git submodule** — while `.gitmodules` is **empty (0 bytes)** and no `flatpak\flathub` exists. So `buildFlatpak` locally only works if you point `-PflathubDir=flatpak/flathub` yourself.
- ⛔ **Stale legacy flatpak docs/scripts:** `dev\flatpak\README.md` (describes `dev/flathub`, `dependencies.yml`, `mkgradlerepo.sh`, `languages.sh`, `lang_sources.yml`, tag `5.4-alpha`) and `dev\flatpak\create-flatpak-dependencies.py` predate the Gradle-driven `flatpak\` project (`flatpak\README.md:8-13` says so). The referenced `languages.sh` / `mkgradlerepo.sh` are not in `dev\flatpak\`. Treat as historical.
- ⚠️ `packaging\README.md:74-80` runner table (`macos-13`, `windows-latest 10`, ubuntu 24.04) is **stale** vs `draft-release.yml:20-27` (`macos-15-intel`, `ubuntu-22.04` kept for issue #805, two Windows variants incl. `Console`).- ⚠️ `docs\README.md:151-153` says `pdf-build.sh` takes a mandatory "Audiveris version number" argument — the script's only argument is the optional `localhost` (`pdf-build.sh:32`). Doc is wrong.
- ⚠️ **`Console` MSI is what Scoop wants** (`build-scoop.yml:23-25`, autoupdate URL `…-windowsConsole-x86_64.msi`); the non-console Windows MSI (`option: ""`) is the **first `.msi` asset** winget picks (`publish-winget.yml:35`, ordering of assets undefined) — verify which one winget got when debugging.
- ⚠️ `build-scoop.yml` is documented as "run manually" (`packaging\README.md:147`) but also fires on **every `release: published`** (`:3-6`) — harmless (it only uploads an artifact).
- ⚠️ `.gitignore:91` lists `gradle.properties` ("temporary fix") although the file **is tracked** — tracked files are unaffected, but a brand-new clone-then-`git add -A` edit of it relies on being already tracked. Also line 1 `syntax: glob` is a Mercurial leftover (ignored by git).
- ⚠️ `windows-latest` runner must have WiX for the MSI step in `draft-release.yml`; the workflow installs nothing for it (relies on the runner image).
- ⚠️ Java: `setup-java` uses **Zulu 25** in CI; the fork build uses a local **JDK 25** found under `C:\Dev\+JDK25+` (`+Build+.bat:13-24`; vendor not stated in the repo). The packaged app's runtime = whatever JDK ran `jlink` (`customJre`), so **building with a different JDK vendor changes the bundled runtime**.

## UNCLEAR — needs verification

- Whether `schemas` `GenHtml<Cls>` on Windows with **no** `xsltproc` really throws: with `xsltprocFound=='no'` the `args` list is just `["cmd","/c"]` (`schemas\build.gradle:376-396`) and `commandLine(args)` is still executed — likely a failing `cmd /c` with no command (behavior unverified).
- Whether `docs\_config.yml` currently matches `gradle.properties` / `audiveris-commons.gradle` (`audiveris_functional_version` vs `5.12.0`; `master_java_version` vs `25`) — `_config.yml` not read.
- The actual **Flathub** repo state and whether `.gitmodules` being empty is intentional upstream or an artifact of how this clone was made (`git log -- .gitmodules` not run).
- Exact asset ordering `publish-winget.yml:35` relies on for "first `.msi`".
- Whether WiX is preinstalled on `windows-latest` at the moment (affects `draft-release.yml` Windows jobs) and whether `ubuntu-22.04`/`macos-15-intel` labels remain available.
- Whether GitHub Pages for `docs\` is enabled on the **fork** (`Amadeus-/audiveris`); no evidence either way.
- Fork-side: whether `FORCE_JAVASCRIPT_ACTIONS_TO_NODE24` (`draft-release.yml:11`) has any effect on the pinned action majors.
- The decision (deferred by the fork owner) on how the fork will be installer-packaged later (MSI via WiX vs app-image zip).

---
*Authoring basis: `packaging\build.gradle`, `packaging\README.md`, `packaging\dev\omr.properties` (listed), `flatpak\{build.gradle,README.md,dev\*.template.yml,res\*}`, `dev\flatpak\{README.md,create-flatpak-dependencies.py}`, `schemas\{build.gradle,README.md}`, `docs\{build.gradle,README.md,pdf\pdf-build.sh}`, `settings.gradle`, `gradle.properties`, `buildSrc\...\audiveris-commons.gradle`, `app\build.gradle` (flatpak/test/getCommit excerpts), all 9 `.github\workflows\*.yml`, `.github\install-tessdata.sh`, `.gitignore`, `+Build+.bat`, `+Update (from upstream)+.bat`, `project-structure.md`, `git log`/`git branch -vv` at HEAD `5159b6414`. **Live source wins over this Guide.***
