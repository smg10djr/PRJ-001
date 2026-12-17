@echo off
rem PRJ-001 harness for Windows: check.cmd [--fast] [--only a7,invariants] [--list]
cd /d "%~dp0"
call bundle check >nul 2>&1 || call bundle install
if errorlevel 1 exit /b 1
ruby bin\check.rb %*
exit /b %errorlevel%
