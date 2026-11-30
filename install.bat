@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
set "EC=%errorlevel%"
if %EC% equ 0 (
    echo.
    set /p "RUN_MODELS=Configure model gateway URL and API keys now via model.bat? [y/N]: "
    if /i "%RUN_MODELS%"=="y" (
        call "%~dp0model.bat"
        set "EC=%errorlevel%"
    )
)
echo %* | findstr /i "DryRun" >nul
if errorlevel 1 (
    echo %cmdcmdline% | find /i "%~nx0" >nul
    if not errorlevel 1 (
        echo.
        pause
    )
)
exit /b %EC%
