# Audiveris — Plugins & extensibility (export plugins, user actions, `-run` hook)

> **What this file is.** Scope: every way to extend Audiveris without editing core steps — the **export plugin** system (`omr\plugin\*`: `PluginsManager`, `Plugin`, `PluginAction`, `plugins.xml`), the **user-actions.xml** UI-action extension (loader lives in `omr\ui\action\*`, summarized here from the extension point of view), the **`shape-shortcuts.xml`** user override, and the CLI **`-run <class>`** reflection hook (`omr\step\RunClass`, invoked by `CLI`). Full Swing GUI is in `ui-swing.md`; CLI option parsing in `app-startup-cli-and-config.md`. **Live source wins over this Guide** — re-verify before editing. Depth: ✅ source-verified for everything cited with `path:line` (all of `omr\plugin\*` read in full; `RunClass`, the CLI hook, `config-examples\*` read in full). Snapshot: branch `reprise`, HEAD `5159b6414`.
>
> **Path convention.** Cites relative to `C:\Dev\+Audiveris+`. `omr\` = `app\src\main\java\org\audiveris\omr\`. Ignore `build\`, `dist\`, `.gradle\`, `app\dev\icons`.

## 0. 60-second orientation

- Four extension surfaces, all **config-folder driven** (`WellKnowns.CONFIG_FOLDER`; Windows = `%APPDATA%\AudiverisLtd\audiveris\config`, `WellKnowns.java:574-589` + the `AudiverisLtd` vendor id in `ui\resources\OmrGui.properties`): `plugins.xml`, `user-actions.xml`, `shape-shortcuts.xml` — plus the code-level `-run` hook.
- A **plugin** = "launch an external program on the MusicXML export of the current book". Nothing more. No in-process plugin API, no classloading of third-party jars.
- ⭐ **Reprise tie-in:** registering Reprise as a plugin is a 6-line `plugins.xml` entry (`<arg>path\to\Reprise.exe</arg><arg>{}</arg>`); the existing `config-examples\plugins.xml` already lists MuseScore 2 the same way.
- `app\config-examples\` is **documentation only** — "not used by the application" (`config-examples\README.md:4`); copy to the config folder to take effect.

## 1. Export plugins — `omr\plugin\*` (4 files)

### 1.1 Data model (`Plugin.java`)
JAXB `@XmlRootElement(name="plugin")`, `XmlAccessType.NONE` (`Plugin.java:72-74`): attribute `id` (mandatory, unique), attribute `tip` (tool-tip), repeated element `arg` (`:85-94`). One `<arg>` per command-line token; the literal token **`{}`** (trimmed compare, `:141`) is replaced at run time by the export path(s) — **several** args get inserted if the book has several export files (`buildCli` `:135-151`). `check()` (`:161-178`) requires an id and at least one `{}` arg.

### 1.2 Loading (`PluginsManager.java`)
- Singleton (`LazySingleton`, `:365-368`). Ctor `loadPlugins()` (`:198-225`): `CONFIG_FOLDER/plugins.xml` exists ⇒ JAXB-unmarshal `<plugins>` root (`PluginsHolder`, `:413-425`, `@XmlElementRef List<Plugin>`); absent ⇒ DEBUG log + **empty list** (no plugin menu items, not an error). `JAXBException` ⇒ WARN + empty list.
- ⭐ `plugin.check()` is only called **when DEBUG logging is on** (`:208-212`) — a malformed plugin is silently accepted at normal log level and fails at click time.
- **Default plugin:** persisted `Constant.String defaultPlugin` (`:303-307`, key lives in user `run.properties`) wrapped as `Param<String> defaultPluginId` (global scope, `:312-360`); blank ⇒ first plugin in file. Unknown id ⇒ WARN `could.not.find.default.plugin` (`:256`). Settable from Preferences (`ui\action\Preferences.java` `PluginPane`, `:663-705`, a combo of `getPluginIds()`).

### 1.3 Menu & toolbar construction
- `MainGui.defineMenus` (`ui\MainGui.java:230-237`): `PluginsManager.getInstance().getMenu(null)` → `ActionManager.injectMenu(Domain.PLUGIN.name(), menu)` **before** `loadAllDescriptors()/registerAllActions()` so the `PLUGIN` domain menu is pre-populated with one `JMenuItem(new PluginAction(plugin))` per plugin (`PluginsManager.java:158-174`), then augmented by `system-actions.xml`'s `PLUGIN` entry.
- `system-actions.xml:101`: `PLUGIN section=10 BookActions.invokeDefaultPlugin button=javax.swing.JButton` → the **toolbar button** that runs the default plugin (`BookActions.java:842-861`, `@Action(enabledProperty = STUB_IDLE)`; returns `defaultPlugin.getTask(book)`; null + WARN `no.default.plugin.defined` if none).
- `MyMenuListener.menuSelected` (`PluginsManager.java:379-405`): enables items only if `StubsController.getCurrentStub() != null` and **re-labels** the default one as `"<id> (default)"` on every menu open.
- ⭐ The plugin list is read **once** (singleton ctor). Editing `plugins.xml` needs an app restart.

### 1.4 Execution (`Plugin.runPlugin`, `Plugin.java:337-376`; task wrapper `PluginTask` `:408-432`)
1. `retrieveExportFiles(book)` (`:293-326`): target = `book.getOpusExportPath()` if `BookManager.useOpus()` else `book.getScoreExportPaths(book.getScores()).values()`. **Reuse** if `!book.isModified()` and book `.omr` exists and every export file is newer than the `.omr` (`exportIsOk` `:209-242`). Otherwise **delete the old exports and re-export** the valid selected stubs (`book.export(...)`).
2. `new ProcessBuilder(cli)`, `redirectErrorStream(true)`; stdout is drained line-by-line to **`System.out`** (`:363-365`) and then `process.waitFor()`; exit value logged (`exit.value`).
3. `PluginAction.actionPerformed` (`PluginAction.java:72-79`) = `plugin.getTask(StubsController.getCurrentBook()).execute()` (a BSAF `VoidTask`; `succeeded` calls `StubsController.refresh()` to update the pause button).
- ⭐ **The task lives as long as the external program's stdout stays open** — a GUI editor (MuseScore/Reprise) keeps the BSAF task "busy" until it exits; the stream loop does not return until EOF.
- ⭐ Command is **not shell-parsed**: each `<arg>` is one argv element, paths with spaces are fine unquoted; a program needing a shell must be wrapped (`cmd` `/c` `...`).

## 2. `user-actions.xml` — adding UI actions (loader summary)

Loader: `ActionManager.loadAllDescriptors` (`ui\action\ActionManager.java:184-208`) reads `RES_URI/system-actions.xml` (**mandatory**, ERROR log if missing) then `CONFIG_FOLDER/user-actions.xml` (optional; missing is silently ignored — only index 0 logs, `:198-203`). Each `<action>` → `ActionDescriptor` (`ActionDescriptor.java:35-75`): `domain` (menu), `section` (int; same section = grouped, different = separator), `class` + `method` (a BSAF `@Action` method), **or** `menu` (sub-menu name; exclusive with class/method), optional `topic` (a `Preferences.Topic` — hidden unless that Advanced-Topics box is ticked), `item` (menu-item class, e.g. `javax.swing.JCheckBoxMenuItem`), `button` (toolbar button class). Descriptors missing `domain` or `section` are WARN-dropped (`Actions.java:168-183`).
- A user **domain** not in `Actions.Domain` (FILE, BOOK, SHEET, STEP, VIEW, TOOL, PLUGIN, HELP) becomes a **new top-level menu**, inserted after the predefined ones and before HELP (`Actions.getDomainNames` `:100-122`). `DEBUG` is exactly such a user-domain (declared only in `system-actions.xml:103-106`).
- Target class must be loadable and either have a static `getInstance()` or a no-arg ctor (`ActionManager.registerAction` `:221-268`); the method must carry `@Action` or "Unknown action" ERROR.
- The shipped example (`config-examples\user-actions.xml`) wires `GuiActions.clearLog` (with a toolbar button) and `BookActions.dumpEventServices` under `DEBUG`. Pairs with `omr\misc\Debug.java` ("to be used in sync with user-actions.xml", `Debug.java:46-47`; a `StubDependent` with `@Action` debug methods such as `checkSources`, `checkTemplates`).
- ⛔ `ActionDescriptor` has **no `equals/hashCode`** and `Actions.allDescriptors` is an identity `LinkedHashSet` (`Actions.java:61,185`): copying the example file **verbatim** adds a *second* `clearLog` and `dumpEventServices` (the system file already declares both under topic `DEBUG`) ⇒ duplicate menu items and a duplicate toolbar button. (Hand-back #1.)
- ⭐ Domain match is `equalsIgnoreCase` but the domain *name set* is case-sensitive (`getDomainNames` `LinkedHashSet<String>`): `Debug` vs `DEBUG` yields two menus each listing the same actions.

## 3. `shape-shortcuts.xml` — user override of keyboard shapes

`sig\ui\ShapeShortcuts.loadAllConfigurations` (`ShapeShortcuts.java:180-208`, called from a `static {}` in `ShapeBoard.java:152-154`): loads `RES_URI/shape-shortcuts.xml` (system defaults, `app\res\shape-shortcuts.xml`) then **merges** `CONFIG_FOLDER/shape-shortcuts.xml` on top (maps `put` — it overrides/adds, never replaces wholesale). Format: `<set name="Accidentals" key="a"><shape name="FLAT" key="f"/>...` — 2-key chords (set key + shape key). `saveUserShortcuts` (`:271-282`) writes the file back. Unknown set/shape names → WARN, skipped. Typing is handled by `SheetEditor.SheetKeyListener` (see `ui-swing.md` §6).
- ⛔ A `<set>` with a missing `key` attribute NPEs on `setEntry.key.charAt(0)` (`:228`); the surrounding `catch (Exception)` (`:201-204`) then abandons the **whole** user file with one WARN. (Hand-back #2, low severity.)

## 4. CLI `-run <class>` — `RunClass` reflection hook

- Option: `CLI.java:717-719` `@Option(name = "-run", handler = ClassOptionHandler.class) Class runClass;`. `ClassOptionHandler.parseArguments` (`:450-467`) does `Class.forName(className)` at **parse time** — a bad name aborts argument parsing with `CmdLineException`; the class must already be on the classpath (the distribution start script's classpath, or `-cp`/`CLASSPATH`; how packaging exposes extra jars is `build-gradle-and-dependencies.md` / `packaging-ci-and-release.md`).
- Contract: `public abstract class RunClass { protected Book book; protected SortedSet<Integer> sheetIds; public RunClass(Book, SortedSet<Integer>); public abstract void process(); }` (`step\RunClass.java:33-64`). Subclass **must have a public `(Book, SortedSet)` constructor** — `getConstructor(new Class[]{Book.class, SortedSet.class})` (`CLI.java:917-919`).
- Call site: `CLI.ProcessingTask.processBook` (`CLI.java:913-930`), **per book**, in this fixed order: ensure stubs → `-step` → `-transcribe` → **`-run`** → `-export` → `-sample` → `-annotate`. So a `RunClass` sees the book *after* requested steps/transcription and *before* export. `sheetIds` is `params.getSheetIds()` (null = all sheets).
- Failure handling: reflection exceptions are WARN-logged (`error.running`) and processing **continues** (`:921-929`); an exception thrown *inside* `process()` surfaces as `InvocationTargetException` and is likewise only logged.
- Shipped examples in `omr\misc\`: `RunPartCheck`, `RunSmallStaffCheck` (logs `"<sheet> small staff#<n>"` for staves with `isSmall()` after GRID, `:64-80`), `RunTablatureCheck` (logs/exports tablatures). Test: `CLITest.java:97-100` (`-run org.audiveris.omr.step.RunClass`).
- Typical sheet loop (copy `RunSmallStaffCheck`): `for (SheetStub stub : book.getValidSelectedStubs()) if (sheetIds == null || sheetIds.contains(stub.getNumber())) { if (stub.isDone(OmrStep.GRID)) { Sheet sheet = stub.getSheet(); ... } }`.

## 5. Other automation surfaces (not plugins, listed for completeness)

| Surface | Where | Notes |
|---|---|---|
| CLI batch options `-batch -step -transcribe -export -print -save -sample -annotate -upgrade -swap -sheets -playlist -constant -output -force` | `CLI.java:649-730` (`@Option` list) | `app-startup-cli-and-config.md` |
| `-constant key=value` overrides | `constants-and-params.md` | Lets a script flip any `Constant` (incl. plugin default, `AdvancedTopics`) |
| `@Action` + BSAF `ApplicationAction` | any class with `@Action` | Registered via `user-actions.xml` (§2) |
| JAXB `Plugin`/`Actions`/`ShortcutList` | see §1–3 | All three config XMLs share the "system in `res\`, optional override in config folder" pattern |

No scripting engine (no Lua/JS), no `-script` option in this snapshot (`CLI.java` `@Option` list above).

## Cross-subsystem dependencies

- → `ui-swing.md`: `MainGui.defineMenus` plugin-menu injection, `ActionManager`/`Actions` loader, `Preferences.PluginPane`, `ShapeBoard`/`SheetKeyListener` consumers of shortcuts.
- → `score-and-musicxml-export.md`: `Book.export`, `getScoreExportPaths`, `getOpusExportPath`, `BookManager.useOpus()` — what `{}` expands to (`.mxl`/opus).
- → `app-startup-cli-and-config.md`: `CLI`/`ProcessingTask` ordering, `WellKnowns.CONFIG_FOLDER`, `Main.getCli()`.
- → `book-sheet-model.md`: `Book`, `SheetStub.isDone`, `getValidSelectedStubs`.
- → `constants-and-params.md`: `Constant.String defaultPlugin`, `Param` global scope.

## Non-obvious gotchas

- ⭐ Plugin list is frozen at startup; `plugins.xml` edits need restart; a plugin with no `{}` arg only fails at run time (check only runs at DEBUG).
- ⭐ A plugin **re-exports** (deleting the old files) whenever the book is modified or an export is older than the `.omr`.
- ⭐ `PluginsManager.getMenu` is called **once** from `MainGui`; `menu.getItem(i)` may be `null` for separators (handled `:390-392`).
- ⛔ **`Plugin.args` is `null` when a `<plugin>` has no `<arg>` children** (private ctor sets `args = null`, `Plugin.java:101-106`); `check()` (`:169`) and `buildCli` (`:139`) iterate it unguarded ⇒ NPE (`check` only at DEBUG, `buildCli` on click). (Hand-back #3.)
- ⛔ `Plugin.runPlugin` prints plugin stdout with `System.out.println` (`:364`), not the logger — invisible in the GUI log pane. Minor.
- ⭐ `-run` loads its class at argument-parse time; `RunClass` failures never fail the batch run (exit code unaffected).
- ⭐ `config-examples\plugins.xml` paths are Windows-x86 MuseScore 2 / Finale 2014 / PriMus — stale examples, not defaults.

## UNCLEAR — needs verification

- **U1.** Whether the packaged launcher (jpackage / `distZip` start script) puts a user-supplied jar on the classpath so `-run com.me.MyRun` works outside a dev tree — not checked (packaging files not read).
- **U2.** Exact Windows `CONFIG_FOLDER` for a *portable/fork* build (we read `WellKnowns.java:574-589` for the path logic only; not run).
- **U3.** Behaviour of `BookManager.useOpus()` default and whether `{}` then expands to one opus file or per-score files for multi-score books — constant default not read.
- **U4.** `ClassOptionHandler` + args4j behaviour for `-run` given **without** `-batch` in GUI mode (task list in `MainGui.ready`): code path same `ProcessingTask`, untested.

---
*Authoring basis:* read in full — `omr\plugin\{Plugin,PluginAction,PluginsManager}.java`, `omr\step\RunClass.java`, `app\config-examples\{plugins.xml,user-actions.xml,README.md}`, `app\res\system-actions.xml`, `app\res\shape-shortcuts.xml` (head), `omr\ui\action\{Actions,ActionDescriptor,ActionManager}.java`, `omr\sig\ui\ShapeShortcuts.java`, `omr\misc\RunSmallStaffCheck.java`. Read in part — `CLI.java` (`ClassOptionHandler`, `-run` option, `processBook` 806-930, option list), `MainGui.defineMenus`, `BookActions.invokeDefaultPlugin`, `Preferences.PluginPane`, `WellKnowns` (folders), `Debug.java` head. No git provenance checks made. **Live source wins over this Guide.**
