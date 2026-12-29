# Real native Flutter Windows x64 build (Windows GitHub Actions runner).
# No browser launcher, no WebView, no signing purchase. Generates a disposable host.
[CmdletBinding()]
param(
  [string]$SourceRoot = $PSScriptRoot,
  [string]$ProjectDirectory = (Join-Path $env:RUNNER_TEMP 'cassettedrop-native-windows'),
  [string]$OutputDirectory = (Join-Path $PSScriptRoot 'output-windows'),
  [string]$IconPath = '',
  [switch]$InstallerSmoke
)
$ErrorActionPreference='Stop'
$SourceRoot=(Resolve-Path -LiteralPath $SourceRoot).Path
if(Test-Path -LiteralPath $ProjectDirectory){ throw "Choose a fresh disposable project directory: $ProjectDirectory" }
if(Test-Path -LiteralPath $OutputDirectory){ throw "Choose a fresh output directory: $OutputDirectory" }
if(!(Test-Path (Join-Path $SourceRoot 'lib\main.dart')) -or !(Test-Path (Join-Path $SourceRoot 'pubspec.yaml'))){ throw 'Missing native Flutter source' }
if(!$IconPath){
  $candidate=Join-Path $SourceRoot '..\packages\windows\CassetteDrop.ico'
  if(Test-Path $candidate){$IconPath=(Resolve-Path $candidate).Path}
}
function RunFlutter {
  & flutter @args
  if($LASTEXITCODE -ne 0){throw "flutter $($args -join ' ') failed: $LASTEXITCODE"}
}
function CheckPE([string]$Path,[int]$ExpectedMachine=0){
  $f=[IO.File]::OpenRead($Path)
  $b=[IO.BinaryReader]::new($f)
  try {
    if($b.ReadUInt16() -ne 0x5A4D){throw "Not a Windows PE: $Path"}
    $f.Position=0x3C;$pe=$b.ReadInt32()
    $f.Position=$pe
    if($b.ReadUInt32() -ne 0x00004550){throw "Invalid PE: $Path"}
    $m=$b.ReadUInt16()
    if($ExpectedMachine -and $m -ne $ExpectedMachine){throw "Unexpected PE machine $m in $Path"}
  }finally{$b.Dispose();$f.Dispose()}
}
RunFlutter --version
& flutter doctor -v # Diagnostic; unrelated Android/Linux warnings do not block Windows build.
RunFlutter create --platforms=windows --org=com.cassettedrop --project-name=mobile --no-pub $ProjectDirectory
# Remove only fresh generated sample files, never the source project.
Remove-Item -LiteralPath (Join-Path $ProjectDirectory 'lib') -Recurse -Force
if(Test-Path (Join-Path $ProjectDirectory 'test')){Remove-Item -LiteralPath (Join-Path $ProjectDirectory 'test') -Recurse -Force}
if(Test-Path (Join-Path $ProjectDirectory 'analysis_options.yaml')){Remove-Item -LiteralPath (Join-Path $ProjectDirectory 'analysis_options.yaml') -Force}
foreach($name in @('lib','test','assets')){
  $from=Join-Path $SourceRoot $name
  if(Test-Path -LiteralPath $from){Copy-Item -LiteralPath $from -Destination (Join-Path $ProjectDirectory $name) -Recurse}
}
foreach($name in @('pubspec.yaml','pubspec.lock','analysis_options.yaml')){
  $from=Join-Path $SourceRoot $name
  if(Test-Path -LiteralPath $from){Copy-Item -LiteralPath $from -Destination (Join-Path $ProjectDirectory $name) -Force}
}
# Reuse the shared Android native dependency lock when the Windows variant does not provide one;
# pub get still validates dependency constraints and updates the disposable copy if necessary.
if(!(Test-Path (Join-Path $ProjectDirectory 'pubspec.lock'))){
  $sharedLock=Join-Path $SourceRoot '..\native_flutter\pubspec.lock'
  if(Test-Path $sharedLock){Copy-Item -LiteralPath $sharedLock -Destination (Join-Path $ProjectDirectory 'pubspec.lock')}
}
# Optional platform-specific overlay produced by the native Windows port engineer.
$overlay=Join-Path $SourceRoot 'windows-overlay'
if(Test-Path -LiteralPath $overlay){Copy-Item -Path (Join-Path $overlay '*') -Destination (Join-Path $ProjectDirectory 'windows') -Recurse -Force}
$cmake=Join-Path $ProjectDirectory 'windows\CMakeLists.txt'
$c=Get-Content -LiteralPath $cmake -Raw
if($c -notmatch 'set\(BINARY_NAME\s+"[^"]+"\)'){throw 'Unexpected generated CMake BINARY_NAME; inspect manually.'}
$c=[regex]::Replace($c,'set\(BINARY_NAME\s+"[^"]+"\)','set(BINARY_NAME "CassetteDrop")')
[IO.File]::WriteAllText($cmake,$c,[Text.UTF8Encoding]::new($false))
$main=Join-Path $ProjectDirectory 'windows\runner\main.cpp'
if(Test-Path $main){
  $s=Get-Content $main -Raw
  $s=$s.Replace('L"mobile"','L"CassetteDrop"')
  # The approved desktop reference is a 1170 x 764 outer window at 100% DPI.
  # Clamp at small work areas/high display scaling to keep every control reachable.
  if($s -notmatch 'Win32Window::Point origin\(10, 10\);\s*Win32Window::Size size\(1280, 720\);'){throw 'Unexpected Flutter runner geometry template'}
  $geometry=@'
  const POINT target_point = {0, 0};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO monitor_info{};
  monitor_info.cbSize = sizeof(monitor_info);
  if (!GetMonitorInfo(monitor, &monitor_info)) {
    monitor_info.rcWork = {0, 0, 1170, 764};
  }
  const UINT monitor_dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double dpi_scale = (monitor_dpi ? monitor_dpi : 96) / 96.0;
  const RECT work = monitor_info.rcWork;
  const unsigned int work_width = static_cast<unsigned int>((work.right - work.left) / dpi_scale);
  const unsigned int work_height = static_cast<unsigned int>((work.bottom - work.top) / dpi_scale);
  const unsigned int width = work_width < 1170 ? work_width : 1170;
  const unsigned int height = work_height < 764 ? work_height : 764;
  const unsigned int x = static_cast<unsigned int>(work.left / dpi_scale + (work_width - width) / 2);
  const unsigned int y = static_cast<unsigned int>(work.top / dpi_scale + (work_height - height) / 2);
  Win32Window::Point origin(x, y);
  Win32Window::Size size(width, height);
'@
  $s=[regex]::Replace($s,'Win32Window::Point origin\(10, 10\);\s*Win32Window::Size size\(1280, 720\);',$geometry)
  $s=$s.Replace('#include <flutter/dart_project.h>','#include <flutter/dart_project.h>' + [Environment]::NewLine + '#include <flutter_windows.h>')
  [IO.File]::WriteAllText($main,$s,[Text.UTF8Encoding]::new($false))
}
# Fixed window frame: keep close/minimize and moving the window, remove resize/maximize.
$win32=Join-Path $ProjectDirectory 'windows\runner\win32_window.cpp'
$frame=Get-Content -LiteralPath $win32 -Raw
if($frame -notmatch 'title\.c_str\(\), WS_OVERLAPPEDWINDOW,'){throw 'Unexpected Flutter window style template'}
$frame=$frame.Replace('title.c_str(), WS_OVERLAPPEDWINDOW,','title.c_str(), WS_OVERLAPPEDWINDOW & ~(WS_THICKFRAME | WS_MAXIMIZEBOX),')
[IO.File]::WriteAllText($win32,$frame,[Text.UTF8Encoding]::new($false))
if($IconPath){
  Copy-Item -LiteralPath $IconPath -Destination (Join-Path $ProjectDirectory 'windows\runner\resources\app_icon.ico') -Force
}
Push-Location $ProjectDirectory
try {
  RunFlutter pub get
  RunFlutter analyze --no-fatal-infos --no-fatal-warnings
  if(Test-Path 'test'){RunFlutter test}
  RunFlutter build windows --release
}finally{Pop-Location}
$release=Join-Path $ProjectDirectory 'build\windows\x64\runner\Release'
$exe=Join-Path $release 'CassetteDrop.exe'
foreach($needed in @($exe,(Join-Path $release 'flutter_windows.dll'),(Join-Path $release 'data\flutter_assets'))){
  if(!(Test-Path -LiteralPath $needed)){throw "Native Flutter build missing required output: $needed"}
}
CheckPE $exe 0x8664
CheckPE (Join-Path $release 'flutter_windows.dll') 0x8664
$webrtc=@(Get-ChildItem -LiteralPath $release -Filter '*webrtc*.dll' -Recurse -File)
if($webrtc.Count -lt 1){throw 'No native WebRTC plugin DLL found in Flutter Windows release; refuse to package an incomplete build.'}
$webrtc | ForEach-Object {CheckPE $_.FullName 0x8664; Write-Host "Native WebRTC DLL: $($_.Name)"}
New-Item -ItemType Directory -Path $OutputDirectory | Out-Null
$stage=Join-Path $OutputDirectory 'payload'
Copy-Item -LiteralPath $release -Destination $stage -Recurse
# App-local Microsoft redistributable CRT from installed Visual Studio redist folder.
$pf86=[Environment]::GetFolderPath('ProgramFilesX86')
$vswhere=Join-Path $pf86 'Microsoft Visual Studio\Installer\vswhere.exe'
if(!(Test-Path $vswhere)){throw 'Visual Studio locator missing'}
$vs=(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1).Trim()
if(!$vs){throw 'Visual Studio C++ workload unavailable'}
$redist=Join-Path $vs 'VC\Redist\MSVC'
$crt=Get-ChildItem -Path "$redist\*\x64\Microsoft.VC*.CRT" -Directory | Sort-Object FullName -Descending | Select-Object -First 1
if(!$crt){throw 'Microsoft Visual C++ app-local redistributable not found; do not ship without runtime dependency.'}
Get-ChildItem -LiteralPath $crt.FullName -Filter '*.dll' -File | Copy-Item -Destination $stage -Force
foreach($runtime in @('msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll')){
  if(!(Test-Path (Join-Path $stage $runtime))){throw "Redistributable runtime missing $runtime"}
}
# Use standard hosted runner's NSIS installation, not an arbitrary download.
$nsis=(Get-Command makensis.exe -ErrorAction SilentlyContinue).Source
if(!$nsis){$nsis=Join-Path $pf86 'NSIS\makensis.exe'}
if(!(Test-Path -LiteralPath $nsis)){throw 'Official runner NSIS tool was not found'}
$nsi=Join-Path $SourceRoot 'CassetteDrop-Native-Setup.nsi'
if(!(Test-Path $nsi)){throw 'CassetteDrop-Native-Setup.nsi absent'}
$setup=Join-Path $OutputDirectory 'CassetteDrop-Native-Setup.exe'
$nsisArgs=@('/V2',"/DPAYLOAD=$stage","/DOUTPUT=$setup")
if($IconPath){$nsisArgs+=("/DAPPICON=$IconPath")}
& $nsis @nsisArgs $nsi
if($LASTEXITCODE -ne 0 -or !(Test-Path $setup)){throw 'NSIS installer compilation failed'}
CheckPE $setup
$setupReadme=Join-Path $OutputDirectory 'README-Windows.txt'
@'
CassetteDrop native Flutter Windows x64 preview
==============================================
Extract the ZIP, close any earlier CassetteDrop app, and run
CassetteDrop-Native-Setup.exe. The optional desktop shortcut is selected by default. The installer is unsigned, with no
paid signing certificate. Windows SmartScreen may flag unsigned apps.
This native app opens its own Flutter desktop window, not a browser.
No relay server or cloud file storage is included. Keep both apps open.
File transfer capabilities still require compatible peer and network;
real two-device tests are needed before calling this a stable release.
Uninstall through Windows Settings > Apps > Installed apps > CassetteDrop.
The installer and runtime files are for Windows x64.
'@ | Set-Content -LiteralPath $setupReadme -Encoding utf8
$portable=Join-Path $OutputDirectory 'CassetteDrop-Native-Windows-x64-portable.zip'
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage,$portable,[IO.Compression.CompressionLevel]::Optimal,$false)
$zip=Join-Path $OutputDirectory 'CassetteDrop-Native-Windows-x64-Setup.zip'
Compress-Archive -LiteralPath @($setup,$setupReadme) -DestinationPath $zip -CompressionLevel Optimal
$archive=[IO.Compression.ZipFile]::OpenRead($zip)
try{if(!($archive.Entries.FullName -contains 'CassetteDrop-Native-Setup.exe')){throw 'Installer missing in final ZIP'}}finally{$archive.Dispose()}
$check=Join-Path $OutputDirectory 'checksums-windows.txt'
foreach($item in @($setup,$zip,$portable)){
 $hash=(Get-FileHash -Algorithm SHA256 -LiteralPath $item).Hash.ToLowerInvariant()
 "$hash  $([IO.Path]::GetFileName($item))" | Add-Content -LiteralPath $check -Encoding utf8
}
if($InstallerSmoke){
 # Test only on disposable CI runner. No external peers contacted, no actual sending.
 $installed=Join-Path $env:LOCALAPPDATA 'CassetteDrop'
 if(Test-Path $installed){throw 'Installer smoke test requires a fresh runner without CassetteDrop already installed'}
 $p=Start-Process -FilePath $setup -ArgumentList '/S' -Wait -PassThru
 if($p.ExitCode -ne 0){throw "Setup smoke failed: $($p.ExitCode)"}
 $installedExe=Join-Path $installed 'native\CassetteDrop.exe'
 if(!(Test-Path $installedExe)){throw 'Native exe not installed'}
 CheckPE $installedExe 0x8664
 if((Get-FileHash $installedExe).Hash -ne (Get-FileHash $exe).Hash){throw 'Installed app binary differs from compiled one'}
 # Observe real runner window dimensions/styles if this CI session exposes a desktop.
 $appProc=Start-Process -FilePath $installedExe -PassThru
 try {
   $handle=[IntPtr]::Zero
   for($i=0;$i -lt 30;$i++){
     Start-Sleep -Milliseconds 500
     $appProc.Refresh()
     if($appProc.HasExited){break}
     $handle=$appProc.MainWindowHandle
     if($handle -ne [IntPtr]::Zero){break}
   }
   if($handle -ne [IntPtr]::Zero){
     Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class CassetteWindowCheck {
  [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
  [DllImport("user32.dll", EntryPoint="GetWindowLongPtrW")] public static extern IntPtr GetStyle(IntPtr hwnd,int nIndex);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
}
'@
     $rect=[CassetteWindowCheck+Rect]::new()
     if(![CassetteWindowCheck]::GetWindowRect($handle,[ref]$rect)){throw 'Window geometry query failed'}
     $style=[CassetteWindowCheck]::GetStyle($handle,-16).ToInt64()
     if(($style -band 0x00040000) -ne 0 -or ($style -band 0x00010000) -ne 0){throw 'Fixed-size window still has resize/maximize style'}
     $dpi=[CassetteWindowCheck]::GetDpiForWindow($handle)
     if($dpi -eq 0){$dpi=96}
     $width=$rect.Right-$rect.Left;$height=$rect.Bottom-$rect.Top
     if($width -gt [math]::Ceiling(1170*$dpi/96)+2 -or $height -gt [math]::Ceiling(764*$dpi/96)+2){throw 'Native window exceeds approved logical bounds'}
     Write-Host "Actual native window: ${width}x${height} physical pixels at ${dpi} DPI, fixed resize/maximize styles confirmed"
   }else{Write-Host 'Hosted runner did not expose a native desktop window; physical geometry remains unverified.'}
 }finally{if(!$appProc.HasExited){$appProc.CloseMainWindow()|Out-Null;if(!$appProc.WaitForExit(5000)){$appProc.Kill();$appProc.WaitForExit()}}}
 $uninstall=Join-Path $installed 'Uninstall.exe'
 $p=Start-Process -FilePath $uninstall -ArgumentList '/S' -Wait -PassThru
 if($p.ExitCode -ne 0 -or (Test-Path $installedExe)){throw 'Uninstall smoke failed'}
 Write-Host 'Installer/uninstaller smoke passed (application runtime and peer-to-peer transfers remain unverified).'
}
Write-Host "Native Windows artifacts ready: $OutputDirectory"
