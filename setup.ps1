# One-time setup for working on StudentPulse in VS Code.
#   powershell -ExecutionPolicy Bypass -File setup.ps1
# Safe to run again; it only installs what is missing or out of date.

$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot

Write-Host "`n[1/3] Backend: Python virtual environment" -ForegroundColor Cyan
$venv = Join-Path $PSScriptRoot "backend\.venv"
if (-not (Test-Path "$venv\Scripts\python.exe")) {
    python -m venv $venv
}
& "$venv\Scripts\python.exe" -m pip install --quiet --upgrade pip
& "$venv\Scripts\python.exe" -m pip install --quiet -r backend\requirements-dev.txt
Write-Host "      backend packages installed"

Write-Host "`n[2/3] Mobile app: Flutter packages" -ForegroundColor Cyan
Push-Location mobile_app
flutter pub get
Pop-Location

Write-Host "`n[3/3] Checking" -ForegroundColor Cyan
Push-Location backend
& "$venv\Scripts\python.exe" -m pytest tests -q -p no:cacheprovider 2>&1 | Select-Object -Last 2
Pop-Location

Write-Host @"

Done. In VS Code: Terminal > Run Task... then pick
  Backend: run server (phone can reach it)
  Mobile: run tests / Mobile: build APK
Press F5 to debug the backend or run the app on an emulator.
"@ -ForegroundColor Green
