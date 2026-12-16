@echo off
cd /d "%~dp0"
call bundle check || call bundle install
if errorlevel 1 goto failed
call bundle exec ruby bin/a7.rb
if errorlevel 1 goto failed
call bundle exec ruby test/a7_test.rb --seed 1234
if errorlevel 1 goto failed
call bundle exec ruby test/replay.rb
if errorlevel 1 goto failed
call bundle exec ruby bin/crosswalk.rb
if errorlevel 1 goto failed
echo PASS
pause
exit /b 0
:failed
echo FAILED
pause
exit /b 1
