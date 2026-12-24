@echo off
setlocal
set "compiler=%LOCALAPPDATA%\caelestia-dev\clang+llvm-20.1.8-x86_64-pc-windows-msvc\bin\clang-cl.exe"
if not exist "%compiler%" exit /b 1
set "vsroot="
for /f "usebackq delims=" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do if exist "%%i\VC\Tools\MSVC\14.44.35207" set "vsroot=%%i"
if not defined vsroot exit /b 1
set "PATH=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer;%PATH%"
call "%vsroot%\VC\Auxiliary\Build\vcvarsall.bat" x64 10.0.26100.0 -vcvars_ver=14.44 || exit /b 1
pushd "%~dp0" || exit /b 1
if not exist out mkdir out
rc /nologo /fo out\tile.res tile.rc || exit /b 1
"%compiler%" /nologo /std:c++17 /O2 /MT /LD /W4 /DUNICODE /D_UNICODE /DNDEBUG /guard:cf /Foout\provider.obj provider.cpp /link out\tile.res /def:provider.def /implib:out\provider.lib /guard:cf /out:out\CaelestiaCredentialProvider.dll ole32.lib uuid.lib shlwapi.lib advapi32.lib secur32.lib user32.lib gdi32.lib
set "result=%errorlevel%"
popd
exit /b %result%
