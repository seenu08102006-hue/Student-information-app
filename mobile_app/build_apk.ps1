# Build the StudentSphere APK for your Supabase project.
#
#   powershell -ExecutionPolicy Bypass -File build_apk.ps1 `
#       -SupabaseUrl https://<project-ref>.supabase.co `
#       -SupabaseAnonKey <anon / publishable key>
#
# Both values are in Supabase: Project Settings -> API. They are public by
# design (they ship inside every APK). NEVER pass the service_role key.
#
# Notifications use the phone's background check, about every 15 minutes.

param(
    [Parameter(Mandatory = $true)][string]$SupabaseUrl,
    [Parameter(Mandatory = $true)][string]$SupabaseAnonKey,
    [string]$FirebaseConfig = ""
)

$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot
$package = "com.studentpulse.studentpulse"

$SupabaseUrl = $SupabaseUrl.Trim().TrimEnd("/")
$SupabaseAnonKey = $SupabaseAnonKey.Trim()
if ($SupabaseUrl -notmatch '^https://[a-z0-9-]+\.supabase\.co$') {
    throw "SupabaseUrl should look like https://abcdefghijklmnop.supabase.co (got: $SupabaseUrl)"
}
if ($SupabaseAnonKey.Length -lt 20) { throw "SupabaseAnonKey looks too short." }
# Refuse the secret key: it would give anyone with the APK full database access.
$parts = $SupabaseAnonKey.Split(".")
if ($SupabaseAnonKey.StartsWith("sb_secret_")) { throw "That is the SECRET key. Use the anon / publishable key." }
if ($parts.Length -eq 3) {
    $payload = $parts[1].Replace("-", "+").Replace("_", "/")
    while ($payload.Length % 4) { $payload += "=" }
    try {
        $claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)) | ConvertFrom-Json
        if ($claims.role -eq "service_role") { throw "That is the service_role key. Use the anon key." }
    } catch [System.FormatException] { }
}

$defines = @("--dart-define=SUPABASE_URL=$SupabaseUrl", "--dart-define=SUPABASE_ANON_KEY=$SupabaseAnonKey")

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
          "Move the project somewhere short, like D:\StudentSphere, and run this again."
}

Write-Host "Supabase project: $SupabaseUrl"
flutter build apk --release @defines
if ($LASTEXITCODE -ne 0) { throw "flutter build failed" }

$dist = Join-Path $PSScriptRoot "..\dist"
New-Item -ItemType Directory -Force -Path $dist | Out-Null
Copy-Item "build\app\outputs\flutter-apk\app-release.apk" (Join-Path $dist "StudentSphere.apk") -Force
Write-Host ""
Write-Host "Done: dist\StudentSphere.apk" -ForegroundColor Green
