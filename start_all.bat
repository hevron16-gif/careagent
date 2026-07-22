@echo off
chcp 65001 >nul
cd /d "%~dp0"

echo === CareAgent: proxy + Chrome ===
echo.

REM Free port 8787 if busy
for /f "tokens=5" %%a in ('netstat -ano ^| findstr :8787 ^| findstr LISTENING') do (
  taskkill /F /PID %%a >nul 2>&1
)

echo Starting proxy WATCHDOG (auto-restarts if proxy dies)...
start "CareAgent Proxy Watchdog" /MIN powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\keep_proxy_alive.ps1"
timeout /t 4 /nobreak >nul
curl -s http://127.0.0.1:8787/health
echo.

set "XAI="
set "ELEVEN="

if exist "%~dp0..\create.txt" (
  for /f "usebackq delims=" %%L in ("%~dp0..\create.txt") do (
    echo %%L | findstr /R "xai-" >nul && set "XAI=%%L"
    echo %%L | findstr /R "sk_" >nul && set "ELEVEN=%%L"
  )
)

REM Prefer known working xAI from Desktop notes if not in create.txt
if not defined XAI (
  if exist "%USERPROFILE%\Desktop\гитхуб.txt" (
    for /f "usebackq delims=" %%L in ("%USERPROFILE%\Desktop\гитхуб.txt") do (
      echo %%L | findstr /R "xai-" >nul && set "XAI=%%L"
    )
  )
)

set PATH=C:\Users\User\flutter\bin;%PATH%

echo Launching Flutter Chrome...
if defined XAI (
  if defined ELEVEN (
    flutter run -d chrome --web-browser-flag "--new-window" --dart-define=XAI_API_KEY=%XAI% --dart-define=ELEVENLABS_API_KEY=%ELEVEN%
  ) else (
    flutter run -d chrome --web-browser-flag "--new-window" --dart-define=XAI_API_KEY=%XAI%
  )
) else (
  echo WARNING: no XAI key found
  flutter run -d chrome --web-browser-flag "--new-window"
)

echo.
echo Keep the proxy window open while using the app.
pause
