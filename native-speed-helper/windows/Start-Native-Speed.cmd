@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Start-Native-Speed.ps1" %*
set "locus_exit=%errorlevel%"
if /i not "%~1"=="-CheckOnly" pause
exit /b %locus_exit%
