# Keeps CareAgent CORS proxy alive on 127.0.0.1:8787
$ErrorActionPreference = 'SilentlyContinue'
$script = Join-Path $PSScriptRoot 'care_proxy.py'
$python = $null
foreach ($c in @(
  'python',
  'py',
  'C:\Program Files\Python313\python.exe',
  'C:\Python313\python.exe'
)) {
  try {
    if ($c -eq 'python' -or $c -eq 'py') {
      $null = & $c --version 2>$null
      if ($LASTEXITCODE -eq 0 -or $?) { $python = $c; break }
    } elseif (Test-Path $c) { $python = $c; break }
  } catch {}
}
if (-not $python) {
  Add-Type -AssemblyName System.Windows.Forms
  [System.Windows.Forms.MessageBox]::Show('Python not found — CareAgent proxy cannot start','CareAgent')
  exit 1
}

function Test-Proxy {
  try {
    $r = Invoke-WebRequest -Uri 'http://127.0.0.1:8787/health' -UseBasicParsing -TimeoutSec 2
    return $r.StatusCode -eq 200
  } catch { return $false }
}

function Start-Proxy {
  # kill listeners on 8787
  $lines = netstat -ano | Select-String ':8787' | Select-String 'LISTENING'
  foreach ($line in $lines) {
    if ($line -match '\s+(\d+)\s*$') {
      Stop-Process -Id $Matches[1] -Force -ErrorAction SilentlyContinue
    }
  }
  Start-Sleep -Milliseconds 400
  Start-Process -FilePath $python -ArgumentList "`"$script`"" -WindowStyle Minimized
}

Write-Host "CareAgent proxy watchdog — keeping http://127.0.0.1:8787 alive"
while ($true) {
  if (-not (Test-Proxy)) {
    Write-Host "$(Get-Date -Format o) proxy down — restarting..."
    Start-Proxy
    Start-Sleep -Seconds 2
  }
  Start-Sleep -Seconds 3
}
