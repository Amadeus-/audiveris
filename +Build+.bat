@echo off
setlocal EnableExtensions

rem ---------------------------------------------------------------------------
rem  +Build+.bat -- builds the Audiveris fork into a self-contained jpackage
rem  app-image (Audiveris.exe + bundled JRE) at  C:\Dev\+Audiveris+\dist\Audiveris
rem
rem  JAVA_HOME is set for THIS process only (JDK 25 at C:\Dev\+JDK25+); the
rem  machine's JDK 17 / PATH / environment variables are never modified.
rem  Exits with code 1 on any failure.
rem ---------------------------------------------------------------------------

set "REPO=C:\Dev\+Audiveris+"
set "JDK_PARENT=C:\Dev\+JDK25+"
set "JAVA_HOME="

rem Locate the JDK 25 folder (the one containing bin\java.exe)
for /d %%D in ("%JDK_PARENT%\*") do (
    if exist "%%~fD\bin\java.exe" set "JAVA_HOME=%%~fD"
)
if not defined JAVA_HOME (
    echo [ERROR] No JDK found under %JDK_PARENT%
    exit /b 1
)
if not exist "%JAVA_HOME%\bin\jpackage.exe" (
    echo [ERROR] jpackage.exe not found in %JAVA_HOME%\bin
    exit /b 1
)
set "PATH=%JAVA_HOME%\bin;%PATH%"
echo Using JDK: %JAVA_HOME%

cd /d "%REPO%" || (
    echo [ERROR] Cannot cd to %REPO%
    exit /b 1
)

rem Application version, read from the build scripts (e.g. 5.12.0)
set "APPVER="
for /f "tokens=2 delims='" %%V in ('findstr /b /c:"project.version" "%REPO%\buildSrc\src\main\groovy\audiveris-commons.gradle"') do set "APPVER=%%V"
if not defined APPVER (
    echo [ERROR] Could not determine project.version
    exit /b 1
)
echo Audiveris version: %APPVER%

rem Fresh jars + custom JRE every time (these gradle tasks skip when the folders exist)
if exist "%REPO%\packaging\build\jars"       rmdir /s /q "%REPO%\packaging\build\jars"
if exist "%REPO%\packaging\build\custom-jre" rmdir /s /q "%REPO%\packaging\build\custom-jre"
if exist "%REPO%\packaging\build\image"      rmdir /s /q "%REPO%\packaging\build\image"

echo.
echo === Gradle: compile, collect jars, build custom JRE ===
call "%REPO%\gradlew.bat" --no-daemon :packaging:collectJars :packaging:customJre
if errorlevel 1 (
    echo [ERROR] Gradle build failed
    exit /b 1
)

echo.
echo === jpackage: app-image ===
rem The packaging project's own 'jpackage' task can only make MSI/EXE installers (needs WiX),
rem so the app-image is produced by calling jpackage directly with the same options.
rem --win-console keeps stdout/stderr usable when launched from a shell (CLI / -batch use).
"%JAVA_HOME%\bin\jpackage.exe" --type app-image ^
    --name Audiveris ^
    --app-version %APPVER% ^
    --vendor audiveris.org ^
    --description "Optical Music Recognition" ^
    --input "%REPO%\packaging\build\jars" ^
    --main-jar audiveris.jar ^
    --main-class Audiveris ^
    --runtime-image "%REPO%\packaging\build\custom-jre" ^
    --icon "%REPO%\app\res\icon-256.ico" ^
    --win-console ^
    --dest "%REPO%\packaging\build\image" ^
    --java-options --add-exports=java.desktop/sun.awt.image=ALL-UNNAMED ^
    --java-options --enable-native-access=ALL-UNNAMED ^
    --java-options -Dsun.java2d.uiScale.enabled=true ^
    --java-options -Dfile.encoding=UTF-8 ^
    --java-options -Dstdout.encoding=UTF-8 ^
    --java-options -Dstderr.encoding=UTF-8 ^
    --java-options -Xms512m ^
    --java-options -Xmx8G
if errorlevel 1 (
    echo [ERROR] jpackage failed
    exit /b 1
)
if not exist "%REPO%\packaging\build\image\Audiveris\Audiveris.exe" (
    echo [ERROR] jpackage did not produce Audiveris.exe
    exit /b 1
)

echo.
echo === Staging to %REPO%\dist\Audiveris ===
if exist "%REPO%\dist\Audiveris" rmdir /s /q "%REPO%\dist\Audiveris"
if exist "%REPO%\dist\Audiveris" (
    echo [ERROR] Could not remove old dist\Audiveris - is Audiveris still running?
    exit /b 1
)
mkdir "%REPO%\dist" 2>nul
xcopy "%REPO%\packaging\build\image\Audiveris" "%REPO%\dist\Audiveris\" /E /I /Q /Y >nul
if errorlevel 1 (
    echo [ERROR] Staging copy failed
    exit /b 1
)

echo.
echo BUILD OK: %REPO%\dist\Audiveris\Audiveris.exe
exit /b 0
