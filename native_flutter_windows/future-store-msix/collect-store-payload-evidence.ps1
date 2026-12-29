# Private Store payload inventory only. No signing, install, account access,
# MSIX creation, licensing assertion, or submission. All output is review evidence.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$ProjectDirectory,
 [Parameter(Mandatory=$true)][string]$SourceRoot,
 [Parameter(Mandatory=$true)][string]$ReleaseDirectory,
 [Parameter(Mandatory=$true)][string]$OutputDirectory
)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP){throw 'Use disposable GitHub hosted Windows review runner'}
$ProjectDirectory=(Resolve-Path -LiteralPath $ProjectDirectory).Path
$SourceRoot=(Resolve-Path -LiteralPath $SourceRoot).Path
$ReleaseDirectory=(Resolve-Path -LiteralPath $ReleaseDirectory).Path.TrimEnd('\')
$OutputDirectory=[IO.Path]::GetFullPath($OutputDirectory)
if(Test-Path -LiteralPath $OutputDirectory){throw 'Choose fresh review output'}
$repo=(Resolve-Path -LiteralPath (Join-Path $SourceRoot '..')).Path
$sourceCommit=(& git -C $repo rev-parse HEAD | Select-Object -First 1).Trim()
if($LASTEXITCODE -ne 0 -or $sourceCommit -notmatch '^[a-f0-9]{40}$'){throw 'Exact reviewed source commit unavailable'}
$all=@(Get-ChildItem -LiteralPath $ReleaseDirectory -Force -Recurse)
if((Get-Item -LiteralPath $ReleaseDirectory).Attributes -band [IO.FileAttributes]::ReparsePoint -or ($all | Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint})){throw 'Reparse-point build payload prohibited'}
foreach($file in ($all|Where-Object {-not $_.PSIsContainer})){
 $rel=$file.FullName.Substring($ReleaseDirectory.Length+1).Replace('\','/')
 if($file.Extension -ieq '.exe' -and $rel -cne 'CassetteDrop.exe'){throw 'Unexpected executable in native release'}
 if($rel -match '(?i)(^|/)(uninstall[^/]*|[^/]*setup\.exe|\.env[^/]*)$' -or $rel -match '(?i)\.(pfx|p12|cer|key|msi|msix|appx)$'){throw 'Installer/signing secret/unexpected package in raw app release'}
 if($file.Name -match '(?i)^(msvcp140.*|vcruntime140.*|concrt140|vccorlib140|ucrtbase)\.dll$'){throw 'App-local CRT must not silently replace intended packaged VCLibs dependency'}
}
$app=Join-Path $ReleaseDirectory 'CassetteDrop.exe'
$v=(Get-Item -LiteralPath $app).VersionInfo
if($v.ProductName -cne 'CassetteDrop' -or $v.InternalName -cne 'CassetteDrop' -or $v.OriginalFilename -cne 'CassetteDrop.exe'){throw 'Generated PE identity does not match CassetteDrop'}
$version=(Get-Content -LiteralPath (Join-Path $ProjectDirectory 'pubspec.yaml') | Select-String '^version: ([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$').Matches
if($version.Count -ne 1){throw 'Exact package version not found'}
$semver=$version[0].Groups[1].Value
if($v.ProductVersion -cne $semver){throw 'PE product version differs from reviewed app version'}
$notice=Join-Path $ProjectDirectory 'assets\third_party_notices.txt'
$nativeNotice=Join-Path $ReleaseDirectory 'data\flutter_assets\assets\third_party_notices.txt'
if(!(Test-Path -LiteralPath $nativeNotice) -or (Get-FileHash $notice).Hash -ne (Get-FileHash $nativeNotice).Hash){throw 'Resolved notice asset missing/different'}
New-Item -ItemType Directory -Path $OutputDirectory | Out-Null
$payload=Join-Path $OutputDirectory 'payload'
Copy-Item -LiteralPath $ReleaseDirectory -Destination $payload -Recurse
Copy-Item -LiteralPath (Join-Path $repo 'LICENSE') -Destination (Join-Path $payload 'LICENSE.txt')
Copy-Item -LiteralPath $notice -Destination (Join-Path $payload 'THIRD_PARTY_NOTICES.txt')
$pf86=[Environment]::GetFolderPath('ProgramFilesX86')
$vswhere=Join-Path $pf86 'Microsoft Visual Studio\Installer\vswhere.exe'
if(!(Test-Path $vswhere)){throw 'Official VS locator missing'}
$vs=(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1).Trim()
if(!$vs){throw 'Official VS C++ workload missing'}
$dumpbin=Get-ChildItem -Path (Join-Path $vs 'VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe') -File|Sort-Object FullName -Descending|Select-Object -First 1
if(!$dumpbin){throw 'Official dumpbin unavailable'}
$files=@(Get-ChildItem -LiteralPath $payload -Force -File -Recurse|Sort-Object FullName)
$inventory=@();$pe=@()
foreach($f in $files){
 $relative=$f.FullName.Substring($payload.Length+1).Replace('\','/')
 $hash=(Get-FileHash -Algorithm SHA256 -LiteralPath $f.FullName).Hash.ToLowerInvariant()
 $inventory+=@{path=$relative;size=$f.Length;sha256=$hash}
 if($f.Extension -ieq '.exe' -or $f.Extension -ieq '.dll'){
  $imports=(& $dumpbin.FullName /dependents $f.FullName | Out-String)
  if($LASTEXITCODE -ne 0){throw "Official PE dependency inspection failed: $relative"}
  $dep=@([regex]::Matches($imports,'(?im)^\s*([a-z0-9_.-]+\.dll)\s*$')|ForEach-Object {$_.Groups[1].Value.ToLowerInvariant()}|Sort-Object -Unique)
  $sig=Get-AuthenticodeSignature -LiteralPath $f.FullName
  $pe+=@{path=$relative;sha256=$hash;version=$f.VersionInfo.FileVersion;product=$f.VersionInfo.ProductName;
    signatureStatus=[string]$sig.Status;signer=if($sig.SignerCertificate){$sig.SignerCertificate.Subject}else{$null};dependencies=$dep}
 }
}
# Microsoft requires VCLibs Desktop framework corresponding to dynamically
# linked CRT. Read exact installed retail SDK manifest instead of guessing.
$vclibsSdk=Join-Path $pf86 'Microsoft SDKs\Windows Kits\10\ExtensionSDKs\Microsoft.VCLibs.Desktop\14.0'
if(!(Test-Path $vclibsSdk)){$vclibsSdk=Join-Path $pf86 'Windows Kits\10\ExtensionSDKs\Microsoft.VCLibs.Desktop\14.0'}
$vclibsManifest=Join-Path $vclibsSdk 'SDKManifest.xml'
$vclibs=$null
if(Test-Path -LiteralPath $vclibsManifest){
 [xml]$xml=Get-Content -LiteralPath $vclibsManifest -Raw
 $node=$xml.SelectSingleNode('//*[@FrameworkIdentity-Retail]')
 if($node){
  $raw=$node.GetAttribute('FrameworkIdentity-Retail')
  $m=[regex]::Match($raw,'(?i)MinVersion\s*=\s*([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)')
  $id='Microsoft.VCLibs.140.00.UWPDesktop'
  $publisher='CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
  $retailX64=@(Get-ChildItem -LiteralPath $vclibsSdk -Filter '*.appx' -File -Recurse | Where-Object {$_.FullName -match '(?i)Retail' -and $_.FullName -match '(?i)x64'}|ForEach-Object {@{name=$_.Name;sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}})
  if($raw.Contains($id) -and $raw.Contains($publisher) -and $m.Success){
   $vclibs=@{identity=$id;publisher=$publisher;minVersion=$m.Groups[1].Value;manifestSha256=(Get-FileHash -LiteralPath $vclibsManifest).Hash.ToLowerInvariant();localRetailX64Packages=$retailX64}
  }
 }
}
$webrtc=@($pe | Where-Object {$_.path -match '(?i)(^|/)libwebrtc\.dll$'})
if($webrtc.Count -ne 1){throw 'Expected exact one native libwebrtc DLL'}
$knownM150='b15dfc7e897a6fb26b38774fd916d0247d39dbd97cfc7006fb1af89221252619'
$noticeText=Get-Content -LiteralPath $notice -Raw
$missing=@()
$marker='Packages without a root LICENSE/LICENCE/COPYING file (review before distributing):'
$index=$noticeText.LastIndexOf($marker)
if($index -ge 0){$missing=@(($noticeText.Substring($index+$marker.Length) -split '\r?\n')|Where-Object {$_ -match '^[a-zA-Z0-9_./-]+$'})}
$evidence=@{
 schema=1;channel='microsoft-store-review-only';architecture='x64';sourceCommit=$sourceCommit
 storeBuildFlag='CASSETTEDROP_STORE_BUILD=true';packageVersion=$semver+'.0';observedRunnerOsVersion=[Environment]::OSVersion.Version.ToString()
 productName=$v.ProductName;productVersion=$v.ProductVersion;nativeGatePassed=$true
 noticeAuditPassed=$false;storeVariantRuntimePassed=$false;vclibsFrameworkReviewed=$false
 publicLicensingCleared=$false;packagingAuthorized=$false
 resolvedLockSha256=(Get-FileHash -LiteralPath (Join-Path $ProjectDirectory 'pubspec.lock')).Hash.ToLowerInvariant()
 sourceLockSha256=(Get-FileHash -LiteralPath (Join-Path $SourceRoot 'pubspec.lock')).Hash.ToLowerInvariant()
 noticeSha256=(Get-FileHash -LiteralPath $notice).Hash.ToLowerInvariant()
 missingRootNoticePackages=$missing;nativePeInventory=$pe;files=$inventory;vclibsFrameworkEvidence=$vclibs
 actualWebRtcSha256=$webrtc[0].sha256;matchesPreviouslyReviewedM150Binary=($webrtc[0].sha256 -ceq $knownM150)
 unresolved=@('Windows target-specific WebRTC third-party/license report and codec rights review','Resolved missing-root package notices must be reviewed','Exact VCLibs retail dependency plus clean packaged runtime tests','Store identity and consent for publication')
}
$evidence|ConvertTo-Json -Depth 12|Set-Content -LiteralPath (Join-Path $OutputDirectory 'StorePayloadReviewEvidence.json') -Encoding utf8
Copy-Item -LiteralPath (Join-Path $ProjectDirectory 'pubspec.lock') -Destination (Join-Path $OutputDirectory 'resolved-pubspec.lock')
Write-Host 'PRIVATE RAW STORE REVIEW PAYLOAD ONLY. No licensing clearance, signed or unsigned MSIX, installer or public release.'
Write-Host ("Actual libwebrtc hash: "+$webrtc[0].sha256+"; resolved missing-root notice packages: "+($missing -join ', '))
if(!$vclibs){Write-Host 'BLOCKER: matching installed VCLibs Desktop retail SDK identity not found; no Store packaging authorization.'}
