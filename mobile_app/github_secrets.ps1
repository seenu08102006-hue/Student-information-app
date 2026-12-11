# Copies, one at a time, the values GitHub needs to build and sign app
# updates. Nothing is printed or saved: each value goes to the clipboard,
# you paste it into GitHub, press Enter here, and the next one is copied.
#
#   powershell -ExecutionPolicy Bypass -File mobile_app\github_secrets.ps1
#
# Where to paste: your repository on github.com -> Settings ->
# Secrets and variables -> Actions.

$ErrorActionPreference = "Stop"
$keyProps = Join-Path $PSScriptRoot "android\key.properties"
if (-not (Test-Path $keyProps)) {
    throw "Not found: $keyProps. The signing key has not been set up on this PC."
}

$props = @{}
foreach ($line in Get-Content $keyProps) {
    if ($line -match '^\s*([^#=]+?)\s*=\s*(.*)$') { $props[$Matches[1]] = $Matches[2] }
}
$store = $props["storeFile"]
if (-not [IO.Path]::IsPathRooted($store)) { $store = Join-Path $PSScriptRoot "android\app\$store" }
if (-not (Test-Path $store)) { throw "Keystore not found: $store" }

$items = @(
    @{ Tab = "Variables"; Name = "SUPABASE_URL";      Value = "https://cdtcljyhnsgvjlzyjqce.supabase.co" },
    @{ Tab = "Variables"; Name = "SUPABASE_ANON_KEY"; Value = "sb_publishable_r_wr7MTyskNK_e1mjmyFxw_TYIKEG5o" },
    @{ Tab = "Secrets";   Name = "ANDROID_KEYSTORE_BASE64";   Value = [Convert]::ToBase64String([IO.File]::ReadAllBytes($store)) },
    @{ Tab = "Secrets";   Name = "ANDROID_KEYSTORE_PASSWORD"; Value = $props["storePassword"] },
    @{ Tab = "Secrets";   Name = "ANDROID_KEY_ALIAS";         Value = $props["keyAlias"] },
    @{ Tab = "Secrets";   Name = "ANDROID_KEY_PASSWORD";      Value = $props["keyPassword"] }
)

Write-Host ""
Write-Host "Open: https://github.com/seenu08102006-hue/Student-information-app/settings/secrets/actions" -ForegroundColor Cyan
Write-Host ""
$n = 0
foreach ($item in $items) {
    $n++
    if (-not $item.Value) { throw "$($item.Name) is empty in key.properties." }
    Set-Clipboard -Value $item.Value
    Write-Host "[$n/$($items.Count)] $($item.Tab) tab -> New repository $($item.Tab.TrimEnd('s').ToLower())" -ForegroundColor Yellow
    Write-Host "      Name:  $($item.Name)"
    Write-Host "      Value: copied - press Ctrl+V in GitHub, then click Add."
    Read-Host  "      Press Enter here when it is added" | Out-Null
}
Set-Clipboard -Value " "
Write-Host ""
Write-Host "All 6 added. Clipboard cleared." -ForegroundColor Green
Write-Host "Back up the folder C:\Users\HP\StudentPulseKeys (e.g. to Google Drive)." -ForegroundColor Green
Write-Host "Without that key, no future update can install over the app."
