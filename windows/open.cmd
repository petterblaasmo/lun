@echo off
rem Builds Lun and opens it. Git for Windows is all that has to be there.
setlocal
set "app=%~dp0build\Lun\x64\Release\net10.0-windows10.0.26100.0\win-x64\Lun.exe"
rem A Lun that is open can't be built over: this opens a window in it.
tasklist /fi "imagename eq Lun.exe" | find /i "Lun.exe" >nul && goto open
set "bash=%ProgramFiles%\Git\bin\bash.exe"
if not exist "%bash%" set "bash=%LocalAppData%\Programs\Git\bin\bash.exe"
"%bash%" "%~dp0build.sh" || exit /b 1
:open
start "" "%app%"
