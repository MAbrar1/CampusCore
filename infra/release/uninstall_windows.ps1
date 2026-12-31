<#
.SYNOPSIS
  Removes the CampusCore MSIX package and optionally its local data (AP-02).
#>
[CmdletBinding()]
param(
  [string]$PackageName = 'CampusCore.Desktop',
  [string]$DataPath = (Join-Path $env:LOCALAPPDATA 'CampusCore'),
  [switch]$RemoveData
)

$ErrorActionPreference = 'Stop'
$packages = Get-AppxPackage -Name $PackageName -ErrorAction SilentlyContinue
foreach ($package in @($packages)) {
  if ($package) {
    Remove-AppxPackage -Package $package.PackageFullName -ErrorAction Stop
  }
}
if ($RemoveData) {
  if (Test-Path $DataPath) { Remove-Item -Recurse -Force $DataPath }
  # MSIX package data container for this package family, when present.
  $family = ($packages | Select-Object -First 1).PackageFamilyName
  if ($family) {
    $container = Join-Path $env:LOCALAPPDATA "Packages\$family"
    if (Test-Path $container) { Remove-Item -Recurse -Force $container }
  }
  Write-Host 'CampusCore uninstalled and local data removed.'
} else {
  Write-Host 'CampusCore uninstalled. Local data was kept at the requested data path.'
}
