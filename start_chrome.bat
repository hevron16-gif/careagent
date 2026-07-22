@echo off
chcp 65001 >nul
cd /d "%~dp0"

echo === CareAgent: CORS proxy + Chrome ===
echo.

REM Kill old proxy on 8787 if any (best-effort)
for /f "tokens=5" %%a in ('netstat -ano ^| findstr :8787 ^| findstr LISTENING') do (
  taskkill /F /PID %%a >nul 2>&1
)

echo Starting local proxy (Grok + ElevenLabs for Chrome)...
start "CareAgent Proxy" /MIN python "%~dp0tools\care_proxy.py"
timeout /t 2 /nobreak >nul

set "XAI="
set "ELEVEN="

REM Load keys from create.txt next to project if present
if exist "%~dp0..\create.txt" (
  for /f "usebackq delims=" %%L in ("%~dp0..\create.txt") do (
    echo %%L | findstr /R "xai-" >nul && set "XAI=%%L"
    echo %%L | findstr /R "sk_" >nul && for /f "tokens=2" %%K in ("%%L") do set "ELEVEN=%%K"
  )
)
REM Also try Desktop github txt via flutter dart-define from env if set

set PATH=C:\Users\User\flutter\bin;%PATH%

echo Launching Flutter Chrome...
if defined XAI (
  if defined ELEVEN (
    flutter run -d chrome --dart-define=XAI_API_KEY=%XAI% --dart-define=ELEVENLABS_API_KEY=%ELEVEN%
  ) else (
    flutter run -d chrome --dart-define=XAI_API_KEY=%XAI%
  )
) else (
  flutter run -d chrome
)

echo.
echo Done. Proxy window can stay open while you use the app.
pause
