@echo off
setlocal
cd /d "%~dp0"
node "%~dp0..\the-good-library\appScripts\mobile\ensureUploadKeystore.mjs" "%~dp0." %*
exit /b %errorlevel%
