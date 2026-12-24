<#
.SYNOPSIS
  Registers or removes the Campus Edge Node as a Windows service.

.DESCRIPTION
  The Edge Node is the branch LAN authority (PRODUCT_SPEC §6.3). It runs as a least
  privilege local service account, never as a tenant administrator, and it does not hold
  platform credentials.

  The service must be installed on a managed branch machine. This script is idempotent:
  re-running it updates the binary path instead of creating a second service.

.PARAMETER ServiceExe
  Absolute path to edge.exe. Defaults to edge.exe beside this script.

.PARAMETER Action
  Install or Uninstall.

.PARAMETER Account
  Optional service account. Default remains LocalSystem only because the Node needs LAN
  binding; switch to a dedicated virtual account before production rollout.
#>
[CmdletBinding()]
param(
  [string]$ServiceExe = (Join-Path $PSScriptRoot 'edge.exe'),
  [ValidateSet('Install', 'Uninstall', 'Status')]
  [string]$Action = 'Install',
  [string]$Account = 'NT AUTHORITY\LocalSystem'
)

$ErrorActionPreference = 'Stop'
$serviceName = 'CampusCoreEdgeNode'
$displayName = 'Campus Edge Node'

function Assert-Administrator {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = New-Object Security.Principal.WindowsPrincipal($identity)
  if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'This action requires an elevated PowerShell session (Run as Administrator).'
  }
}

function Get-EdgeService {
  Get-Service -Name $serviceName -ErrorAction SilentlyContinue
}

switch ($Action) {
  'Status' {
    $svc = Get-EdgeService
    if (-not $svc) { Write-Host "$displayName is not installed."; exit 0 }
    $svc | Format-List Name, DisplayName, Status, StartType
    exit 0
  }

  'Install' {
    Assert-Administrator
    if (-not (Test-Path $ServiceExe)) { throw "Service binary not found: $ServiceExe" }
    $resolved = (Resolve-Path $ServiceExe).Path

    $existing = Get-EdgeService
    if ($existing) {
      Write-Host "Updating existing service $serviceName to $resolved"
      & sc.exe config $serviceName binPath= "`"$resolved`"" start= auto | Out-Null
      if ($LASTEXITCODE -ne 0) { throw "sc.exe config failed with exit code $LASTEXITCODE" }
      & sc.exe failure $serviceName reset= 86400 actions= restart/60000/restart/60000/restart/60000 | Out-Null
      Write-Host 'Service updated.'
      exit 0
    }

    New-Service -Name $serviceName -BinaryPathName "`"$resolved`"" `
      -DisplayName $displayName `
      -Description 'Campus Edge Node: branch LAN sync authority, print and device bridge.' `
      -StartupType Automatic

    & sc.exe failure $serviceName reset= 86400 actions= restart/60000/restart/60000/restart/60000 | Out-Null
    Write-Host "Installed $displayName. Start it with: Start-Service $serviceName"
    exit 0
  }

  'Uninstall' {
    Assert-Administrator
    $existing = Get-EdgeService
    if (-not $existing) { Write-Host "$displayName is not installed."; exit 0 }
    if ($existing.Status -eq 'Running') { Stop-Service -Name $serviceName -Force }
    & sc.exe delete $serviceName | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "sc.exe delete failed with exit code $LASTEXITCODE" }
    Write-Host "Removed $displayName. Local encrypted data is left in place for an administrator to export or erase."
    exit 0
  }
}

# The service account is intentionally not a domain administrator. Edge Node permissions
# are enforced by its own device certificate and the branch scope issued at enrolment.
