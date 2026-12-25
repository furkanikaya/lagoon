@echo off
rem Tests the logic, then builds dist\Lagoon.exe. Needs the .NET 10 SDK.
rem Usage: build.cmd [win-x64 or win-arm64]
setlocal
cd /d "%~dp0"
set "RID=%~1"
if "%RID%"=="" set "RID=win-x64"

dotnet run --project Tests || exit /b 1
dotnet publish Lagoon -c Release -r %RID% --self-contained -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=none -o dist || exit /b 1
echo.
echo Built: %~dp0dist\Lagoon.exe
