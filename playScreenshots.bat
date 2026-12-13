@echo off
setlocal
cd /d "%~dp0"
if /i not "%~1"=="--help" if /i not "%~1"=="-h" cls
node "%~dp0..\the-good-library\appScripts\mobile\playScreenshots.mjs" "%~dp0." %*
exit /b %errorlevel%
