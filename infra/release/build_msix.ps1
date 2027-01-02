<#
.SYNOPSIS
  Builds a signed CampusCore MSIX for Windows (AP-01, FAM-25).

.DESCRIPTION
  Refuses to build when the signing certificate secrets are missing. The PFX is
  imported from the CI secret into the temporary user store, used for signing
  and removed in a finally block. No certificate, password or thumbprint is
  written into the repository.
#>
[CmdletBinding()]
param(
  [string]$Configuration = 'Release',
  [string]$Version = '9.0.0'
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$appDir = Join-Path $repoRoot 'apps\campuscore'
$distDir = Join-Path $repoRoot 'dist'
$stageDir = Join-Path $repoRoot 'build\msix\stage'
$manifestTemplate = Join-Path $PSScriptRoot 'windows\AppxManifest.template.xml'
$msixPath = Join-Path $distDir 'CampusCore.msix'
$evidencePath = Join-Path $distDir 'release-evidence-windows.json'

if (-not $env:WINDOWS_CERTIFICATE_PFX_BASE64 -or -not $env:WINDOWS_CERTIFICATE_PASSWORD) {
  [Console]::Error.WriteLine('REFUSED: unsigned artefact. Set WINDOWS_CERTIFICATE_PFX_BASE64 and WINDOWS_CERTIFICATE_PASSWORD as CI secrets.')
  exit 2
}

$tempPfx = Join-Path $env:RUNNER_TEMP 'campuscore-signing.pfx'
$tempPem = Join-Path $env:RUNNER_TEMP 'campuscore-signing.pem'
$cert = $null
try {
  [IO.File]::WriteAllBytes($tempPfx, [Convert]::FromBase64String($env:WINDOWS_CERTIFICATE_PFX_BASE64))
  $securePassword = ConvertTo-SecureString $env:WINDOWS_CERTIFICATE_PASSWORD -AsPlainText -Force
  $imported = Import-PfxCertificate -FilePath $tempPfx -CertStoreLocation 'Cert:\CurrentUser\My' -Password $securePassword
  if (-not $imported -or -not $imported.Thumbprint) { throw 'The signing certificate could not be imported.' }
  $cert = $imported
  $pemBody = [Convert]::ToBase64String($cert.RawData, [Base64FormattingOptions]::InsertLineBreaks)
  $certificatePem = "-----BEGIN CERTIFICATE-----`n$pemBody`n-----END CERTIFICATE-----`n"
  Set-Content -Path $tempPem -Value $certificatePem -Encoding ASCII -NoNewline
  & python (Join-Path $repoRoot 'infra\release\release_gate.py') --check-cert $tempPem
  if ($LASTEXITCODE -ne 0) { throw 'REFUSED: signing certificate expired or expires too soon.' }
  $subject = $cert.Subject.Replace('"', '')

  Push-Location $appDir
  try {
    & flutter build windows --$($Configuration.ToLower())
    if ($LASTEXITCODE -ne 0) { throw "flutter build windows failed with exit code $LASTEXITCODE" }
  } finally { Pop-Location }

  $releaseDir = Join-Path $appDir 'build\windows\x64\runner\Release'
  if (-not (Test-Path $releaseDir)) { throw "Windows build output not found at $releaseDir" }
  if (Test-Path $stageDir) { Remove-Item -Recurse -Force $stageDir }
  New-Item -ItemType Directory -Path $stageDir | Out-Null
  Copy-Item -Recurse -Force (Join-Path $releaseDir '*') $stageDir

  # MSIX requires the manifest image assets. Copy the repository brand icons
  # rather than committing duplicate binaries in the staging folder.
  $assetsDir = Join-Path $stageDir 'Assets'
  New-Item -ItemType Directory -Path $assetsDir -Force | Out-Null
  $brandDir = Join-Path $repoRoot 'design\brand\png'
  Copy-Item -Force (Join-Path $brandDir 'campuscore-icon-256.png') (Join-Path $assetsDir 'StoreLogo.png')
  Copy-Item -Force (Join-Path $brandDir 'campuscore-icon-256.png') (Join-Path $assetsDir 'Square150x150Logo.png')
  Copy-Item -Force (Join-Path $brandDir 'campuscore-icon-64.png') (Join-Path $assetsDir 'Square44x44Logo.png')

  $manifest = Get-Content -Raw $manifestTemplate
  $manifest = $manifest.Replace('{{PUBLISHER}}', [Security.SecurityElement]::Escape($subject))
  $manifest = $manifest.Replace('{{VERSION}}', $Version)
  Set-Content -Path (Join-Path $stageDir 'AppxManifest.xml') -Value $manifest -Encoding UTF8

  $makeAppx = Get-Command makeappx.exe -ErrorAction SilentlyContinue
  if (-not $makeAppx) {
    $sdkMakeAppx = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Recurse -Filter makeappx.exe -ErrorAction SilentlyContinue |
      Where-Object { $_.FullName -match 'x64' } | Select-Object -First 1
    if ($sdkMakeAppx) { $makeAppx = $sdkMakeAppx.FullName }
  }
  if (-not $makeAppx) { throw 'makeappx.exe was not found. Install the Windows 10/11 SDK.' }
  $makeAppxPath = if ($makeAppx -is [System.Management.Automation.CommandInfo]) { $makeAppx.Source } else { $makeAppx }
  New-Item -ItemType Directory -Path $distDir -Force | Out-Null
  & $makeAppxPath pack /d $stageDir /p $msixPath /o
  if ($LASTEXITCODE -ne 0) { throw "makeappx failed with exit code $LASTEXITCODE" }

  $signTool = Get-Command signtool.exe -ErrorAction SilentlyContinue
  if (-not $signTool) {
    $sdkSignTool = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Recurse -Filter signtool.exe -ErrorAction SilentlyContinue |
      Where-Object { $_.FullName -match 'x64' } | Select-Object -First 1
    if ($sdkSignTool) { $signTool = $sdkSignTool.FullName }
  }
  if (-not $signTool) { throw 'signtool.exe was not found. Install the Windows 10/11 SDK.' }
  $signToolPath = if ($signTool -is [System.Management.Automation.CommandInfo]) { $signTool.Source } else { $signTool }
  & $signToolPath sign /fd SHA256 /sha1 $cert.Thumbprint /tr 'http://timestamp.digicert.com' /td SHA256 $msixPath
  if ($LASTEXITCODE -ne 0) { throw "signtool failed with exit code $LASTEXITCODE" }

  $signature = Get-AuthenticodeSignature -FilePath $msixPath
  if ($signature.Status -ne 'Valid') {
    throw "REFUSED: unsigned artefact. Signature status is $($signature.Status)."
  }
  $evidence = [ordered]@{
    platform = 'windows-msix'
    artefact = 'dist/CampusCore.msix'
    signature = 'valid'
    signer = $cert.Subject
    sha256 = (Get-FileHash -Algorithm SHA256 $msixPath).Hash.ToLowerInvariant()
  }
  $evidence | ConvertTo-Json | Set-Content -Path $evidencePath -Encoding UTF8
  Write-Host "SIGNED MSIX written to $msixPath"
}
finally {
  if (Test-Path $tempPfx) { Remove-Item -Force $tempPfx }
  if (Test-Path $tempPem) { Remove-Item -Force $tempPem }
  if ($cert) { Remove-Item -Path "Cert:\CurrentUser\My\$($cert.Thumbprint)" -ErrorAction SilentlyContinue }
}
