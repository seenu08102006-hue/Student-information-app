# One command to give GitHub everything it needs to build and publish app
# updates, then start the first build. Uses the GitHub CLI (gh).
#
#   powershell -ExecutionPolicy Bypass -File mobile_app\github_setup.ps1
#
# If gh is not signed in yet, it asks you to sign in first (a code you
# approve in the browser). The signing-key values are read from this PC and
# handed straight to gh: nothing is printed, copied or saved anywhere else.

# "Continue": in Windows PowerShell 5.1, "Stop" turns gh's normal stderr
# messages into errors. Every failure below is checked and thrown explicitly.
$ErrorActionPreference = "Continue"
$repo = "seenu08102006-hue/Student-information-app"

$gh = (Get-Command gh -ErrorAction SilentlyContinue).Source
if (-not $gh) { $gh = "C:\Program Files\GitHub CLI\gh.exe" }
if (-not (Test-Path $gh)) { throw "GitHub CLI not found. Install it: winget install --id GitHub.cli" }

& $gh auth status --hostname github.com *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Host "Sign in to GitHub (one time). Choose the defaults; approve the code in your browser." -ForegroundColor Cyan
    & $gh auth login --hostname github.com --git-protocol https --web
    if ($LASTEXITCODE -ne 0) { throw "GitHub sign-in did not finish." }
}

$keyProps = Join-Path $PSScriptRoot "android\key.properties"
if (-not (Test-Path $keyProps)) { throw "Not found: $keyProps (the signing key is not set up on this PC)." }
$props = @{}
foreach ($line in Get-Content $keyProps) {
    if ($line -match '^\s*([^#=]+?)\s*=\s*(.*)$') { $props[$Matches[1]] = $Matches[2] }
}
$store = $props["storeFile"]
if (-not [IO.Path]::IsPathRooted($store)) { $store = Join-Path $PSScriptRoot "android\app\$store" }
if (-not (Test-Path $store)) { throw "Keystore not found: $store" }

function Set-Value([string]$kind, [string]$name, [string]$value) {
    if (-not $value) { throw "$name is empty." }
    # Passed whole with --body: piping would let PowerShell add a newline.
    & $gh $kind set $name --repo $repo --body $value | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not set $name." }
    Write-Host "  set $kind $name" -ForegroundColor Green
}

Write-Host "Adding values to $repo ..."
Set-Value variable SUPABASE_URL      "https://cdtcljyhnsgvjlzyjqce.supabase.co"
Set-Value variable SUPABASE_ANON_KEY "sb_publishable_r_wr7MTyskNK_e1mjmyFxw_TYIKEG5o"
Set-Value secret ANDROID_KEYSTORE_BASE64   ([Convert]::ToBase64String([IO.File]::ReadAllBytes($store)))
Set-Value secret ANDROID_KEYSTORE_PASSWORD $props["storePassword"]
Set-Value secret ANDROID_KEY_ALIAS         $props["keyAlias"]
Set-Value secret ANDROID_KEY_PASSWORD      $props["keyPassword"]

Write-Host "Starting the app build on GitHub ..."
& $gh workflow run mobile.yml --repo $repo --ref main
if ($LASTEXITCODE -ne 0) { throw "Could not start the build." }

Write-Host ""
Write-Host "Done. The build takes about 10 minutes:" -ForegroundColor Green
Write-Host "  https://github.com/$repo/actions/workflows/mobile.yml"
Write-Host "Back up the folder C:\Users\HP\StudentPulseKeys (e.g. to Google Drive)." -ForegroundColor Yellow
