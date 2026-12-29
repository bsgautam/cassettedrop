# FUTURE-ONLY Microsoft Store MSIX packaging staging. Not invoked by current builds.
# This script never signs, installs, submits, reserves identity, registers an
# account or accepts legal terms. It intentionally refuses ordinary NSIS builds.
[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][string]$IdentityName,
  [Parameter(Mandatory=$true)][string]$Publisher,
  [Parameter(Mandatory=$true)][string]$PublisherDisplayName,
  [Parameter(Mandatory=$true)][string]$DisplayName,
  [Parameter(Mandatory=$true)][string]$Version,
  [Parameter(Mandatory=$true)][string]$MaxVersionTested,
  [Parameter(Mandatory=$true)][string]$ExpectedSourceCommit,
  [Parameter(Mandatory=$true)][string]$VerifiedPayloadDirectory,
  [Parameter(Mandatory=$true)][string]$StoreBuildEvidence,
  [Parameter(Mandatory=$true)][string]$MakeAppxPath,
  [Parameter(Mandatory=$true)][string]$OutputDirectory,
  [switch]$ConfirmPartnerCenterIdentity,
  [switch]$BuildReviewOnly
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest

# Invoke only already-validated local native executables. Avoid the automatic
# LASTEXITCODE variable and early-terminated native output pipelines, which
# can be unset under StrictMode. ArgumentList preserves spaces without shell
# interpolation. Await both streams to avoid pipe-buffer deadlock.
function Invoke-ReviewedNative([string]$Executable,[string[]]$Arguments,[int]$TimeoutMilliseconds) {
  if (!(Test-Path -LiteralPath $Executable -PathType Leaf) -or $TimeoutMilliseconds -le 0) {
    throw 'Reviewed local native executable unavailable.'
  }
  $psi=[Diagnostics.ProcessStartInfo]::new()
  $psi.FileName=$Executable
  $psi.UseShellExecute=$false
  $psi.RedirectStandardOutput=$true
  $psi.RedirectStandardError=$true
  $psi.CreateNoWindow=$true
  foreach($argument in $Arguments){[void]$psi.ArgumentList.Add($argument)}
  $process=[Diagnostics.Process]::new()
  $process.StartInfo=$psi
  try {
    if (!$process.Start()){throw 'Reviewed native process did not start.'}
    $stdout=$process.StandardOutput.ReadToEndAsync()
    $stderr=$process.StandardError.ReadToEndAsync()
    if (!$process.WaitForExit($TimeoutMilliseconds)) {
      try {$process.Kill($true)} catch {if (!$process.HasExited){throw}}
      if (!$process.WaitForExit(5000)){throw 'Timed-out native process did not terminate.'}
      throw 'Reviewed native process timed out.'
    }
    # A real exited process yields authoritative ExitCode. Missing stream
    # completion is also a failure, never a successful exit assumption.
    if (![Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout,$stderr),5000)) {
      throw 'Native process output pipes did not close.'
    }
    return @{ExitCode=$process.ExitCode;Stdout=$stdout.GetAwaiter().GetResult();Stderr=$stderr.GetAwaiter().GetResult()}
  } finally {$process.Dispose()}
}


if (-not $ConfirmPartnerCenterIdentity) {
  throw 'Obtain the exact Product identity fields from the owner; no invented or test publisher.'
}
function Check-QuadVersion([string]$Value, [bool]$Store) {
  if ($Value -cnotmatch '^(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})$') { throw 'Expected a canonical four-part version.' }
  $parts = $Value.Split('.')
  foreach ($part in $parts) { if ([int]$part -gt 65535) { throw 'Version component exceeds 65535.' } }
  if ($Store -and $parts[3] -ne '0') { throw 'Store-submitted package revision must be zero.' }
}
Check-QuadVersion $Version $true
Check-QuadVersion $MaxVersionTested $false
if ([version]$MaxVersionTested -lt [version]'10.0.19041.0') { throw 'Validated Windows version is below proposed target minimum.' }
if ($IdentityName -cnotmatch '^[A-Za-z0-9.-]{3,50}$') { throw 'Invalid Partner Center Identity Name format.' }
foreach ($value in @($IdentityName,$Publisher,$PublisherDisplayName,$DisplayName)) {
  if ([string]::IsNullOrWhiteSpace($value) -or $value -ne $value.Trim() -or $value -match '[\x00-\x1f\x7f]' -or $value -match '__PARTNER_CENTER_') { throw 'Exact non-placeholder identity text is required.' }
}
if ($Publisher -notmatch '(?i)(^|,\s*)CN=' -or $Publisher -match '2\.25\.311729368913984317654407730594956997722') {
  throw 'Use the exact Partner Center publisher, not a test or unsigned-sideload marker.'
}
if ($ExpectedSourceCommit -cnotmatch '^[a-f0-9]{40}$') { throw 'Expected full reviewed Git commit.' }

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$payload = (Resolve-Path -LiteralPath $VerifiedPayloadDirectory).ProviderPath.TrimEnd('\')
$evidencePath = (Resolve-Path -LiteralPath $StoreBuildEvidence).ProviderPath
$destination = [IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path -LiteralPath $destination) { throw 'Output must be a new non-existing staging directory.' }
if ($destination.StartsWith($payload+'\',[StringComparison]::OrdinalIgnoreCase) -or $destination -eq $payload) {
  throw 'Output must not be in or replace the verified payload.'
}
if ($evidencePath.StartsWith($payload+'\',[StringComparison]::OrdinalIgnoreCase)) {
  throw 'Keep build evidence separate from the distributable payload.'
}

# The build/test pipeline, not this packager, generates this evidence. The
# evidence is not a signature: review provenance and CI result before relying on it.
$e = Get-Content -LiteralPath $evidencePath -Raw | ConvertFrom-Json
if($BuildReviewOnly){
  if($e.schema -ne 1 -or $e.channel -cne 'microsoft-store-review-only' -or $e.architecture -cne 'x64' -or
    $e.sourceCommit -cne $ExpectedSourceCommit -or $e.storeBuildFlag -cne 'CASSETTEDROP_STORE_BUILD=true' -or
    $e.nativeGatePassed -ne $true -or $e.publicLicensingCleared -ne $false -or $e.packagingAuthorized -ne $false){
    throw 'Review-only packaging requires exact unapproved Store-specific raw payload inventory'
  }
  if($e.observedRunnerOsVersion -cne $MaxVersionTested){throw 'Review MaxVersionTested must match observed runner OS, not a compatibility claim'}
  if(!$e.vclibsFrameworkEvidence){throw 'Actual installed Microsoft VCLibs Desktop retail SDK evidence missing'}
  $reviewFramework=$e.vclibsFrameworkEvidence
  $vclibsIdentity=$reviewFramework.identity;$vclibsPublisher=$reviewFramework.publisher;$vclibsMinVersion=$reviewFramework.minVersion
  if($reviewFramework.manifestSha256 -cnotmatch '^[a-f0-9]{64}$'){throw 'Review framework SDK manifest hash missing'}
}else{
  if ($e.schema -ne 1 -or $e.channel -cne 'microsoft-store' -or $e.architecture -cne 'x64' -or
      $e.sourceCommit -cne $ExpectedSourceCommit -or $e.storeBuildFlag -cne 'CASSETTEDROP_STORE_BUILD=true' -or
      $e.storeUpdaterDisabled -ne $true -or $e.nativeGatePassed -ne $true -or
      $e.storeVariantRuntimePassed -ne $true -or $e.noticeAuditPassed -ne $true -or
      $e.vclibsFrameworkReviewed -ne $true -or $e.codecRightsReviewPassed -ne $true) {
    throw 'No audited Store-specific native payload evidence. Do not package the ordinary updater-enabled release.'
  }
  $vclibsIdentity=$e.vclibsIdentity;$vclibsPublisher=$e.vclibsPublisher;$vclibsMinVersion=$e.vclibsMinVersion
  foreach($h in @($e.vclibsManifestSha256,$e.vclibsRetailX64Sha256,$e.webrtcLicenseReportSha256,$e.codecRightsEvidenceSha256)){
    if($h -cnotmatch '^[a-f0-9]{64}$'){throw 'Missing exact native licensing/framework review evidence hash'}
  }
  if ($e.validatedWindowsVersion -cne $MaxVersionTested) { throw 'MaxVersionTested does not match runtime evidence.' }
}
$frameworkPublisher='CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
if($vclibsIdentity -cne 'Microsoft.VCLibs.140.00.UWPDesktop' -or $vclibsPublisher -cne $frameworkPublisher){throw 'Expected verified Microsoft VCLibs Desktop retail framework identity'}
Check-QuadVersion $vclibsMinVersion $false
if ($e.packageVersion -cne $Version) { throw 'MSIX version must match reviewed build evidence.' }
if ((Get-Item -LiteralPath $payload).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Payload cannot be a reparse point.' }

$inventory = @{}
foreach ($entry in @($e.files)) {
  $relative = [string]$entry.path
  if ($relative -notmatch '^[^/\\:]+(?:/[^/\\:]+)*$' -or $relative.Split('/') -contains '..' -or
      $relative.Split('/') -contains '.' -or $relative -match '[\x00-\x1f<>|"*?]') { throw 'Unsafe evidence file path.' }
  if ($inventory.ContainsKey($relative) -or [string]$entry.sha256 -cnotmatch '^[a-f0-9]{64}$' -or
      [long]$entry.size -lt 0) { throw 'Invalid or duplicate file inventory entry.' }
  $inventory[$relative] = $entry
}
$items = @(Get-ChildItem -LiteralPath $payload -Force -Recurse)
if ($items | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }) { throw 'Payload contains a reparse point.' }
$files = @($items | Where-Object { -not $_.PSIsContainer })
if ($files.Count -eq 0 -or $files.Count -ne $inventory.Count) { throw 'Payload inventory differs from verified evidence.' }

function Check-X64Pe([string]$Path) {
  $stream = [IO.File]::OpenRead($Path)
  try {
    $reader = [IO.BinaryReader]::new($stream)
    if ($stream.Length -lt 64 -or $reader.ReadUInt16() -ne 0x5A4D) { throw 'Invalid PE header.' }
    $stream.Position=0x3C
    $offset=$reader.ReadInt32()
    if ($offset -lt 0 -or $offset + 6 -gt $stream.Length) { throw 'Invalid PE offset.' }
    $stream.Position=$offset
    if ($reader.ReadUInt32() -ne 0x00004550 -or $reader.ReadUInt16() -ne 0x8664) { throw 'Expected x64 PE binary.' }
  } finally { $stream.Dispose() }
}
foreach ($file in $files) {
  $relative = $file.FullName.Substring($payload.Length+1).Replace('\','/')
  if (-not $inventory.ContainsKey($relative)) { throw 'Unlisted payload file.' }
  if ($relative -match '^(?i:AppxManifest\.xml|AppxBlockMap\.xml|AppxSignature\.p7x|Assets/)' -or
      $relative -match '(?i)(\.msix(bundle)?|\.appx(bundle)?|\.msi|\.msixupload|\.pfx|\.p12|\.cer|\.key)$' -or
      $relative -match '(?i)(^|/)(\.env[^/]*|StoreBuildEvidence\.json|uninstall[^/]*|[^/]*setup\.exe)$') {
    throw 'Unexpected installer, signing material or reserved MSIX payload path.'
  }
  if($file.Name -match '(?i)^(msvcp140.*|vcruntime140.*|concrt140|vccorlib140|ucrtbase)\.dll$'){throw 'App-local CRT prohibited in reviewed Store framework payload'}
  if ($file.Extension -ieq '.exe' -and $relative -cne 'CassetteDrop.exe') { throw 'Only the verified native app executable is allowed.' }
  if ($file.Extension -ieq '.exe' -or $file.Extension -ieq '.dll') { Check-X64Pe $file.FullName }
  $expected=$inventory[$relative]
  if ($file.Length -ne [long]$expected.size -or (Get-FileHash -Algorithm SHA256 -LiteralPath $file.FullName).Hash.ToLowerInvariant() -cne $expected.sha256) {
    throw 'Payload bytes differ from audited inventory.'
  }
}
foreach ($required in @('CassetteDrop.exe','flutter_windows.dll','data/app.so','LICENSE.txt','THIRD_PARTY_NOTICES.txt',
                        'data/flutter_assets/assets/third_party_notices.txt')) {
  if (-not $inventory.ContainsKey($required)) { throw "Missing required native payload component: $required" }
}
if (-not ($files | Where-Object { $_.Name -like '*webrtc*.dll' })) { throw 'Missing actual native WebRTC dependency.' }
if(!$BuildReviewOnly){if(-not $inventory.ContainsKey('WEBRTC-Windows-LICENSES.txt') -or (Get-FileHash -LiteralPath (Join-Path $payload 'WEBRTC-Windows-LICENSES.txt') -Algorithm SHA256).Hash.ToLowerInvariant() -cne $e.webrtcLicenseReportSha256){throw 'Windows native WebRTC target license report mismatch'}}
$appVersion=(Get-Item -LiteralPath (Join-Path $payload 'CassetteDrop.exe')).VersionInfo
if($appVersion.ProductName -cne 'CassetteDrop' -or $appVersion.InternalName -cne 'CassetteDrop' -or $appVersion.OriginalFilename -cne 'CassetteDrop.exe' -or $appVersion.ProductVersion -cne ($Version.Substring(0,$Version.LastIndexOf('.')))){throw 'Native PE metadata differs from reviewed Store version'}
$projectLicense = Join-Path $repoRoot 'LICENSE'
if ((Get-FileHash -LiteralPath $projectLicense).Hash -ne (Get-FileHash -LiteralPath (Join-Path $payload 'LICENSE.txt')).Hash) {
  throw 'Project MIT attribution differs from source.'
}
if ((Get-FileHash -LiteralPath (Join-Path $payload 'THIRD_PARTY_NOTICES.txt')).Hash -ne
    (Get-FileHash -LiteralPath (Join-Path $payload 'data\flutter_assets\assets\third_party_notices.txt')).Hash) {
  throw 'Dependency notices differ from resolved Flutter notices.'
}

$makeappx=(Resolve-Path -LiteralPath $MakeAppxPath).ProviderPath
$kitsRoot=(Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Windows Kits\10\bin').TrimEnd('\')
if (-not $makeappx.StartsWith($kitsRoot+'\',[StringComparison]::OrdinalIgnoreCase) -or
    [IO.Path]::GetFileName($makeappx) -ine 'makeappx.exe') {
  throw 'Use the installed official Windows SDK MakeAppx.exe, not a downloaded arbitrary binary.'
}

# Only generate from the original transparent, high-resolution repository PNG.
$logoSource=Join-Path $repoRoot 'dist\icon-512.png'
$git=(Get-Command git.exe -ErrorAction Stop).Source
$gitResult=Invoke-ReviewedNative $git @('hash-object','--',$logoSource) 30000
$logoBlob=$gitResult.Stdout.Trim()
if ($gitResult.ExitCode -ne 0 -or $logoBlob -cne '64424cec56194c66fb662960540ce6d344b8f0d7') {
  throw 'Logo source does not match the approved original 512px cassette asset.'
}

[void](New-Item -ItemType Directory -Path $destination)
$stage=Join-Path $destination 'payload-msix'
[void](New-Item -ItemType Directory -Path $stage)
foreach ($file in $files) {
  $relative=$file.FullName.Substring($payload.Length+1).Replace('\','/')
  $target=Join-Path $stage ($relative.Replace('/','\'))
  [void](New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($target)) -Force)
  Copy-Item -LiteralPath $file.FullName -Destination $target
  if ((Get-FileHash -Algorithm SHA256 -LiteralPath $target).Hash.ToLowerInvariant() -cne $inventory[$relative].sha256) {
    throw 'Staged file bytes differ from audited payload.'
  }
}

$assets=Join-Path $stage 'Assets'
[void](New-Item -ItemType Directory -Path $assets)
Add-Type -AssemblyName System.Drawing
$source=[Drawing.Image]::FromFile($logoSource)
try {
  if ($source.Width -ne 512 -or $source.Height -ne 512 -or
      $source.RawFormat.Guid -ne [Drawing.Imaging.ImageFormat]::Png.Guid) { throw 'Approved logo must be the real 512x512 PNG.' }
  function Save-SquarePng([int]$Size,[string]$Name) {
    $bitmap=[Drawing.Bitmap]::new($Size,$Size,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
      $graphics=[Drawing.Graphics]::FromImage($bitmap)
      try {
        $graphics.Clear([Drawing.Color]::Transparent)
        $graphics.CompositingMode=[Drawing.Drawing2D.CompositingMode]::SourceCopy
        $graphics.InterpolationMode=[Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.PixelOffsetMode=[Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $graphics.DrawImage($source,0,0,$Size,$Size)
      } finally { $graphics.Dispose() }
      $bitmap.Save((Join-Path $assets $Name),[Drawing.Imaging.ImageFormat]::Png)
    } finally { $bitmap.Dispose() }
  }
  $baseSizes=@{'StoreLogo'=50;'Square44x44Logo'=44;'Square150x150Logo'=150}
  foreach ($name in $baseSizes.Keys) {
    $size=$baseSizes[$name]
    Save-SquarePng $size ($name+'.png')
    foreach ($scale in @(125,150,200,250,300,400)) {
      $scaled=[int][Math]::Round(($size*$scale/100),[MidpointRounding]::AwayFromZero)
      Save-SquarePng $scaled ($name+'.scale-'+$scale+'.png')
    }
  }
  foreach ($size in @(16,24,32,44,48,64,96,256)) {
    Save-SquarePng $size ('Square44x44Logo.targetsize-'+$size+'.png')
    Save-SquarePng $size ('Square44x44Logo.targetsize-'+$size+'_altform-unplated.png')
  }
} finally { $source.Dispose() }

# Set XML through the DOM so exact owner-provided names/DNs are escaped safely.
[xml]$manifest=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'AppxManifest.template.xml') -Raw
$n=[Xml.XmlNamespaceManager]::new($manifest.NameTable)
$n.AddNamespace('f','http://schemas.microsoft.com/appx/manifest/foundation/windows10')
$n.AddNamespace('uap','http://schemas.microsoft.com/appx/manifest/uap/windows10')
$identity=$manifest.SelectSingleNode('/f:Package/f:Identity',$n)
$identity.SetAttribute('Name',$IdentityName)
$identity.SetAttribute('Publisher',$Publisher)
$identity.SetAttribute('Version',$Version)
$manifest.SelectSingleNode('/f:Package/f:Properties/f:DisplayName',$n).InnerText=$DisplayName
$manifest.SelectSingleNode('/f:Package/f:Properties/f:PublisherDisplayName',$n).InnerText=$PublisherDisplayName
$manifest.SelectSingleNode('/f:Package/f:Dependencies/f:TargetDeviceFamily',$n).SetAttribute('MaxVersionTested',$MaxVersionTested)
$dep=$manifest.SelectSingleNode('/f:Package/f:Dependencies/f:PackageDependency',$n)
$dep.SetAttribute('Name',$vclibsIdentity)
$dep.SetAttribute('Publisher',$vclibsPublisher)
$dep.SetAttribute('MinVersion',$vclibsMinVersion)
$manifest.SelectSingleNode('/f:Package/f:Applications/f:Application/uap:VisualElements',$n).SetAttribute('DisplayName',$DisplayName)
$manifestPath=Join-Path $stage 'AppxManifest.xml'
$settings=[Xml.XmlWriterSettings]::new()
$settings.Encoding=[Text.UTF8Encoding]::new($false)
$settings.Indent=$true
$writer=[Xml.XmlWriter]::Create($manifestPath,$settings)
try { $manifest.Save($writer) } finally { $writer.Dispose() }
if ((Get-Content -LiteralPath $manifestPath -Raw) -match '__PARTNER_CENTER_|__VALIDATED_WINDOWS_VERSION__|__VALIDATED_VCLIBS_') {
  throw 'Manifest placeholder remains.'
}

# MakeAppx performs semantic validation by default. Never use /nv or sign here.
$suffix=if($BuildReviewOnly){'-x64-UNSIGNED-REVIEW-DO-NOT-SUBMIT.msix'}else{'-x64-UNSIGNED-STAGING.msix'}
$package=Join-Path $destination ('CassetteDrop-Store-'+$Version+$suffix)
$packResult=Invoke-ReviewedNative $makeappx @('pack','/d',$stage,'/p',$package) 180000
if($packResult.Stdout){Write-Host $packResult.Stdout}
if($packResult.Stderr){Write-Host $packResult.Stderr}
if ($packResult.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $package)) { throw ('MakeAppx validation/packing failed; native exit code '+$packResult.ExitCode) }

Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive=[IO.Compression.ZipFile]::OpenRead($package)
try {
  $names=@($archive.Entries | ForEach-Object { $_.FullName.Replace('\','/') })
  foreach ($needed in @('AppxManifest.xml','AppxBlockMap.xml','CassetteDrop.exe','LICENSE.txt','THIRD_PARTY_NOTICES.txt',
      'Assets/StoreLogo.png','Assets/Square44x44Logo.png','Assets/Square150x150Logo.png')) {
    if ($names -notcontains $needed) { throw "MSIX missing component: $needed" }
  }
  if ($names -contains 'AppxSignature.p7x') { throw 'Unexpected package signature.' }
} finally { $archive.Dispose() }

$hash=(Get-FileHash -Algorithm SHA256 -LiteralPath $package).Hash.ToLowerInvariant()
($hash+'  '+[IO.Path]::GetFileName($package)) | Set-Content -LiteralPath (Join-Path $destination 'checksums-staging.txt') -Encoding utf8
if($BuildReviewOnly){Write-Host 'UNSIGNED PRIVATE REVIEW MSIX, DO NOT SUBMIT: unresolved licensing/runtime gates. MakeAppx validation only.'}else{Write-Host 'Unsigned MSIX staging package validated by MakeAppx only. NOT signed, installed, certified, submitted, published or approved by Microsoft.'}
