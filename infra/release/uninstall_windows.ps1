<#
.SYNOPSIS
  Removes the CampusCore MSIX package and optionally its local data (AP-02).

.DESCRIPTION
  Local data is kept by default. Data removal needs the typed confirmation
  phrase, a new verified backup archive outside the data path, and logs the
  choice in the device registry.
#>
[CmdletBinding()]
param(
  [string]$PackageName = 'CampusCore.Desktop',
  [string]$DataPath = (Join-Path $env:LOCALAPPDATA 'CampusCore'),
  [switch]$RemoveData,
  [string]$ConfirmRemoveData = '',
  [string]$BackupPath = '',
  [string]$RegistryPath = 'HKCU:\Software\CampusCore\Uninstall'
)

$ErrorActionPreference = 'Stop'
$confirmPhrase = 'REMOVE CAMPUSCORE DATA'
$backupVerified = $false
$dataExisted = Test-Path -LiteralPath $DataPath
$packages = @(Get-AppxPackage -Name $PackageName -ErrorAction SilentlyContinue)

if ($RemoveData) {
  if ($ConfirmRemoveData -ne $confirmPhrase) {
    [Console]::Error.WriteLine("REFUSED: data removal needs the typed confirmation phrase: -ConfirmRemoveData '$confirmPhrase'. Nothing was removed.")
    exit 2
  }
  if ($dataExisted) {
    if (-not $BackupPath) {
      [Console]::Error.WriteLine('REFUSED: data removal needs -BackupPath for a verified backup. Nothing was removed.')
      exit 2
    }
    if (Test-Path -LiteralPath $BackupPath) {
      [Console]::Error.WriteLine("REFUSED: backup path already exists: $BackupPath")
      exit 2
    }
    $fullData = [IO.Path]::GetFullPath($DataPath).TrimEnd('\', '/')
    $fullBackup = [IO.Path]::GetFullPath($BackupPath)
    if ($fullBackup -eq $fullData -or $fullBackup.StartsWith($fullData + [IO.Path]::DirectorySeparatorChar)) {
      [Console]::Error.WriteLine('REFUSED: backup path must be outside the data path. Nothing was removed.')
      exit 2
    }
    $backupDir = Split-Path -Parent $fullBackup
    if ($backupDir -and -not (Test-Path -LiteralPath $backupDir)) {
      New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    }
    try {
      Add-Type -AssemblyName System.IO.Compression.FileSystem
      Compress-Archive -LiteralPath $DataPath -DestinationPath $BackupPath -Force
      $archive = [System.IO.Compression.ZipFile]::OpenRead($BackupPath)
      try {
        $archivedNames = @($archive.Entries |
          ForEach-Object { $_.FullName -replace '\\', '/' } |
          Where-Object { -not $_.EndsWith('/') } |
          Sort-Object)
      } finally {
        $archive.Dispose()
      }
      $leaf = Split-Path -Leaf $fullData
      $archivedNames = @($archivedNames | ForEach-Object {
        if ($_.StartsWith("$leaf/")) { $_.Substring($leaf.Length + 1) } else { $_ }
      } | Sort-Object)
      $expectedNames = @(Get-ChildItem -LiteralPath $DataPath -Recurse -File |
        ForEach-Object {
          $_.FullName.Substring($fullData.Length).TrimStart('\', '/') -replace '\\', '/'
        } |
        Sort-Object)
      if (Compare-Object -ReferenceObject $expectedNames -DifferenceObject $archivedNames) {
        throw 'archive file list does not match the data files'
      }
      $backupVerified = $true
    } catch {
      if (Test-Path -LiteralPath $BackupPath) {
        Remove-Item -LiteralPath $BackupPath -Force -ErrorAction SilentlyContinue
      }
      [Console]::Error.WriteLine("REFUSED: backup verification failed. App and data were not removed. $($_.Exception.Message)")
      exit 2
    }
  }
}

foreach ($package in $packages) {
  if ($package) {
    Remove-AppxPackage -Package $package.PackageFullName -ErrorAction Stop
  }
}
if ($RemoveData) {
  if (Test-Path -LiteralPath $DataPath) { Remove-Item -LiteralPath $DataPath -Recurse -Force }
  # MSIX package data container for this package family, when present.
  $family = ($packages | Select-Object -First 1).PackageFamilyName
  if ($family) {
    $container = Join-Path $env:LOCALAPPDATA "Packages\$family"
    if (Test-Path -LiteralPath $container) { Remove-Item -LiteralPath $container -Recurse -Force }
  }
  $choice = 'removed'
  Write-Host 'CampusCore uninstalled and local data removed.'
} else {
  $choice = 'keep'
  Write-Host 'CampusCore uninstalled. Local data was kept at the requested data path.'
}

New-Item -Path $RegistryPath -Force | Out-Null
New-ItemProperty -Path $RegistryPath -Name 'DataChoice' -Value $choice -PropertyType String -Force | Out-Null
New-ItemProperty -Path $RegistryPath -Name 'BackupPath' -Value $BackupPath -PropertyType String -Force | Out-Null
New-ItemProperty -Path $RegistryPath -Name 'BackupVerified' -Value ([int]$backupVerified) -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $RegistryPath -Name 'DataExisted' -Value ([int]$dataExisted) -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $RegistryPath -Name 'LoggedAtUtc' -Value ((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')) -PropertyType String -Force | Out-Null
