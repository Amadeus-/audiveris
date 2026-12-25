# Audiveris — Contributing & Conventions

> **What this file is.** Scope: (a) the **code conventions actually used** in the Audiveris Java source (file header, banners, `//~` section markers, brace/indent style, import order, member ordering, line width, formatter config), (b) the **upstream contribution process** as far as it is visible in the repo (PR flow, branches, commit-subject habits, no CLA/AI-policy file), (c) the **i18n / Weblate translation flow** (`app\internationalization.md`, per-package `.properties` bundles, `checkTranslations`), and (d) ⭐ **OUR FORK WORKFLOW** — the two-branch model (`development` pristine mirror + `reprise` work branch), the `+Update (from upstream)+.bat` update flow, and the commit/push rules. Fork section modelled on Reprise's `contributing-and-conventions.md` §6. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified for everything cited with `path:line` (both fork `.bat`s read in full, `internationalization.md`/`README.md`/`project-structure.md` read in full, git config + log checked); the external GitHub **wiki** (Git-Workflow, contributing details) was **not fetched** (`## UNCLEAR`). Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites are relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.git\`, `.gradle\`, `app\dev\icons`.

## 0. 60-second orientation

- **Remotes:** `origin` = `https://github.com/Amadeus-/audiveris` (the fork), `upstream` = `https://github.com/Audiveris/audiveris` (`git remote -v`). Local repo identity: `user.name=Amadeus-`, `user.email=2244392+Amadeus-@users.noreply.github.com` (`.git\config`).
- **Fork branches:** `development` = **pristine** mirror of `upstream/development` (never a fork commit); **`reprise`** = our work branch = `development` + our commits (currently **exactly 1** commit ahead, `5159b6414` "Add fork setup scripts", 0 behind `upstream/development` `626e71549`; `git rev-list --count`). A local `master` (tracking `origin/master`, upstream release branch mirror) also exists; `origin/HEAD → origin/master`.
- **Upstream model** (`README.md:98-104`): `master` = releases only; **`development`** = where all work happens; upstream merges `development → master` at release. PRs target **`development`**.
- **Upstream has NO** `CONTRIBUTING.md`, `AI_POLICY.md`, `CODE_OF_CONDUCT.md` or PR template in the repo (root `*.md` = `README.md`, `project-structure.md` only). Process lives on the external wiki: <https://github.com/Audiveris/audiveris/wiki/Git-Workflow> (`README.md:120`) and the wiki article set (`:111`).
- **Style is upstream's own, not ours:** K&R **control-flow** braces, Allman-style **class/method** braces, 4-space indent, **100-column** lines, member ordering by section. This **conflicts with the owner's global Allman-everywhere / 180-col style** — see §1.6 for the rule.
- **Fork update:** double-click `+Update (from upstream)+.bat` (§7). **Fork build:** `+Build+.bat` (see `packaging-ci-and-release.md` §2).

## 1. Code style (as observed in the source; no formatter is run in CI)

### 1.1 File header (every `.java`)

```
//------------------------------------------------------------------------------------------------//
//                                                                                                //
//                                        L o a d S t e p                                         //
//                                                                                                //
//------------------------------------------------------------------------------------------------//
// <editor-fold defaultstate="collapsed" desc="hdr">
//
//  Copyright © Audiveris 2026. All rights reserved.
//
//  This program is free software: you can redistribute it and/or modify it under the terms of the
//  GNU Affero General Public License as published by the Free Software Foundation, either version
//  3 of the License, or (at your option) any later version.
//  ...
//------------------------------------------------------------------------------------------------//
// </editor-fold>
package org.audiveris.omr.step;
```
(`omr\step\LoadStep.java:1-22`; identical in tests, e.g. `XmlExportRegressionTest.java:1-22`). Licence = **AGPL-3.0-or-later** (header text; Scoop manifest says `AGPL-3.0-or-later`, `build-scoop.yml:40`). Banner width = 100 chars; the class name is **letter-spaced** (`L o a d S t e p`) and centred. Build scripts use the same banner with a `: path / name :` title (`packaging\build.gradle:1-5`). ⭐ A **new file** needs the full header with the **current year** in the copyright line.

### 1.2 Section markers and method banners

- Class body is divided by `//~ <Section> ---…` lines padded with `-` to col 100 (`LoadStep.java:46,54,63,103`). Sections seen: `//~ Static fields/initializers`, `//~ Instance fields`, `//~ Constructors`, `//~ Methods`, `//~ Static Methods` (`omr\sheet\Book.java:136,150,319,344,2813`), `//~ Inner classes` (`Book.java:3085`; `LoadStep` spells **`Inner Classes`** — capitalization is not uniform, don't "fix" it).
- **Every method** (and inner class) gets a centred 3-line banner:
  ```
      //------//
      // doit //
      //------//
  ```
  (`LoadStep.java:65-67,94-96,105-107`). Tests use a variant `//~ Tests ////…` / `//~ Private methods ////…` (`XmlExportRegressionTest.java:206,414`) and the same method banners.
- Typical class layout: static fields (`constants` first, then `logger = LoggerFactory.getLogger(X.class)`, then `ct = new Translator()`), instance fields, constructors (Javadoc "Creates a new X object."), methods, static methods, inner classes (including the per-class `private static class Constants extends ConstantSet` holding `Constant.Integer/Double/Boolean/String/Ratio…` — **this is how every tunable is declared**, see `constants-and-params.md`). Class Javadoc: `Class <code>X</code> …`, `@author <name>`.

### 1.3 Braces, indentation, wrapping

- **Indent 4 spaces, no tabs** (`gradle.properties:18-19` `overrideTabSizeValue=4`; jalopy `indentation.sizes.general=4`, `tabs.enable=false`, `dev\jalopy\java-convention.xml:278,286`).
- **Class and method/constructor braces on their own line**; `extends`/`implements`/`throws` on their own continuation line, indented **8** for `extends`, **4** for `throws` (`LoadStep.java:43-45,68-71`; jalopy `extends=4`, `throws=4` relative to the declaration).
- **Control-flow braces K&R** — `if (…) {`, `} else {`, `for (…) {`, `} catch (X ex) {` (`LoadStep.java:75-77,82`). ⚠️ This is the opposite of the owner's global Allman rule.
- **Space before `(` in declarations** (`doit (Sheet sheet)`, `deleteTree (Path root)`) but **not in calls** (`stub.loadGrayImage()`) — upstream habit; keep it when editing existing files.
- **Line width 100** (`jalopy lineLength 100`, `java-convention.xml:409`; commit `09ff5e489` 2014-02-20 "All Java source files widened from 80 to 100 columns"). Long argument lists wrap with a trailing `//` to force the wrap (`new Constant.Integer( //` … `LoadStep.java:111-114`), and `.stream() //`-style chains (`XmlExportRegressionTest.java:571-574`).
- Locals are often `final`; numeric literals use `_` separators (`20_000_000`).
- **Imports**, blank-line-separated groups, in order: `org.audiveris.*`, other third-party (`org.slf4j`, `org.junit`, `org.kohsuke.args4j`, `org.jdesktop.*`), then `java.*`, then `javax.*` (`LoadStep.java:24-36`; jalopy grouping `omr:2|*:0|java:1|javax:1`, `:254`). Test files put `import static org.junit.Assert.*` between third-party imports (`XmlExportRegressionTest.java:26-33`).
- **Members are sorted alphabetically** within a section (jalopy `sorting.declaration.method=true`, `:310`; visible in `XmlExportRegressionTest`'s private methods `deleteTree, prepareOcrData, diffOf, findAppFolder, …` — mostly alphabetical, not strictly). Order key: `static|enum|field|initializer|constructor|method|interface|class|annotation` (`:312`).
- Source encoding **UTF-8** (`options.encoding='UTF-8'` in every Gradle module; author names like `Hervé` appear in headers and Javadoc). **Do not** introduce BOMs in `.properties` (the `CheckTranslations` tool flags a BOM as an error).
- **Line endings:** repo stores **LF** (commit `31b416eff` "Normalize all the line endings"); on this Windows clone `core.autocrlf=true`, so `git ls-files --eol` shows `i/lf w/crlf` for Java files. ⚠️ The two **fork `.bat`s are `i/lf w/lf`** (LF working copy) — see gotchas.

### 1.4 Formatter tooling (not enforced)

| Piece | Where | Reality |
|---|---|---|
| Jalopy config | `dev\jalopy\java-convention.xml` | Style "Sun" `<name>Sun</name>` (`:7-10`); `inspector.enable=false` (`:13`); header-by-`author` key; import grouping; member sorting; `tabs.enable=false`. **Not referenced by any Gradle task or CI** (grep) — historical (touched in `09ff5e489`, `7d99b33b8`). |
| NetBeans External Code Formatter | `gradle.properties:17-28` | `netbeans-formatter` for JAVA/XML/HTML/CSS/JSON/SQL/JS, `overrideTabSizeValue=4`; **the formatter rule file itself is not in the repo** (NetBeans stores it per-user; `nbproject` is git-ignored, `.gitignore:13`). `app\nb-configuration.xml` holds only the NetBeans spell-check word list. |
| CI | — | **No** formatter / checkstyle / spotless job: `build-and-test.yml` only builds + tests. Style drift is caught by reviewers only. |

The IDE of record is **Apache NetBeans** (`.gitignore:13,17-19`; `gradle.properties:12-16` NetBeans props; `*/nb-cache/*`, `.nb-gradle*` ignored). IntelliJ/Eclipse/VS Code/IDEA folders are ignored too (`:79-88`).

### 1.5 Other conventions

- **Logging:** SLF4J `LoggerFactory.getLogger(X.class)` as `logger`; levels used with the i18n policy (§4.3): ERROR/WARN/INFO user-visible and translatable via `Translator ct` (`ct.trans("key", args)`, `LoadStep.java:52,76,86`); DEBUG/TRACE English only.
- **Messages:** keys are dotted lowercase words (`too.large.image`), arguments `{0}`, `{1}` numbered from 0 (`app\internationalization.md:228-241`).
- **Entities:** `name` (Java identifier, persisted) vs `text` (localized, `.text` suffix) vs `tip` (`.toolTipText`) (`internationalization.md:177-224`).
- **Tests:** JUnit 4, banner style identical to main code; see `testing-and-regression.md`.
- **Handbook (`docs\`):** Markdown + Just-the-Docs front-matter; four parts (tutorials/guides/reference/explanation); see `packaging-ci-and-release.md` §7.

### 1.6 Reconciling with the owner's global style (CRITICAL)

The owner's global rules (Allman braces **everywhere**, ~180-col lines, fixed-width `int32_t`-style types for C++, explicit trailing `return;`, no column alignment) are **C/C++-oriented** and **do not match Audiveris Java**. Rules for this repo:

1. **Edits to existing upstream files** (anything under `app\src\...` that upstream also owns): **match the surrounding file** (K&R control flow, 100 cols, banners, section markers, alphabetical member order). A reformat creates **whole-file diffs that conflict on every `+Update`** — this is the single biggest long-term cost.
2. **New fork-only files** (e.g. a new `omr\…\Reprise*.java`): still follow the file header + banner + section conventions so they blend in; brace style may follow the owner's Allman only if the file is wholly fork-owned and will **never** be proposed upstream — otherwise upstream style. **Ambiguous → flag and ask**, don't pick silently.
3. Never run a bulk formatter over upstream files. Minimal diffs; no whitespace-only changes.
4. Java has no `int32_t`; use plain `int`/`long` as the surrounding code does. The "lowercase fixed-width ints" rule applies to the owner's C/C++ only.
5. Keep **fork-local** helper files (`+Build+.bat`, `+Update…+.bat`, `Guide\`) clearly separated from upstream paths; never include them in a PR to upstream.

## 2. Contributing upstream — what the repo shows

1. **Fork** `Audiveris/audiveris`; branch from **`upstream/development`** (never from `reprise`, which carries fork-only files). Open the PR against **`development`** (`README.md:98-102`).
2. The maintainer (Hervé Bitteur) merges contributor PRs with GitHub **"Merge pull request #NNNN from <user>/<branch>"** merge commits (e.g. `626e71549` #1213, `d7fe48170` #1208, `cfb2bdbeb` #1206, `9a478380e` #1204, `9bdae2487` #1203 — `git log upstream/development`). Contributor branch names are free-form (`i18n-doc-weblate`, `weblate-l10n2`, `fix-braces-placeholders`, `fix/duplicate-flag-attachment`, `tesseract-lstm-option`).
3. **Commit subjects** in the log: short imperative/descriptive sentences, no mandatory issue prefix — `Better detection of staff left abscissa without starting barline`, `Bugfix in tuplets builder`; contributors often prefix a topic: `I18N: …`, `LSTM: …`, `OmrExecutors: …`, `HeadChordInter: …`; Weblate commits use Conventional-Commit style `chore(l10n): update French translation`. Several small commits per PR are normal; no squash policy seen.
4. **CI on PRs:** `build-and-test.yml` runs on every push (builds + unit tests + the regression test), not on `pull_request` specifically; `flatpak.yml` runs on `pull_request`. Contributors are expected to keep **`data\regression\*.xml`** references consistent (`a2a3f17f0` "Update of regression baseline" is the maintainer doing so) — see `testing-and-regression.md`.
5. **No CLA, no AI-assistance policy, no PR template exist in the repo.** Whether the wiki requires either is **not verified** (§UNCLEAR). Defensive default for any upstream-bound PR: human-authored, human-reviewed, no AI trailer unless the wiki/maintainer says otherwise.
6. **Issues:** `.github\ISSUE_TEMPLATE\bug_report.md` asks for a clear description, input image if possible, expected behavior, screenshots and the **Help | About** content (OS, version, source-vs-installer).
7. Release flow (`packaging-ci-and-release.md` §3) is maintainer-only: `master` is touched only for releases; **never target `master`**.

## 3. Versioning knobs (what to bump, where)

| Item | Single location | Mirror that must be hand-edited |
|---|---|---|
| App version `5.12.0` | `buildSrc\src\main\groovy\audiveris-commons.gradle:21` | `docs\_config.yml` `audiveris_functional_version` (reminder `:20`) |
| Min Java `25`, tessdata tag `4.1.0` | `gradle.properties:9-10` | `docs\_config.yml` `master_java_version` (reminder `gradle.properties:8`) |
| Gradle version | `gradle\wrapper\gradle-wrapper.properties` (`distributionUrl` **+** `distributionSha256Sum`) | flatpak manifest is expanded from it automatically |
| JVM runtime options | `app\build.gradle` `applicationDefaultJvmArgs` | `packaging\build.gradle:207-214`, `+Build+.bat:76-83` |

⚠️ **Fork rule:** do **not** bump the version in `reprise` to differentiate it — that line is a guaranteed merge conflict on every upstream release. If a fork-identifying build label is ever wanted, add it in a fork-only file instead.

## 4. i18n / translations (Weblate)

Source: `app\internationalization.md` (read in full). Summary of the mechanics and the rules a code change must respect:

### 4.1 Where strings live

- **Interactive (Swing) mode:** BSAF `ResourceMap` — `Application.getInstance().getContext().getResourceMap(X.class)` reads `…/<pkg>/resources/X.properties` (+ `X_fr.properties`, `X_ro.properties`, …), key suffixes `.text` / `.toolTipText` (components, injected via `resources.injectComponents(component)`) and `.Action.text` / `.Action.shortDescription` (`@Action` methods). 
- **Batch mode (no BSAF):** `ResourceBundle` via `ResourceUtil.getBundle(X.class)` (looks into the sibling `resources` sub-folder) — e.g. `Shape.properties` `DAL_SEGNO.text`, `.toolTipText`.
- **Locale** is the persisted constant `Main.Constants.locale` (default `"en"`), read by `Main.readLocale()` **before** any bundle is allocated (init order `Main` → `WellKnowns.ensureLoaded()` → `LogUtil.initialize()` → `readLocale()`, `internationalization.md:257-269`); early log lines are replayed as "deferred messages" once the locale is known (`:293-296`).
- Scope of translation (`:28-45`): GUI menus/boards/dialogs/ERROR-WARN-INFO messages; **CLI keywords stay English**; DEBUG/TRACE and VIP-triggered INFO stay English.
- Languages as of Dec 2026 (`:313-323`): **de, en, fi, fr, ro, zh, zh_TW**; ~147 `Bundle` + 33 `ResourceMap` classes, ~72 components, ~2123 keys (marked TO BE VERIFIED).

### 4.2 Weblate rules (`:330-405`)

- Host: <https://hosted.weblate.org/projects/audiveris/>; reads/writes the repo's `.properties` (branch **`development`**, Java properties, UTF-8); **one component per bundle** (`GlobalMessages`, `EditorMenu`, `OmrGui`, …) + `args4j-messages` + a `glossary`; **English is the source**.
- **Keys and English values are edited ONLY in the Git repo; other-language values ONLY in Weblate — never directly in Git** (`:343-351`). No exceptions, not even a mechanical `{1}` addition (admin does a bulk replace).
- Developers: edit English `.properties` → push → webhook `https://hosted.weblate.org/hooks/github/` → new keys appear untranslated. Changed English value ⇒ other languages flagged "needs editing". **Removed** key disappears from translations; **renamed** key = new untranslated key.
- Back to Git: ~24 h after the last edit Weblate pushes to a branch of **a fork** (not `Audiveris`), an admin opens a PR to `development`, merged like any PR (e.g. #1208 "chore(l10n)…"). Weblate **rewrites aligned `key   = value` to `key=value`** → huge diffs; use `git diff -w`. Weblate **merges** `development` (no rebase).
- Translator pitfalls: keep `{0}`/`%s` placeholders; plain apostrophe `'` everywhere **except `args4j-messages` where it must be `''`** (passed to `MessageFormat`); non-translatable strings (icons, shortcuts, URLs, identifiers) are read-only in Weblate.

### 4.3 `checkTranslations` tool

`omr\misc\CheckTranslations.java` — read-only, JDK-only, runnable directly: `java app/src/main/java/org/audiveris/omr/misc/CheckTranslations.java [options] [folder]` or Gradle `gradlew checkTranslations -PcmdLineArgs="--locales=fr,zh --details"` (`app\build.gradle:610-618`). Options: `--locales=`, `--details`, `--markdown=report.md`, `--strict` (exit 1 on any **error**). Reports coverage (ignoring icons/shortcuts/URLs/`${…}` refs), missing/obsolete keys, **errors** (invalid `MessageFormat`, differing `{n}`/`%s`, BOM, invalid UTF-8, translation without English file) and **warnings** (differing `${…}`/HTML tags, several mnemonics, duplicated keys, mistyped `{0]`). Last upstream commit touching it: `c8b67e667` "I18N: fixes according to CheckTranslations findings". ⭐ **Run it after adding/renaming any message key** before committing.

### 4.4 Fork + i18n

Never hand-edit non-English `.properties` values in `reprise` (Weblate will later overwrite/conflict). A fork-only **new key** goes into the English file only; translations of it would have to come via Weblate (not applicable to the fork) — missing translations fall back to the parent bundle (`internationalization.md:75`).

## 5. Docs conventions

- Handbook lives in `docs\_pages\…` (Markdown, Just the Docs); developer docs are `README.md` per sub-project + `project-structure.md` + `app\internationalization.md`. `project-structure.md:81-131` is the authoritative "where does variable X live" table.
- A change that affects user-visible behavior should update the matching handbook page and, for releases, `docs\_pages\reference\updates.md` (release-notes page with per-contributor credits, e.g. `:51-61`).
- `docs\` pushed to `master` auto-deploys to GitHub Pages (`docs\README.md:122-127`) — **never push docs-only changes expecting a deploy from `reprise`.**

## 6. Developer docs map (what to read first)

`README.md` (overview, branches), `project-structure.md` (sub-projects + variables), `app\README.md` (app tree, variable table `:86-114`), `app\internationalization.md`, `packaging\README.md`, `flatpak\README.md`, `schemas\README.md`, `docs\README.md`; handbook "Sources" install page `docs\_pages\tutorials\install\sources.md` (build instructions; "development branch may require a higher Java version", `:12-14,32-33,61-63`).

## 7. ⭐ OUR FORK WORKFLOW (`Amadeus-/audiveris`)

### 7.1 Two-branch model

| Branch | Role | Rules |
|---|---|---|
| **`development`** (local + `origin/development`) | **PRISTINE mirror of `upstream/development`.** Contains **only upstream commits.** | **Never commit to it.** It only **fast-forwards** to upstream. If it cannot fast-forward, a commit landed on it by mistake → the update script **stops and changes nothing** (`+Update…+.bat:136-144`). |
| **`reprise`** (local + `origin/reprise`) | **Our work branch** = `development` + all fork commits (custom work, `+Build+.bat`, `+Update…+.bat`, and this `Guide\` once committed). | All fork work lives here. Upstream reaches it **only by merging `development` into it** (never rebase — see 7.4). |
| `master` (local + `origin/master`) | Mirror of the upstream **release** branch (current `026b901a3`). | Not used by the fork workflow; leave alone. `origin/HEAD` points at `origin/master`, so the **fork's GitHub default branch is probably `master`** (UNCLEAR — set at clone time). |

Flow: `upstream/development` → `development` → `reprise`. **No submodules** in this repo (`.gitmodules` is empty), **no overlay patch** — so the Reprise-style submodule/patch steps are intentionally absent (`+Update…+.bat:28-30`). If a fork-owned **overlay on a pristine-tracked file** is ever introduced, add a re-apply step to the `.bat`.

### 7.2 `+Update (from upstream)+.bat` — step by step (160 lines, `C:\Dev\+Audiveris+\`)

Runs the same regardless of the branch you start on; always ends on `reprise`.

| # | Step | Lines | Notes |
|---|---|---|---|
| 1 | `git fetch upstream` | `:35-37` | → `:error` on failure. |
| 2 | `git checkout reprise` | `:39-41` | so we are never *on* `development` while it moves. Records `DEV_BEFORE`/`RM_BEFORE` (`:43-44`). |
| 3 | `git fetch upstream development:development` | `:46-48` | **FF-only** refspec update of the local `development`; a non-FF is refused by git → `:devnotff` (`:136-144`): warns "development must stay a PRISTINE mirror", pushes nothing, exit 1. |
| 3b | `git push origin development` | `:52-59` | **Immediately** after the FF and **before** the merge, so the pristine mirror always publishes even if the merge below conflicts. Only if `development` actually moved. (⭐ This is an automatic push of the mirror — the owner's "push only on go" rule is satisfied by *running the script*; the script is the go for `development`.) |
| 4 | `git merge --no-edit development` | `:61-63` | merges upstream into `reprise`; conflict → `:conflict` (`:146-153`): prints resolve instructions, **nothing pushed**, exit 1. |
| – | "Already up to date" | `:67-68,129-134` | if neither branch moved. |
| 5 | **Build-verify, then push `reprise`** | `:81-97` | `set /p` "Build-verify reprise before pushing it (JDK 25 jpackage build)? [Y/n]" → calls `+Build+.bat` → on success asks "Push build-verified reprise to origin now? [Y/n]" → `git push origin reprise`. On build failure (`:102-109`) or declined build (`:111-118`) **`reprise` is NOT pushed**; the script prints the manual `git push origin reprise` note. Rationale (`:78-80`): a git-clean merge can still fail to compile, so a broken `reprise` never reaches `origin`. |

Differences vs Reprise's bat: no submodule sync, no overlay-patch re-apply, build-verify is built in and gates the push.
Typical outcome per upstream push: `development` fast-forwards + auto-pushes; `reprise` gets a **merge commit** `Merge branch 'development' into reprise` (git's default `--no-edit` message).

### 7.3 Commit & push rules (✅ `5159b6414` conforms)

1. **Author AND committer = `Amadeus- <2244392+Amadeus-@users.noreply.github.com>`** (repo-local `user.name`/`user.email`; verified on `5159b6414`: `%an/%ae/%cn/%ce` identical).
2. **EMPTY commit body** — subject line only (verified: `5159b6414` body `<>`). Subject ≤ ~72 chars, descriptive (`Add fork setup scripts (+Update from upstream, +Build)`).
3. **NO AI / Claude trailer** — no `Co-Authored-By: Claude …`, no `Assisted-by:`, no `🤖 Generated with …`. ⚠️ **This overrides** the harness/global default "end commit messages with the Co-Authored-By attribution": the fork owner's rule for **this repo** is no trailer. (Upstream has no `Assisted-by` rule, §2.5.)
4. **Never commit to `development`.** All commits go on `reprise` (or a feature branch cut from `reprise`).
5. **Never force-push** (`--force`, `--force-with-lease`, `+refspec`) any branch, **never rewrite published history** (no rebase/amend of pushed commits), never delete remote branches.
6. **Commit/push only on the owner's explicit go** (user request in the current turn): no `git commit` unless told; no `git push` unless told (the owner running `+Update…+.bat` and answering `Y` is *his* go). Providing a commit message ≠ permission to commit. No fetch/pull/merge/branch changes unless asked.
7. **Never push to `upstream`** (read-only for us; `git remote -v` lists a push URL — ignore it). Never open an upstream PR/issue without the owner.
8. One logical change per commit; do **not** mix fork infrastructure (bats, `Guide\`, scripts) with source changes to upstream-owned files — keeps merges and any later upstream PRs clean.
9. `Guide\` (`C:\Dev\+Audiveris+\Guide\`) is currently **untracked** (`git status`: `?? Guide/`); whether it is committed to `reprise` is the owner's call.

### 7.4 Why merge, not rebase

`reprise` is published (`origin/reprise`). Rebasing it onto `development` would rewrite published history → forbidden by rule 5. The cost is one merge commit per upstream sync; accepted. Conflicts are expected only where **fork edits touch upstream-owned files** — keep such edits minimal and localized (§1.6).

### 7.5 Contributing something from the fork upstream

Create a branch from **`upstream/development`** (`git fetch upstream` then `git switch -c fix/xyz upstream/development`), cherry-pick or re-implement **only** the source change (no `+*.bat`, no `Guide\`, no fork packaging), match upstream style (§1), run `gradlew test` (and `checkTranslations` if keys changed), push the branch to `origin`, open a PR **to `Audiveris/audiveris:development`** — the owner does the opening; an agent must not.

## Cross-subsystem dependencies

- `packaging-ci-and-release.md` — `+Build+.bat`, CI workflows, the version/Java single sources of truth.
- `testing-and-regression.md` — the regression baseline a behavior-changing commit must refresh; `-Pregression=` switches.
- `build-gradle-and-dependencies.md` — `gradle.properties`, `audiveris-commons.gradle`, `checkTranslations` task.
- `constants-and-params.md` — the `Constants extends ConstantSet` convention (§1.2).
- `app-startup-cli-and-config.md` — `Main.readLocale`, `WellKnowns` init order (i18n §4.1), `LogUtil`.
- `ui-swing.md` — BSAF `ResourceMap`/`@Action`/`.properties` per-package `resources\` folders.
- `text-ocr-tesseract.md` — `args4j-messages` apostrophe doubling affects CLI messages shown with OCR switches.
- `BUGS.md` — suspected defects flagged by the audit.

## Non-obvious gotchas

- ⛔ **Fork `.bat`s are LF-only** (`git ls-files --eol`: `+Build+.bat` and `+Update (from upstream)+.bat` both `i/lf w/lf`, while Java files are `w/crlf` under `core.autocrlf=true`). `cmd.exe` is known to mis-handle `goto :label` / `call :label` in LF-only batch files in some situations (label search can land on the wrong line). `+Update…+.bat` is `goto`-heavy (`:devnotff`, `:conflict`, `:nochange`, `:buildfailed`, …). **Not reproduced here** — treat as a latent risk; if the update script ever jumps to the wrong label, convert the `.bat`s to CRLF (add a `.gitattributes` `*.bat text eol=crlf`; none exists, only `.gitignore` + `.gitmodules` at root).
- ⛔ **Do not run `git pull`/`git merge` while on `development`** — it would be pristine only if you never merge your branch into it. The bat uses `git fetch upstream development:development` (a ref update that refuses non-FF) precisely to avoid a checkout of `development`.
- ⛔ A formatting-only commit on an upstream-owned file = guaranteed conflicts on the next `+Update`. Don't.
- ⚠️ The **version line** (`audiveris-commons.gradle:21`) is parsed by `+Build+.bat:39`; keep that line's form (`project.version = '5.12.0'`) if you ever touch it.
- ⚠️ Weblate and the fork: upstream PRs from Weblate rewrite alignment in `.properties` files; if the fork ever edits a `.properties` file, expect noisy merges with `git diff -w` needed to review.
- ⚠️ `README.md:1-30` warns about the **fake sites `audiveris.com`/`audiveris.net`** — never source downloads (jars, installers, tessdata) from them.
- ⚠️ `.gitignore:91` lists `gradle.properties` (tracked anyway) and `.gitignore:1` has Mercurial `syntax: glob`; harmless but don't trust the file as a model.
- ⚠️ Conventions in docs lag the code: `project-structure.md:110-111` says min Java **24** (actual `gradle.properties:9` = **25**); `app\README.md:105` says 21; `README`/`docs\README` mention `master` Java version separately. Use `gradle.properties`.
- ⚠️ `dev\jalopy\java-convention.xml` and `jalopy`'s "sorted methods" suggest an auto-formatter that no longer runs; recent code is hand/NetBeans formatted, so member order is **mostly** (not strictly) alphabetical.

## UNCLEAR — needs verification

- **The GitHub wiki** (`Git-Workflow`, "Wiki set of articles") — the authoritative contribution process (branch naming, PR requirements, whether a CLA/DCO is required, AI-use policy) was **not fetched**; everything in §2 comes from `README.md` + `git log`.
- Whether upstream wants PRs from topic branches only, squash vs merge commits (history shows merge commits by the maintainer; no policy text seen).
- The fork's **GitHub default branch** (`origin/HEAD → origin/master` is only a clone-time pointer) and whether branch protection exists on `origin/development`/`origin/reprise`.
- Whether `docs\_config.yml`'s `audiveris_functional_version`/`master_java_version` currently match `5.12.0`/`25` (file not read).
- The actual NetBeans formatter rule set (per-user, not in repo) and whether jalopy was ever applied after 2014 (config last touched `7d99b33b8`, `31b416eff`).
- Whether the LF-only `.bat` label issue (gotchas) affects this machine's `cmd.exe` — the update script has not been exercised against a failing path in this audit; the build script evidently ran (a `dist\` app-image exists).
- Whether the owner wants `Guide\` committed to `reprise` (currently untracked) and whether a `.gitattributes` for `*.bat` should be added.
- Weblate project config (component list, branch) beyond what `internationalization.md` states; not visible in the files read (no search for a Weblate config file beyond the root listing).

---
*Authoring basis: `README.md`, `project-structure.md`, `app\README.md`, `app\internationalization.md`, `app\build.gradle` (`checkTranslations`), `docs\README.md`, `dev\jalopy\java-convention.xml`, `gradle.properties`, `app\nb-configuration.xml`, `.gitignore`, `.gitmodules`, `.github\ISSUE_TEMPLATE\bug_report.md`, `omr\step\LoadStep.java`, `test\XmlExportRegressionTest.java`, `omr\sheet\Book.java` (marker grep), `+Update (from upstream)+.bat`, `+Build+.bat`, and git facts (`git remote -v`, `git branch -vv`, `git config --local --list`, `git log`, `git rev-list --count`, `git ls-files --eol`, `git show --stat 5159b6414`) at HEAD `5159b6414`. Reprise's `contributing-and-conventions.md` §6 used as the structural model. **Live source wins over this Guide.***
