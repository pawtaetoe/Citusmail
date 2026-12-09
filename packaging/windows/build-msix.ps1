# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

<#
.SYNOPSIS
Packs the Windows release build into an MSIX for the Microsoft Store.

.DESCRIPTION
Run from anywhere after `flutter build windows --release` (in app/):

  pwsh packaging/windows/build-msix.ps1

The package identity defaults to the Store product's (below); pass
-IdentityName, -Publisher or -PublisherDisplayName to override one.

Writes build/packages/citusmail-<version>.msix (x64), unsigned: the Store
signs what it publishes. With -TestCertificateDir, also writes a copy
signed with a throwaway self-signed certificate made for this run, and
that certificate's public part (.cer), for installing by hand on a test
machine. The private key never leaves the runner's certificate store and
is deleted at the end.

Uses only the Windows SDK (MakePri, MakeAppx, SignTool) and the Visual
C++ runtime of the Visual Studio that built the app; nothing is
downloaded. The identity values come from Partner Center (see
docs/microsoft-store.md); the version from app/pubspec.yaml, 0.6.11+39
becoming 0.6.11.0 (the Store needs the fourth number to be 0).
#>
[CmdletBinding()]
param(
  # The package identity Partner Center gave the reserved "Citusmail"
  # product (Product management > Product identity). Public: it is in
  # every package's manifest. CI can override each with a repository
  # variable (MSSTORE_IDENTITY_NAME, MSSTORE_PUBLISHER,
  # MSSTORE_PUBLISHER_DISPLAY_NAME).
  [string] $IdentityName = 'fluminaris.citusmail',
  [string] $Publisher = 'CN=3B4BC1FC-2374-4DCE-BCCE-EC29503C4781',
  [string] $PublisherDisplayName = 'fluminaris',
  # The Flutter release build to pack, relative to the repository root.
  [string] $Build = 'app\build\windows\x64\runner\Release',
  [string] $OutDir = 'build\packages',
  [string] $TestCertificateDir = '',
  # The Windows SDK whose tools are used; the newest installed one if
  # this one is missing.
  [string] $SdkVersion = '10.0.26100.0'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $root

function Invoke-Tool {
  param([string] $Tool, [string[]] $Arguments)
  & $Tool @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "$(Split-Path -Leaf $Tool) failed with exit code $LASTEXITCODE"
  }
}

function Find-SdkTool([string] $Name) {
  $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
  $preferred = Join-Path $kits "$SdkVersion\x64\$Name"
  if (Test-Path $preferred) { return $preferred }
  $newest = Get-ChildItem $kits -Directory |
    Where-Object { $_.Name -match '^10\.\d+\.\d+\.\d+$' -and (Test-Path (Join-Path $_.FullName "x64\$Name")) } |
    Sort-Object { [version] $_.Name } -Descending |
    Select-Object -First 1
  if (-not $newest) { throw "$Name not found in any Windows 10 SDK under $kits" }
  Write-Warning "Windows SDK $SdkVersion not found; using $Name from $($newest.Name)"
  return Join-Path $newest.FullName "x64\$Name"
}

# --- Inputs ------------------------------------------------------------------
# Package/Identity/Name: letters, digits, dots and hyphens, 3 to 50.
if ($IdentityName -notmatch '^[A-Za-z0-9.-]{3,50}$') {
  throw 'the identity name must be Package/Identity/Name from Partner Center (letters, digits, dots, hyphens)'
}
if ($Publisher -notmatch '^CN=') {
  throw 'the publisher must be Package/Identity/Publisher from Partner Center (it starts with CN=)'
}
if ([string]::IsNullOrWhiteSpace($PublisherDisplayName)) {
  throw 'the publisher display name is empty'
}

$line = Select-String -Path 'app\pubspec.yaml' -Pattern '^version:\s*(\d+)\.(\d+)\.(\d+)(\+\d+)?\s*$' |
  Select-Object -First 1
if (-not $line) { throw 'app/pubspec.yaml has no "version: x.y.z+n" line' }
$parts = 1..3 | ForEach-Object { [int] $line.Matches[0].Groups[$_].Value }
if ($parts | Where-Object { $_ -gt 65535 }) { throw 'each part of an MSIX version must be at most 65535' }
$version = $parts -join '.'
$msixVersion = "$version.0"
Write-Host "Citusmail $version, MSIX version $msixVersion, package $IdentityName ($Publisher)"

# --- The package's files -----------------------------------------------------
$work = Join-Path $root 'build\msix'
if (Test-Path $work) { Remove-Item $work -Recurse -Force }
$layout = Join-Path $work 'layout'
New-Item -ItemType Directory -Path $layout | Out-Null

$release = Join-Path $root $Build
if (-not (Test-Path (Join-Path $release 'citusmail.exe'))) {
  throw "no citusmail.exe in ${release}; run flutter build windows --release first"
}
Copy-Item -Path (Join-Path $release '*') -Destination $layout -Recurse
# The app reads the embedding model from here, next to the executable
# (lib/src/services/embedding_model.dart); make sure it is packed.
$model = Join-Path $layout 'data\flutter_assets\assets\models\mail-embed-54k-256d.bin'
if (-not (Test-Path $model)) { throw "the embedding model is missing from the build ($model)" }

# The Visual C++ runtime the app was built against, next to the executable
# (app-local), so the package runs on a PC without the redistributable,
# and never with an older runtime than its compiler's.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'Visual Studio with the C++ tools not found' }
$redist = Get-ChildItem (Join-Path $vs 'VC\Redist\MSVC') -Directory |
  Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
  Sort-Object { [version] $_.Name } -Descending |
  ForEach-Object { Get-ChildItem (Join-Path $_.FullName 'x64') -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue } |
  Select-Object -First 1
if (-not $redist) { throw 'Visual C++ runtime (Microsoft.VC*.CRT, x64) not found' }
Write-Host "Visual C++ runtime from $($redist.FullName)"
Get-ChildItem $redist.FullName -Include 'msvcp140*.dll', 'vcruntime140*.dll' -File -Recurse |
  Where-Object { -not (Test-Path (Join-Path $layout $_.Name)) } |
  Copy-Item -Destination $layout

Copy-Item -Path 'packaging\windows\msix\Assets' -Destination (Join-Path $layout 'Assets') -Recurse

# The manifest, with the identity filled in (escaped for XML).
function ConvertTo-XmlText([string] $Text) { [System.Security.SecurityElement]::Escape($Text) }
$manifest = Get-Content -Raw -Path 'packaging\windows\msix\AppxManifest.xml'
$manifest = $manifest.Replace('@IDENTITY_NAME@', (ConvertTo-XmlText $IdentityName))
$manifest = $manifest.Replace('@PUBLISHER@', (ConvertTo-XmlText $Publisher))
$manifest = $manifest.Replace('@PUBLISHER_DISPLAY_NAME@', (ConvertTo-XmlText $PublisherDisplayName))
$manifest = $manifest.Replace('@VERSION@', $msixVersion)
if ($manifest -match '@[A-Z_]+@') { throw "unfilled value in the manifest: $($Matches[0])" }
[void] [xml] $manifest
$utf8 = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText((Join-Path $layout 'AppxManifest.xml'), $manifest, $utf8)

# resources.pri: lets Windows pick the logo for each scale and size. Made
# from the manifest and the logos only, so the app's own files (DLLs,
# flutter_assets) are never indexed as resources.
$makepri = Find-SdkTool 'makepri.exe'
$pri = Join-Path $work 'pri'
New-Item -ItemType Directory -Path $pri | Out-Null
Copy-Item -Path (Join-Path $layout 'AppxManifest.xml') -Destination $pri
Copy-Item -Path (Join-Path $layout 'Assets') -Destination (Join-Path $pri 'Assets') -Recurse
$priConfig = Join-Path $work 'priconfig.xml'
Invoke-Tool $makepri @('createconfig', '/cf', $priConfig, '/dq', 'en-US', '/pv', '10.0.0', '/o')
Invoke-Tool $makepri @('new', '/pr', $pri, '/cf', $priConfig, '/mn', (Join-Path $pri 'AppxManifest.xml'), '/of', (Join-Path $layout 'resources.pri'), '/o')

# --- Pack --------------------------------------------------------------------
$out = Join-Path $root $OutDir
New-Item -ItemType Directory -Path $out -Force | Out-Null
$msix = Join-Path $out "citusmail-$version.msix"
$makeappx = Find-SdkTool 'makeappx.exe'
Invoke-Tool $makeappx @('pack', '/d', $layout, '/p', $msix, '/o')
Write-Host "Wrote $msix (unsigned, for the Store)"

# --- Optional: a test-signed copy for installing by hand ---------------------
# Never fails the build: the unsigned package above is what matters.
if ($TestCertificateDir) {
  $cert = $null
  try {
    $signtool = Find-SdkTool 'signtool.exe'
    $testDir = Join-Path $root $TestCertificateDir
    New-Item -ItemType Directory -Path $testDir -Force | Out-Null
    # The certificate's subject must be the manifest's Publisher.
    $cert = New-SelfSignedCertificate -Type Custom -Subject $Publisher `
      -KeyUsage DigitalSignature -KeyExportPolicy NonExportable `
      -FriendlyName 'Citusmail MSIX test signing (throwaway)' `
      -CertStoreLocation 'Cert:\CurrentUser\My' -NotAfter (Get-Date).AddDays(90) `
      -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
    $signed = Join-Path $testDir "citusmail-$version-test-signed.msix"
    Copy-Item -Path $msix -Destination $signed -Force
    Invoke-Tool $signtool @('sign', '/fd', 'SHA256', '/s', 'My', '/sha1', $cert.Thumbprint, $signed)
    Export-Certificate -Cert $cert -FilePath (Join-Path $testDir "citusmail-$version-test.cer") | Out-Null
    Write-Host "Wrote $signed and its certificate (test only)"
  } catch {
    Write-Host "::warning::No test-signed MSIX: $($_.Exception.Message)"
  } finally {
    if ($cert) { Remove-Item -Path "Cert:\CurrentUser\My\$($cert.Thumbprint)" -DeleteKey -ErrorAction SilentlyContinue }
  }
}
