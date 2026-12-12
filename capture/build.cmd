@echo off
setlocal
call "%ProgramFiles%\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat" >nul
if errorlevel 1 exit /b 1
cd /d "%~dp0"
cl /nologo /EHsc /std:c++17 /O2 /W4 /DUNICODE /D_UNICODE OrangeGameAudio.cpp /link Mmdevapi.lib Ole32.lib
