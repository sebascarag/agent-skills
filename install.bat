@echo off
setlocal
set "SCRIPT_DIR=%~dp0"

where powershell >nul 2>&1
if %ERRORLEVEL% neq 0 (
    where pwsh >nul 2>&1
    if %ERRORLEVEL% neq 0 (
        echo [ERROR] No se encontro PowerShell en este equipo.
        pause
        exit /b 1
    )
    pwsh -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%install.ps1" %*
    set "EXIT_CODE=%ERRORLEVEL%"
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%install.ps1" %*
    set "EXIT_CODE=%ERRORLEVEL%"
)

if "%~1"=="" (
    if %EXIT_CODE% neq 0 (
        echo.
        pause
    )
)
exit /b %EXIT_CODE%
