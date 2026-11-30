@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0model.ps1" %*
set "EC=%errorlevel%"
echo %* | findstr /i "NonInteractive DryRun" >nul
if errorlevel 1 (
    echo %cmdcmdline% | find /i "%~nx0" >nul
    if not errorlevel 1 (
        echo.
        pause
    )
)
exit /b %EC%
