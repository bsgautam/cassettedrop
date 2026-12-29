# Diagnostic only: run after generating a disposable Flutter Windows host.
# This builds a private alternate Dart entrypoint, never a release artifact.
[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][string]$ProjectDirectory,
  [Parameter(Mandatory=$true)][string]$OutputPath
)
$ErrorActionPreference='Stop'
$ProjectDirectory=(Resolve-Path -LiteralPath $ProjectDirectory).Path
if(!(Test-Path -LiteralPath (Join-Path $ProjectDirectory 'lib\quick_pair_probe.dart'))){throw 'Diagnostic Dart entrypoint missing'}
if(Test-Path -LiteralPath $OutputPath){throw 'Choose a fresh diagnostic result path'}
$OutputPath=[IO.Path]::GetFullPath($OutputPath)
Push-Location $ProjectDirectory
try{
  & flutter build windows --release --target=lib/quick_pair_probe.dart --no-pub
  if($LASTEXITCODE -ne 0){throw 'Native diagnostic compilation failed'}
  $exe=Join-Path $ProjectDirectory 'build\windows\x64\runner\Release\CassetteDrop.exe'
  if(!(Test-Path -LiteralPath $exe)){throw 'Native diagnostic executable missing'}
  $env:CASSETTEDROP_CI_PROBE_OUTPUT=$OutputPath
  $process=Start-Process -FilePath $exe -ArgumentList @('"' + $OutputPath + '"') -WorkingDirectory (Split-Path -Parent $exe) -PassThru
  if(!$process.WaitForExit(120000)){
    $process.Kill();$process.WaitForExit();throw 'Native diagnostic timed out'
  }
  if(!(Test-Path -LiteralPath $OutputPath)){throw 'Native diagnostic did not write a sanitized report'}
  $json=Get-Content -LiteralPath $OutputPath -Raw
  $report=$json|ConvertFrom-Json
  if($report.probe -ne 'native_windows_webrtc_media_shape'){throw 'Unexpected diagnostic report'}
  Write-Output $json
  if($process.ExitCode -ne 0 -or $null -eq $report.defaultOffer.nativeOfferShape -or $null -eq $report.explicitDataOnlyOffer.nativeOfferShape){throw 'Native engine SDP shape not fully observed'}
}finally{
  Remove-Item Env:CASSETTEDROP_CI_PROBE_OUTPUT -ErrorAction SilentlyContinue
  Pop-Location
}
