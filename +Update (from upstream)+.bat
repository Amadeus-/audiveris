@echo off
REM ============================================================
REM  Audiveris fork - one-click update from upstream
REM  (Audiveris/audiveris). Two-branch model. NO submodules.
REM
REM  BRANCH MODEL:
REM    development = PRISTINE mirror of upstream/development (NO fork commits ever).
REM    reprise     = our dev branch (all fork work + custom commits live here).
REM  Upstream flows:  upstream/development  ->  development  ->  reprise.
REM
REM  Canonical flow (runs the SAME regardless of the branch you start on;
REM  it always ends on reprise):
REM    1. git fetch upstream
REM    2. checkout reprise (so we are not on development, and we end here)
REM    3. fast-forward local development to upstream/development
REM       ^-- FF-ONLY. If development can't fast-forward, something committed to it
REM           (it must stay pristine) -> STOP and warn, change nothing.
REM    3b. PUSH origin development immediately after its fast-forward (pristine mirror,
REM        always safe) -- BEFORE the step-4 merge, so development publishes even when
REM        the reprise merge conflicts.
REM    4. merge --no-edit development into reprise (bring upstream fixes in).
REM       STOP on conflicts (resolve, commit, push/build manually).
REM    5. If reprise changed:
REM       Build-verify reprise (+Build+.bat = JDK 25 jpackage build) BEFORE pushing it.
REM       Only on build SUCCESS offer to PUSH origin reprise; on build FAILURE or
REM       decline, SKIP the push and print a manual-push note.
REM
REM  NOTE vs the Reprise bat: Audiveris has NO git submodules and NO overlay patch,
REM  so those steps are intentionally absent. If we ever carry our own overlay on a
REM  pristine-tracked file, add a re-apply step here (mirroring Reprise's muse patch).
REM ============================================================
setlocal
cd /d "C:\Dev\+Audiveris+"

echo === 1/4 Fetching upstream (Audiveris/audiveris) ===
git fetch upstream
if errorlevel 1 goto :error

echo === 2/4 Switching to reprise (dev branch) ===
git checkout reprise
if errorlevel 1 goto :error

for /f "delims=" %%h in ('git rev-parse development') do set "DEV_BEFORE=%%h"
for /f "delims=" %%h in ('git rev-parse reprise') do set "RM_BEFORE=%%h"

echo === 3/4 Fast-forwarding pristine development to upstream/development ===
git fetch upstream development:development
if errorlevel 1 goto :devnotff

for /f "delims=" %%h in ('git rev-parse development') do set "DEV_AFTER=%%h"

REM --- Push the pristine development mirror NOW, right after its fast-forward and
REM     BEFORE the merge below, so development always publishes even when the reprise
REM     merge conflicts (the common case). Only pushes if development actually moved. ---
if "%DEV_BEFORE%"=="%DEV_AFTER%" goto :devpushed
echo === Pushing origin development (pristine mirror; pre-merge, always safe) ===
git push origin development
if errorlevel 1 goto :error
:devpushed

echo === 4/4 Merging upstream fixes (via development) into reprise ===
git merge --no-edit development
if errorlevel 1 goto :conflict

for /f "delims=" %%h in ('git rev-parse reprise') do set "RM_AFTER=%%h"

echo.
if "%DEV_BEFORE%"=="%DEV_AFTER%" if "%RM_BEFORE%"=="%RM_AFTER%" goto :nochange

echo === Updated. ===
echo     development: %DEV_BEFORE:~0,9%  to  %DEV_AFTER:~0,9%
echo     reprise:     %RM_BEFORE:~0,9%  to  %RM_AFTER:~0,9%
echo.

REM --- development (pristine mirror) was already pushed above, right after its step-3
REM     fast-forward, so it publishes even when the merge above conflicted. ---

REM --- reprise is NOT pushed until a build verifies the merge. A git-clean merge can
REM     still fail to compile; building here BEFORE the push keeps a broken reprise
REM     from ever reaching origin. ---
if not exist "C:\Dev\+Audiveris+\+Build+.bat" goto :nobuildscript
echo.
set /p "DOBUILD=Build-verify reprise before pushing it (JDK 25 jpackage build)? [Y/n]: "
if "%DOBUILD%"=="" set "DOBUILD=Y"
if /i not "%DOBUILD%"=="Y" goto :nobuild
echo.
call "C:\Dev\+Audiveris+\+Build+.bat"
if errorlevel 1 goto :buildfailed
echo.
echo === Build OK - reprise is build-verified. ===
set /p "DOPUSHRM=Push build-verified reprise to origin now? [Y/n]: "
if "%DOPUSHRM%"=="" set "DOPUSHRM=Y"
if /i not "%DOPUSHRM%"=="Y" goto :skiprmpush
echo.
echo === Pushing origin reprise ===
git push origin reprise
:skiprmpush
echo.
pause
goto :eof

:buildfailed
echo.
echo *** Build FAILED - reprise was NOT pushed: it is not build-verified. ***
echo *** After fixing and building, push manually with: ***
echo ***   git push origin reprise ***
echo.
pause
goto :eof

:nobuild
echo.
echo reprise was NOT pushed: it is not build-verified.
echo After fixing and building, push manually with:
echo   git push origin reprise
echo.
pause
goto :eof

:nobuildscript
echo.
echo (No +Build+.bat found yet - skipping build-verify.)
echo reprise was NOT pushed. After building/verifying, push manually with:
echo   git push origin reprise
echo.
pause
goto :eof

:nochange
echo === Already up to date - no new upstream changes. ===
echo (On reprise.)
echo.
pause
goto :eof

:devnotff
echo.
echo *** development could NOT be fast-forwarded to upstream/development. ***
echo *** development must stay a PRISTINE mirror of upstream - it looks like a commit ***
echo *** landed on development. Restore development to upstream/development (it should ***
echo *** contain ONLY upstream commits) before updating. Nothing was pushed. ***
echo.
pause
exit /b 1

:conflict
echo.
echo *** Merge conflict bringing upstream into reprise. ***
echo *** Resolve the conflicts, then run: git status, edit files, git add, git commit. ***
echo *** Nothing was pushed - finish the merge, then build and push manually. ***
echo.
pause
exit /b 1

:error
echo.
echo *** UPDATE FAILED - resolve the error above. Nothing was pushed. ***
echo.
pause
exit /b 1
