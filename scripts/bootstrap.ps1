[CmdletBinding()]
param([switch]$StartInfrastructure)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
Write-Host 'CampusCore v9 development bootstrap' -ForegroundColor Cyan
if (-not (Test-Path '.env')) {
    Copy-Item '.env.example' '.env'
    Write-Host 'Created local .env from the safe example. Review it before starting services.' -ForegroundColor Yellow
} else { Write-Host 'Existing .env preserved.' -ForegroundColor Green }
$checks = @(
    @{ Name = 'Python'; Command = 'python'; Args = @('--version') },
    @{ Name = 'Go'; Command = 'go'; Args = @('version') },
    @{ Name = 'Flutter'; Command = 'flutter'; Args = @('--version') },
    @{ Name = 'Node (22 or newer)'; Command = 'node'; Args = @('--version') },
    @{ Name = 'Docker'; Command = 'docker'; Args = @('--version') }
)
foreach ($check in $checks) {
    $command = Get-Command $check.Command -ErrorAction SilentlyContinue
    if ($null -eq $command) { Write-Host ("NOT INSTALLED: {0}" -f $check.Name) -ForegroundColor DarkYellow; continue }
    Write-Host ("--- {0} ---" -f $check.Name) -ForegroundColor Cyan
    $arguments = $check.Args
    & $check.Command @arguments
    if ($LASTEXITCODE -ne 0) { throw ("{0} version check failed." -f $check.Name) }
}
python tools/validate_catalogue.py
if ($LASTEXITCODE -ne 0) { throw 'Feature catalogue validation failed.' }
if ($StartInfrastructure) {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker is required for -StartInfrastructure.' }
    docker compose -f infra/compose.yaml up -d postgres
    if ($LASTEXITCODE -ne 0) { throw 'Docker Compose failed.' }
}
Write-Host 'Bootstrap checks complete. Missing toolchains are reported, not silently installed.' -ForegroundColor Green
