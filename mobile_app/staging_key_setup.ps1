# One-time setup for self-updating STAGING builds.
#
#   powershell -ExecutionPolicy Bypass -File mobile_app\staging_key_setup.ps1
#
# What it does, on this PC only:
#   1. Creates a signing key for the staging test app (NOT the production key).
#      Passwords are random and never shown.
#   2. Saves the key and a recovery file in %USERPROFILE%\StudentSphereStagingKey.
#   3. Uses your signed-in GitHub CLI (gh) to store the key as repository
#      secrets STAGING_ANDROID_* and its public fingerprint as the variable
#      STAGING_CERT_SHA256. Secret values go to GitHub encrypted and are never
#      printed.
#
# It refuses to run if the staging key already exists: a staging app signed
# with a new key could not be updated over the old one.
#
# -DryRun makes the key in a temporary folder and skips GitHub (for testing).
param([switch]$DryRun)

$ErrorActionPreference = "Stop"
$repo = "seenu08102006-hue/Student-information-app"
$alias = "staging"

function Find-Keytool {
    $cmd = Get-Command keytool -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @()
    if ($env:JAVA_HOME) { $candidates += (Join-Path $env:JAVA_HOME "bin\keytool.exe") }
    $candidates += "$env:ProgramFiles\Android\Android Studio\jbr\bin\keytool.exe"
    foreach ($c in $candidates) { if (Test-Path $c) { return $c } }
    throw "keytool (part of Java) was not found. Install a JDK, or Android Studio, and run this again."
}

function New-Secret([int]$length = 28) {
    $chars = [char[]]"ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789"
    $bytes = New-Object byte[] $length
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}

$keytool = Find-Keytool
$dir = if ($DryRun) { Join-Path ([IO.Path]::GetTempPath()) "StudentSphereStagingKey-dryrun" }
       else { Join-Path $env:USERPROFILE "StudentSphereStagingKey" }
$store = Join-Path $dir "staging.jks"
if (Test-Path $store) {
    throw "A staging key already exists at $store. It is never replaced, so existing staging installs keep updating. Nothing was changed."
}
if (-not $DryRun) {
    $null = & gh auth status 2>&1
    if ($LASTEXITCODE -ne 0) { throw "GitHub CLI is not signed in. Run: gh auth login" }
}
New-Item -ItemType Directory -Force -Path $dir | Out-Null

# PKCS12 keystores use one password for the store and the key.
$storePassword = New-Secret
$keyPassword = $storePassword
$env:SP_STAGING_STORE_PW = $storePassword
try {
    # keytool writes harmless notices to stderr; PowerShell must not treat them as failures.
    $ErrorActionPreference = "Continue"
    & $keytool -genkeypair -keystore $store -alias $alias -keyalg RSA -keysize 2048 `
        -validity 10000 -dname "CN=StudentSphere Staging, O=StudentSphere" `
        -storepass:env SP_STAGING_STORE_PW 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $store)) { throw "keytool could not create the key." }

    $listing = & $keytool -list -v -keystore $store -alias $alias -storepass:env SP_STAGING_STORE_PW 2>&1
    $line = $listing | Where-Object { $_ -match 'SHA256:' } | Select-Object -First 1
    if (-not $line) { throw "Could not read the key's fingerprint." }
    $fingerprint = (($line -replace '.*SHA256:\s*', '') -replace ':', '').Trim().ToLower()
    if ($fingerprint -notmatch '^[0-9a-f]{64}$') { throw "Unexpected fingerprint format." }
    $ErrorActionPreference = "Stop"

    # Local recovery copy, like the production key's backup. Keep the folder safe.
    @(
        "storeFile=staging.jks",
        "storePassword=$storePassword",
        "keyAlias=$alias",
        "keyPassword=$keyPassword"
    ) | Set-Content -Path (Join-Path $dir "staging-key.properties.backup") -Encoding ascii

    if ($DryRun) {
        Write-Host "Dry run: key created in $dir ($($fingerprint.Substring(0,12))...). GitHub was not touched." -ForegroundColor Yellow
        return
    }

    $envFile = Join-Path $dir ".secrets.env"
    try {
        @(
            "STAGING_ANDROID_KEYSTORE_BASE64=$([Convert]::ToBase64String([IO.File]::ReadAllBytes($store)))",
            "STAGING_ANDROID_KEYSTORE_PASSWORD=$storePassword",
            "STAGING_ANDROID_KEY_ALIAS=$alias",
            "STAGING_ANDROID_KEY_PASSWORD=$keyPassword"
        ) | Set-Content -Path $envFile -Encoding ascii
        & gh secret set --env-file $envFile --repo $repo
        if ($LASTEXITCODE -ne 0) { throw "GitHub refused the secrets." }
    } finally {
        if (Test-Path $envFile) { Remove-Item $envFile -Force }
    }
    & gh variable set STAGING_CERT_SHA256 --body $fingerprint --repo $repo
    if ($LASTEXITCODE -ne 0) { throw "GitHub refused the fingerprint variable." }
} finally {
    Remove-Item Env:SP_STAGING_STORE_PW -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "Done. Staging signing secrets and fingerprint are set on $repo." -ForegroundColor Green
Write-Host "Back up $dir (for example to Google Drive)." -ForegroundColor Green
Write-Host "Without that key, no later staging update can install over the app."
Write-Host "Next push to feat/personal-ai-assistant publishes the first self-updating staging build."
