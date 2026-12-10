@echo off
setlocal
pushd "%~dp0"

call src\binary\build.bat "..\..\output\bin" || exit /b 1
call src\custom\build.bat "..\..\output\bin" || exit /b 1

popd