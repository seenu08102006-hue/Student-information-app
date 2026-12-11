# Create the StudentPulse tables in your Supabase project and fill the feed once.
#
#   powershell -ExecutionPolicy Bypass -File supabase\setup_from_pc.ps1
#
# It asks for the Session pooler connection string and your database password.
# The password is typed hidden, used only by this one run, and never saved.
# Safe to run again: it only adds what is missing and collects new items.

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$python = Join-Path $root "backend\.venv\Scripts\python.exe"
if (-not (Test-Path $python)) {
    throw "Run setup.ps1 in the project folder first (it creates backend\.venv)."
}

Write-Host "Supabase -> Connect (top of the project page) -> Session pooler."
Write-Host "Copy the URI. It contains [YOUR-PASSWORD]; leave that as it is." -ForegroundColor Cyan
$uri = (Read-Host "Paste the Session pooler URI").Trim()
if ($uri -notmatch '^postgres(ql)?://' -or $uri -notmatch 'pooler\.supabase\.com') {
    throw "That does not look like a Session pooler URI (postgresql://...pooler.supabase.com:5432/postgres)."
}
if ($uri -match ':6543/') {
    throw "That is the Transaction pooler (port 6543). Use the Session pooler (port 5432)."
}

$secure = Read-Host "Database password (hidden)" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
    $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
}
if (-not $plain) { throw "No password entered." }
$encoded = [Uri]::EscapeDataString($plain)

if ($uri.Contains("[YOUR-PASSWORD]")) {
    $full = $uri.Replace("[YOUR-PASSWORD]", $encoded)
} else {
    # URI pasted with some password already in it: replace whatever is there.
    $full = $uri -replace '^(postgres(?:ql)?://[^:/@]+):[^@]*@', ('$1:' + $encoded.Replace('$', '$$') + '@')
    if ($full -eq $uri) { $full = $uri -replace '^(postgres(?:ql)?://[^:/@]+)@', ('$1:' + $encoded.Replace('$', '$$') + '@') }
}

$env:DATABASE_URL = $full
$env:STUDENTPULSE_DATA_DIR = Join-Path $env:TEMP "studentpulse-setup"
New-Item -ItemType Directory -Force -Path $env:STUDENTPULSE_DATA_DIR | Out-Null
try {
    Push-Location (Join-Path $root "backend")
    Write-Host "`nCreating tables and collecting (about a minute)..." -ForegroundColor Cyan
    & $python -m app.cli collect-once
    $code = $LASTEXITCODE
} finally {
    Pop-Location
    Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
    $plain = $null; $full = $null; $encoded = $null
}
if ($code -eq 0) {
    Write-Host "`nDone. The app can now sign up, sign in and show the feed." -ForegroundColor Green
} else {
    Write-Host "`nSomething failed (exit code $code). Copy the red lines above to Claude." -ForegroundColor Red
}
exit $code
