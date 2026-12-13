@echo off
setlocal
cd /d "%~dp0"
if /i not "%~1"=="--help" if /i not "%~1"=="-h" cls
node "%~dp0..\the-good-library\appScripts\mobile\runAndroid.mjs" "%~dp0." --mode=emulator %*
exit /b %errorlevel%
