[CmdletBinding()]
param()
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$failed = $false

Write-Host '== Catalogue and generated docs ==' -ForegroundColor Cyan
python tools/validate_catalogue.py
if ($LASTEXITCODE -ne 0) { $failed = $true }
python tools/build_catalogue_docs.py
if ($LASTEXITCODE -ne 0) { $failed = $true }

Write-Host '== Design gates ==' -ForegroundColor Cyan
python tools/build_tokens.py
if ($LASTEXITCODE -ne 0) { $failed = $true }

Write-Host '== Go tests ==' -ForegroundColor Cyan
if (Get-Command go -ErrorAction SilentlyContinue) {
    Push-Location server
    go vet ./...
    if ($LASTEXITCODE -ne 0) { $failed = $true }
    go test ./... -race
    if ($LASTEXITCODE -ne 0) { $failed = $true }
    Pop-Location
} else { Write-Host 'NOT VERIFIED: Go SDK is not installed.' -ForegroundColor Yellow }

Write-Host '== ID card engine tests ==' -ForegroundColor Cyan
if (Get-Command node -ErrorAction SilentlyContinue) {
    Push-Location packages/id_card_engine
    node --test
    if ($LASTEXITCODE -ne 0) { $failed = $true }
    Pop-Location
} else { Write-Host 'NOT VERIFIED: Node.js is not installed.' -ForegroundColor Yellow }

Write-Host '== Database tests ==' -ForegroundColor Cyan
Write-Host 'Run database/tests/run.sh against a PostgreSQL server (WSL or Docker). Not run by this script.' -ForegroundColor Yellow

Write-Host '== Flutter analysis and tests ==' -ForegroundColor Cyan
if (Get-Command flutter -ErrorAction SilentlyContinue) {
    foreach ($app in @('apps/campuscore','apps/super_admin')) {
        Push-Location $app
        flutter pub get
        if ($LASTEXITCODE -ne 0) { $failed = $true }
        flutter analyze
        if ($LASTEXITCODE -ne 0) { $failed = $true }
        flutter test
        if ($LASTEXITCODE -ne 0) { $failed = $true }
        Pop-Location
    }
} else { Write-Host 'NOT VERIFIED: Flutter SDK is not installed.' -ForegroundColor Yellow }

if ($failed) { Write-Host 'VERIFY FAILED. Review the command output above.' -ForegroundColor Red; exit 1 }
Write-Host 'Available checks passed. Read NOT VERIFIED messages before treating this as a release gate.' -ForegroundColor Green
