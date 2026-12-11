@echo off
setlocal
cd /d "%~dp0"
where py >nul 2>&1
if errorlevel 1 (
    python "%~dp0bot.py" pick
) else (
    py -3 "%~dp0bot.py" pick
)
set "BOT_EXIT=%errorlevel%"
echo.
pause
exit /b %BOT_EXIT%
