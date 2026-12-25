# Runs the StudentSphere collector on this laptop (Windows, no Docker).
#
# Why: AICTE (quizzes, scholarships, workshops) refuses GitHub's servers but
# answers from India, and a local worker finds new items within minutes
# instead of once an hour. GitHub's hourly collection stays the backup.
#
# Usage, from the project folder:
#   powershell -ExecutionPolicy Bypass -File backend\deploy\run_laptop_collector.ps1
#   (add -Production only after it has been checked on staging)
#
# The database address is asked for with a hidden prompt and kept only in
# this window's memory: it is never written to disk or printed.
# Stop the collector with Ctrl+C or by closing the window.
param([switch]$Production)

$ErrorActionPreference = "Stop"
$backend = Split-Path -Parent $PSScriptRoot
$python = Join-Path $backend ".venv\Scripts\python.exe"
if (-not (Test-Path $python)) { throw "Python environment not found at $python" }

$stagingRef = "kgnbwbhbzekguccyerdl"
$productionRef = "cdtcljyhnsgvjlzyjqce"
$want = if ($Production) { $productionRef } else { $stagingRef }
$name = if ($Production) { "PRODUCTION" } else { "staging" }

Write-Host "StudentSphere laptop collector ($name database)" -ForegroundColor Cyan
Write-Host "Paste the $name Session pooler address (postgresql://postgres.${want}:...)."
Write-Host "Nothing shows while you paste. Press Enter after pasting."
$secure = Read-Host -AsSecureString "Database address"
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try { $url = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
$url = $url.Trim()

# Refuse any database but the one asked for (checked on the user name, the
# same rule as the GitHub staging job).
if ($url -notmatch "^postgres(ql)?://postgres\.${want}[:@]") {
    throw "That is not the $name database (expected user postgres.${want}). Nothing was started."
}

$env:DATABASE_URL = $url
$env:STUDENTPULSE_DATA_DIR = Join-Path $env:LOCALAPPDATA "StudentSphereCollector\$name"
$env:STUDENTPULSE_TICK = "15"
New-Item -ItemType Directory -Force $env:STUDENTPULSE_DATA_DIR | Out-Null

Write-Host "Database confirmed: $name. Collecting now; leave this window open." -ForegroundColor Green
Push-Location $backend
try { & $python -m app.cli run-worker }
finally {
    Pop-Location
    Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
}
