@echo off
setlocal
pushd "%~dp0"

:: Default to ..\..\output\custom if run standalone without an argument
set "OUT=%~1"
if "%OUT%"=="" set "OUT=..\..\output\custom"
if not exist "%OUT%" mkdir "%OUT%"

set "ERR=0"

for %%F in (*.s) do (
    echo [Custom] Assembling %%F...
    ..\..\bin\vasmm68k_mot.exe -Fbin -m68336 -no-opt -I..\..\inc -o "%OUT%\%%~nF.bin" "%%F"
    if errorlevel 1 (
        set "ERR=1"
        goto :cleanup
    )
)

:cleanup
popd
exit /b %ERR%