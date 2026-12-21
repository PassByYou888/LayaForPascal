@echo off
rem ---------------------------------------------------------------------------
rem One-line launcher for the laya decision service.
rem
rem   laya.cmd                 start the service on ipc:laya_service
rem   laya.cmd --health        print one health JSON and exit
rem   laya.cmd --selftest      run one prediction in process and exit
rem
rem Interpreter choice, in order: LAYA_PYTHON, py, python, every python.exe that
rem "where" reports, python3, then the usual per-user and drive-root install
rem folders. Each candidate is probed with importlib.util.find_spec, because the
rem "python" Windows ships as a Store alias answers on PATH but has no packages,
rem and a real Store install keeps its site-packages outside the install folder.
rem Nothing here is tied to one machine, so a copied laya folder still runs.
rem ---------------------------------------------------------------------------
setlocal
set "HERE=%~dp0"
set "TARGET=%HERE%laya.py"
set "RUNNER="

if not exist "%TARGET%" (
  echo [laya.cmd] missing launcher payload: "%TARGET%"
  exit /b 2
)

if defined LAYA_PYTHON if exist "%LAYA_PYTHON%" set "RUNNER=%LAYA_PYTHON%"
if defined RUNNER goto :run

for %%C in (py python python3) do if not defined RUNNER call :probe %%C
for /f "delims=" %%P in ('where python 2^>nul') do if not defined RUNNER call :probe "%%P"
for /d %%D in ("%LOCALAPPDATA%\Programs\Python\Python3*") do if not defined RUNNER call :probe "%%~fD\python.exe"
for /d %%D in ("C:\Python3*") do if not defined RUNNER call :probe "%%~fD\python.exe"
for /d %%D in ("%ProgramFiles%\Python3*") do if not defined RUNNER call :probe "%%~fD\python.exe"

if not defined RUNNER (
  echo [laya.cmd] no python with torch found.
  echo [laya.cmd] point it at one:  set LAYA_PYTHON^=^<path to python.exe^>
  exit /b 2
)

:run
"%RUNNER%" "%TARGET%" %*
exit /b %ERRORLEVEL%

rem ---------------------------------------------------------------------------
rem :probe <candidate>
rem Sets RUNNER to the real interpreter path when that candidate can see a
rem torch package. Cheap on purpose: importlib.util.find_spec() walks
rem sys.path without importing torch, so this also finds torch inside a
rem venv, a conda env or a --user install, where the old hard-coded
rem sys.prefix\Lib\site-packages\torch glob missed it.
rem ---------------------------------------------------------------------------
:probe
for /f "delims=" %%i in ('%~1 -c "import sys,importlib.util;print(sys.executable if importlib.util.find_spec('torch') else '')" 2^>nul') do (
  if not "%%i"=="" set "RUNNER=%%i"
)
exit /b 0
