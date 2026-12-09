# Start the StudentPulse backend so phones on the same Wi-Fi can reach it.
#
#   powershell -ExecutionPolicy Bypass -File start_server.ps1
#
# 0.0.0.0 listens on every network interface (needed for a phone to connect);
# 127.0.0.1 would accept connections from this PC only.

$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot

# Windows tools fail on very long paths. SQLAlchemy's compiled parts load from
# deep inside .venv, so a long project path shows up as "DLL load failed ...
# The filename or extension is too long". Warn early instead of failing oddly.
$deepest = Join-Path $PSScriptRoot ".venv\Lib\site-packages\sqlalchemy\util\_collections_cy.cp314-win_amd64.pyd"
if ($deepest.Length -gt 240) {
    Write-Host "This folder's path is long ($($deepest.Length) chars). If the server fails with 'The filename or extension is too long', move the project somewhere short, like D:\StudentPulse." -ForegroundColor Yellow
}

if (-not (Test-Path ".venv\Scripts\python.exe")) {
    Write-Host "First run: creating virtual environment..." -ForegroundColor Cyan
    python -m venv .venv
    .\.venv\Scripts\python.exe -m pip install --upgrade pip
}
# Every start: cheap when everything is installed, and it picks up new packages
# after an update (the database layer moved from SQLite-only to SQLAlchemy).
.\.venv\Scripts\python.exe -m pip install --quiet -r requirements.txt

# Instant push switches on by itself once the Firebase key is in place.
$fcmKey = Join-Path $PSScriptRoot "data\firebase-service-account.json"
if (Test-Path $fcmKey) {
    $env:STUDENTPULSE_FCM_CREDENTIALS = $fcmKey
    Write-Host "Instant push: ON (Firebase key found)" -ForegroundColor Green
} else {
    Write-Host "Instant push: off (no data\firebase-service-account.json). Phones still get the 15-minute check." -ForegroundColor Yellow
}

$ip = (Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias "Wi-Fi" -ErrorAction SilentlyContinue |
       Select-Object -First 1).IPAddress
Write-Host ""
Write-Host "StudentPulse API starting" -ForegroundColor Green
Write-Host "  This PC:        http://127.0.0.1:8000/docs"
if ($ip) { Write-Host "  Phone (Wi-Fi):  http://${ip}:8000   <- put this in the app's Server settings" }
Write-Host "  Stop with Ctrl+C"
Write-Host ""

.\.venv\Scripts\python.exe -m uvicorn app.main:app --host 0.0.0.0 --port 8000
