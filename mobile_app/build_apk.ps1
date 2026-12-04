# Build the StudentPulse APK.
#
#   powershell -ExecutionPolicy Bypass -File build_apk.ps1 -Server http://192.168.1.10:8000
#
# With instant push (after creating a Firebase project, see README):
#
#   powershell -ExecutionPolicy Bypass -File build_apk.ps1 `
#       -Server https://your-domain `
#       -FirebaseConfig C:\path\to\google-services.json
#
# Without -FirebaseConfig the app still notifies, using a background check
# about every 15 minutes.

param(
    [string]$Server = "http://10.0.2.2:8000",
    [string]$FirebaseConfig = ""
)

$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot
$package = "com.studentpulse.studentpulse"

$defines = @("--dart-define=STUDENTPULSE_API=$Server")

if ($FirebaseConfig) {
    if (-not (Test-Path $FirebaseConfig)) { throw "Not found: $FirebaseConfig" }
    $json = Get-Content $FirebaseConfig -Raw | ConvertFrom-Json

    # google-services.json can hold several apps; take the one for this package.
    $client = $json.client | Where-Object {
        $_.client_info.android_client_info.package_name -eq $package
    } | Select-Object -First 1
    if (-not $client) {
        throw "google-services.json has no Android app with package '$package'. " +
              "In the Firebase console, add an Android app with exactly that package name."
    }

    $defines += "--dart-define=FIREBASE_PROJECT_ID=$($json.project_info.project_id)"
    $defines += "--dart-define=FIREBASE_SENDER_ID=$($json.project_info.project_number)"
    $defines += "--dart-define=FIREBASE_APP_ID=$($client.client_info.mobilesdk_app_id)"
    $defines += "--dart-define=FIREBASE_API_KEY=$($client.api_key[0].current_key)"
    Write-Host "Instant push: ON (Firebase project $($json.project_info.project_id))" -ForegroundColor Green
} else {
    Write-Host "Instant push: off. Notifications use the 15-minute background check." -ForegroundColor Yellow
}

# Windows tools fail on paths over 260 characters, and Flutter's build
# folders are deep. Warn early instead of failing halfway through.
$deepest = Join-Path $PSScriptRoot "build\app\intermediates\flutter\release\flutter_assets\shaders\stretch_effect.frag"
if ($deepest.Length -gt 250) {
    throw "This folder's path is too long for a Windows Flutter build ($($deepest.Length) chars). " +
          "Move the project somewhere short, like D:\StudentPulse, and run this again."
}

Write-Host "Server: $Server"
flutter build apk --release @defines
if ($LASTEXITCODE -ne 0) { throw "flutter build failed" }

$dist = Join-Path $PSScriptRoot "..\dist"
New-Item -ItemType Directory -Force -Path $dist | Out-Null
Copy-Item "build\app\outputs\flutter-apk\app-release.apk" (Join-Path $dist "StudentPulse.apk") -Force
Write-Host ""
Write-Host "Done: dist\StudentPulse.apk" -ForegroundColor Green
