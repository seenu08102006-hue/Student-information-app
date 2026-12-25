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
$url = $url.Trim().Trim('"', "'").Trim()

# Refuse any database but the one asked for: the Session pooler user
# (postgres.<ref>) or the direct host (db.<ref>.supabase.co). On a mismatch,
# say what kind of address it was without ever printing the password.
if ($url -match "\[YOUR-PASSWORD\]|YOUR-PASSWORD") {
    throw "The address still contains [YOUR-PASSWORD]: replace that with the database password (an @ in the password becomes %40). Nothing was started."
}
$pooler = $url -match "^postgres(ql)?://postgres\.${want}:[^@]+@[^/]+"
$direct = $url -match "^postgres(ql)?://postgres:[^@]+@db\.${want}\.supabase\.co(:\d+)?/"
if (-not ($pooler -or $direct)) {
    if ($url -eq "") { $why = "Nothing was pasted. In this window, paste with a right-click (or Ctrl+V), then press Enter." }
    elseif ($url -notmatch "^postgres(ql)?://") { $why = "It does not start with postgresql:// - copy the whole address from Supabase > Connect." }
    elseif ($url -match "\[YOUR-PASSWORD\]") { $why = "It still contains [YOUR-PASSWORD]: replace that with the database password." }
    elseif ($url -match "postgres\.([a-z0-9]{20})[:@]" -or $url -match "@db\.([a-z0-9]{20})\.supabase") {
        $ref = $Matches[1]
        $which = if ($ref -eq $productionRef) { "the PRODUCTION project" } elseif ($ref -eq $stagingRef) { "the $name project, but its shape is unusual" } else { "another project ($ref)" }
        $why = "It is the address of $which."
    }
    else { $why = "Its user name is not postgres.${want}." }
    throw "Not the $name database. $why Nothing was started."
}
if ($direct) {
    Write-Host "Direct connection address accepted. If it cannot connect, use the Session pooler address instead." -ForegroundColor Yellow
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
