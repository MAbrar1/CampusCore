<#
.SYNOPSIS
  Builds the CampusCore desktop application and, when available, the Edge Node binary,
  then packages them with Inno Setup.

.DESCRIPTION
  Steps, each with an explicit failure instead of a silent skip:
    1. flutter build windows --release   (requires the Visual Studio C++ toolchain)
    2. go build ./cmd/edge               (skipped and reported when Go is absent)
    3. Inno Setup compile                (skipped and reported when ISCC is absent)

  Signing is NOT performed here. A production release needs a code-signing certificate and
  a documented key-custody decision (PRODUCT_SPEC §15); this script refuses to pretend a
  build is signed.

.PARAMETER Configuration
  Flutter build configuration. Release by default.

.PARAMETER SkipFlutter
  Reuse an existing Flutter Windows build (packaging-only iteration).
#>
[CmdletBinding()]
param(
  [ValidateSet('Debug', 'Profile', 'Release')]
  [string]$Configuration = 'Release',
  [switch]$SkipFlutter
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$appDir = Join-Path $repoRoot 'apps\campuscore'
$serverDir = Join-Path $repoRoot 'server'
$edgeBuildDir = Join-Path $serverDir 'build'
$version = '9.0.0'
$appExe = Join-Path $appDir 'build\windows\x64\runner\Release\campuscore_app.exe'

function Write-Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }

if (-not $SkipFlutter) {
  Write-Step "Flutter Windows $Configuration build"
  Push-Location $appDir
  try {
    & flutter build windows --$($Configuration.ToLower())
    if ($LASTEXITCODE -ne 0) { throw "flutter build windows failed with exit code $LASTEXITCODE" }
  }
  finally { Pop-Location }
}

if (-not (Test-Path $appExe)) {
  throw "Desktop build output not found at $appExe. Run without -SkipFlutter."
}

Write-Step 'Go Edge Node build'
$edgeExe = Join-Path $edgeBuildDir 'edge.exe'
if (Get-Command go -ErrorAction SilentlyContinue) {
  if (-not (Test-Path $edgeBuildDir)) { New-Item -ItemType Directory -Path $edgeBuildDir | Out-Null }
  Push-Location $serverDir
  try {
    & go build -trimpath -o (Join-Path $edgeBuildDir 'edge.exe') ./cmd/edge
    if ($LASTEXITCODE -ne 0) { throw "go build ./cmd/edge failed with exit code $LASTEXITCODE" }
  }
  finally { Pop-Location }
  Copy-Item (Join-Path $PSScriptRoot 'install-edge-node.ps1') $edgeBuildDir -Force
} else {
  Write-Warning 'Go toolchain not found: the installer will be built without the Edge Node.'
}

Write-Step 'Inno Setup compile'
$iscc = Get-Command iscc.exe -ErrorAction SilentlyContinue
if (-not $iscc) {
  $candidates = @(
    'C:\Program Files (x86)\Inno Setup 6\ISCC.exe',
    'C:\Program Files\Inno Setup 6\ISCC.exe',
    (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe')
  )
  foreach ($candidate in $candidates) {
    if (Test-Path $candidate) { $iscc = Get-Item $candidate; break }
  }
}

if (-not $iscc) {
  Write-Warning 'Inno Setup (ISCC.exe) not found. Install "Inno Setup 6" to produce the installer.'
  Write-Host "Desktop build is available at $(Split-Path $appExe -Parent)"
  if ($edgeExe -and (Test-Path $edgeExe)) { Write-Host "Edge Node binary is available at $edgeExe" }
  Write-Host 'RESULT: UNSIGNED BUILD, NO INSTALLER (ISCC missing)'
  exit 0
}

$isccPath = if ($iscc -is [System.Management.Automation.CommandInfo]) { $iscc.Source } else { $iscc.FullName }
& $isccPath "/DAppVersion=$version" (Join-Path $PSScriptRoot 'campuscore.iss')
if ($LASTEXITCODE -ne 0) { throw "Inno Setup compile failed with exit code $LASTEXITCODE" }

Write-Host "Installer written to $(Join-Path $repoRoot 'dist')"
Write-Host 'RESULT: UNSIGNED INSTALLER (no certificate configured; signing is an open item)'
