# Real native Flutter Windows x64 build (Windows GitHub Actions runner).
# No browser launcher, no WebView, no signing purchase. Generates a disposable host.
[CmdletBinding()]
param(
  [string]$SourceRoot = $PSScriptRoot,
  [string]$ProjectDirectory = (Join-Path $env:RUNNER_TEMP 'cassettedrop-native-windows'),
  [string]$OutputDirectory = (Join-Path $PSScriptRoot 'output-windows'),
  [string]$IconPath = '',
  [switch]$InstallerSmoke,
  [switch]$VisualReviewOnly,
  [switch]$StorePayloadReview
)
$ErrorActionPreference='Stop'
if($StorePayloadReview -and ($InstallerSmoke -or $VisualReviewOnly)){throw 'Store payload review is separate from NSIS or standalone visual review'}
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
# Review-only native boundary gates. Compile exact headers using the same official
# hosted VS C++ toolchain as the Flutter build. No installer/source mutation.
function Invoke-NativeReviewProcess([string]$File,[string[]]$Arguments,[string]$Work,[string]$Tag,[int]$TimeoutMs,[string]$Marker=''){
  $stdout=Join-Path $Work "$Tag.stdout.txt"
  $stderr=Join-Path $Work "$Tag.stderr.txt"
  $launch=@{FilePath=$File;WorkingDirectory=$Work;RedirectStandardOutput=$stdout;RedirectStandardError=$stderr;PassThru=$true}
  if($Arguments.Count -gt 0){$launch.ArgumentList=$Arguments}
  $p=Start-Process @launch
  $timedOut=$false
  try {
    if(!$p.WaitForExit($TimeoutMs)){
      $timedOut=$true
      try{$p.Kill($true)}catch{if(!$p.HasExited){$p.Kill()}}
      if(!$p.WaitForExit(5000)){throw "Unable to terminate native review process $Tag"}
    }
    $p.Refresh()
    $log=Get-Content -LiteralPath $stdout -Raw
    if($log){Write-Host $log}
    $errors=Get-Content -LiteralPath $stderr -Raw
    if($errors){Write-Host $errors}
    if($timedOut){throw "Native review process $Tag timed out"}
    if($p.ExitCode -ne 0){throw "Native review process $Tag failed: $($p.ExitCode)"}
    if($Marker -and !(($log -split '\r?\n') -contains $Marker)){throw "Native review process $Tag did not emit verified pass marker"}
  }finally{$p.Dispose()}
}
function Run-NativeBoundaryReviews {
  if($env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP){throw 'Native boundary reviews require disposable GitHub hosted Windows runner'}
  $pf86=[Environment]::GetFolderPath('ProgramFilesX86')
  $locator=Join-Path $pf86 'Microsoft Visual Studio\Installer\vswhere.exe'
  if(!(Test-Path -LiteralPath $locator)){throw 'Official VS toolchain locator missing'}
  $installation=@(& $locator -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath) | Select-Object -First 1
  if($LASTEXITCODE -ne 0 -or !$installation){throw 'VS C++ x64 tools unavailable'}
  $dev=Join-Path $installation.Trim() 'Common7\Tools\VsDevCmd.bat'
  if(!(Test-Path -LiteralPath $dev)){throw 'VS x64 setup command missing'}
  $review=Join-Path $SourceRoot 'future-mini-mode'
  $mini=Join-Path $review 'mini_native_test.cpp'
  $folder=Join-Path $review 'folder_native_test.cpp'
  foreach($sourceFile in @($mini,$folder)){if(!(Test-Path -LiteralPath $sourceFile)){throw "Native boundary review missing: $sourceFile"}}
  $work=Join-Path $env:RUNNER_TEMP ("cassettedrop-native-review-"+[guid]::NewGuid().ToString('N'))
  $temp=Join-Path $work 'isolated-temp'
  New-Item -ItemType Directory -Path $work,$temp | Out-Null
  # Only literal existing paths inserted into the disposable batch file;
  # fail closed on command metacharacters that could alter the script.
  foreach($path in @($dev,$mini,$folder,$work)){if($path -match '[^\x20-\x7e]|[%"!\r\n]'){throw 'Unexpected unsafe native review path'}}
  $batch=@"
@echo off
call "$dev" -arch=x64 -host_arch=x64
if errorlevel 1 exit /b 1
cl /nologo /std:c++17 /EHsc /W4 /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00 /DNOMINMAX "$mini" /Fe:mini-review.exe /Fo:mini-review.obj /link user32.lib dwmapi.lib gdi32.lib
if errorlevel 1 exit /b 1
cl /nologo /std:c++17 /EHsc /W4 /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00 /DNOMINMAX "$folder" /Fe:folder-review.exe /Fo:folder-review.obj /link shell32.lib ole32.lib advapi32.lib
if errorlevel 1 exit /b 1
exit /b 0
"@
  [IO.File]::WriteAllText((Join-Path $work 'compile-native-review.cmd'),$batch,[Text.ASCIIEncoding]::new())
  Invoke-NativeReviewProcess $env:ComSpec @('/d','/c','compile-native-review.cmd') $work 'compile' 120000
  $miniExe=Join-Path $work 'mini-review.exe'
  $folderExe=Join-Path $work 'folder-review.exe'
  CheckPE $miniExe 0x8664
  CheckPE $folderExe 0x8664
  # Only the folder fixture child inherits this fresh private scratch path.
  $oldTemp=$env:TEMP;$oldTmp=$env:TMP;$oldReview=$env:CASSETTEDROP_REVIEW_TEMP
  try {
    $env:TEMP=$temp;$env:TMP=$temp;$env:CASSETTEDROP_REVIEW_TEMP=$temp
    Invoke-NativeReviewProcess $folderExe @() $work 'folder' 30000 'FOLDER_NATIVE_REVIEW_PASS'
  }finally{
    $env:TEMP=$oldTemp;$env:TMP=$oldTmp;$env:CASSETTEDROP_REVIEW_TEMP=$oldReview
  }
  # Interactive desktop availability is a requirement, not a silent skip.
  Invoke-NativeReviewProcess $miniExe @() $work 'mini' 30000 'MINI_NATIVE_REVIEW_PASS'
}
Run-NativeBoundaryReviews # Also exercise real native message-pump on isolated visual review
RunFlutter --version
# Flutter Windows compilation below validates the required Windows SDK; skip unrelated Android doctor checks.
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
  # User-approved screenshot bounds are visible physical pixels, not DIPs.
  # Start centered; Win32 runner corrects DWM frame margins after first show.
  if($s -notmatch 'Win32Window::Point origin\(10, 10\);\s*Win32Window::Size size\(1280, 720\);'){throw 'Unexpected Flutter runner geometry template'}
  $geometry=@'
  const POINT target_point = {0, 0};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO monitor_info{};
  monitor_info.cbSize = sizeof(monitor_info);
  if (!GetMonitorInfo(monitor, &monitor_info)) {
    monitor_info.rcWork = {0, 0, 1170, 764};
  }
  const RECT work = monitor_info.rcWork;
  const unsigned int work_width = static_cast<unsigned int>(work.right - work.left);
  const unsigned int work_height = static_cast<unsigned int>(work.bottom - work.top);
  const unsigned int width = work_width < 1170 ? work_width : 1170;
  const unsigned int height = work_height < 764 ? work_height : 764;
  const unsigned int x = static_cast<unsigned int>(work.left + (work_width - width) / 2);
  const unsigned int y = static_cast<unsigned int>(work.top + (work_height - height) / 2);
  Win32Window::Point origin(x, y);
  Win32Window::Size size(width, height);
'@
  $s=[regex]::Replace($s,'Win32Window::Point origin\(10, 10\);\s*Win32Window::Size size\(1280, 720\);',$geometry)
  [IO.File]::WriteAllText($main,$s,[Text.UTF8Encoding]::new($false))
}
# Keep normal resizable Windows chrome. The template's Scale() is deliberately
# bypassed for initial physical geometry so 125% DPI does not inflate the window.
$win32=Join-Path $ProjectDirectory 'windows\runner\win32_window.cpp'
$frame=Get-Content -LiteralPath $win32 -Raw
if($frame -notmatch 'title\.c_str\(\), WS_OVERLAPPEDWINDOW,'){throw 'Unexpected Flutter window style template'}
if($frame -notmatch 'Scale\(origin\.x, scale_factor\), Scale\(origin\.y, scale_factor\)' -or $frame -notmatch 'Scale\(size\.width, scale_factor\), Scale\(size\.height, scale_factor\)'){throw 'Unexpected Flutter geometry scaling'}
$frame=$frame.Replace('Scale(origin.x, scale_factor), Scale(origin.y, scale_factor)','Scale(origin.x, 1.0), Scale(origin.y, 1.0)').Replace('Scale(size.width, scale_factor), Scale(size.height, scale_factor)','Scale(size.width, 1.0), Scale(size.height, 1.0)')
$frame=[regex]::Replace($frame,'  const POINT target_point = \{static_cast<LONG>\(origin.x\),\s*static_cast<LONG>\(origin.y\)\};\s*  HMONITOR monitor = MonitorFromPoint\(target_point, MONITOR_DEFAULTTONEAREST\);\s*  UINT dpi = FlutterDesktopGetDpiForMonitor\(monitor\);\s*  double scale_factor = dpi / 96.0;','  // The CassetteDrop initial origin and size are explicitly physical pixels.')
if($frame -match 'double scale_factor = dpi / 96.0;'){throw 'Unexpected DPI template; refuse to leave implicit scaling'}
$helpers=@'
constexpr LONG kCassetteVisibleWidth = 1170;
constexpr LONG kCassetteVisibleHeight = 764;
constexpr LONG kCassetteMinWidth = 680;
constexpr LONG kCassetteMinHeight = 460;
constexpr LONG FitPhysical(LONG want, LONG available) {
  return want < available ? want : available;
}
static_assert(FitPhysical(1170, 1918) == 1170, "125% scaling must not inflate physical width");
static_assert(FitPhysical(764, 1078) == 764, "physical height remains exact");
static_assert(FitPhysical(1170, 1024) == 1024, "small monitor work-area clamp");
LONG ClampPhysical(LONG value, LONG low, LONG high) {
  if (high < low) return low;
  return value < low ? low : (value > high ? high : value);
}
RECT CassetteVisibleFrame(HWND hwnd, const RECT& outer) {
  RECT visible = outer;
  RECT measured{};
  if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS,
                                      &measured, sizeof(measured))) &&
      measured.right > measured.left && measured.bottom > measured.top) {
    visible = measured;
  }
  return visible;
}
bool CassetteWorkArea(HMONITOR monitor, RECT* work) {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfo(monitor, &info)) return false;
  *work = info.rcWork;
  return true;
}
void FitCassetteVisibleWindow(HWND hwnd, HMONITOR monitor, LONG preferred_width,
                            LONG preferred_height, bool center,
                            const RECT* suggested) {
  RECT work{}, outer{};
  if (!CassetteWorkArea(monitor, &work) || !GetWindowRect(hwnd, &outer)) return;
  RECT visible = CassetteVisibleFrame(hwnd, outer);
  const LONG left_margin = visible.left - outer.left;
  const LONG top_margin = visible.top - outer.top;
  const LONG right_margin = outer.right - visible.right;
  const LONG bottom_margin = outer.bottom - visible.bottom;
  const LONG width = FitPhysical(preferred_width, work.right - work.left);
  const LONG height = FitPhysical(preferred_height, work.bottom - work.top);
  if (width <= 0 || height <= 0) return;
  const LONG x = center ? work.left + (work.right - work.left - width) / 2
      : ClampPhysical(suggested ? suggested->left + left_margin : visible.left,
                      work.left, work.right - width);
  const LONG y = center ? work.top + (work.bottom - work.top - height) / 2
      : ClampPhysical(suggested ? suggested->top + top_margin : visible.top,
                      work.top, work.bottom - height);
  SetWindowPos(hwnd, nullptr, x - left_margin, y - top_margin,
               width + left_margin + right_margin,
               height + top_margin + bottom_margin,
               SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
}
'@
if($frame -notmatch '// Dynamically loads the \|EnableNonClientDpiScaling\|'){throw 'Unexpected Win32 template helper placement'}
$frame=$frame.Replace('// Dynamically loads the |EnableNonClientDpiScaling|',$helpers + [Environment]::NewLine + '// Dynamically loads the |EnableNonClientDpiScaling|')
$showOld=@'
bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL);
}
'@
$showNew=@'
bool Win32Window::Show() {
  const bool was_visible = ShowWindow(window_handle_, SW_SHOWNORMAL);
  // Apply the visible screenshot footprint once, never reset a user's resize.
  if (!GetPropW(window_handle_, L"CassetteDropInitialVisibleSize")) {
    SetPropW(window_handle_, L"CassetteDropInitialVisibleSize", reinterpret_cast<HANDLE>(static_cast<INT_PTR>(1)));
    DwmFlush();  // Measure the actual composed visible frame, including DPI borders.
    FitCassetteVisibleWindow(window_handle_,
                            MonitorFromWindow(window_handle_, MONITOR_DEFAULTTONEAREST),
                            kCassetteVisibleWidth, kCassetteVisibleHeight, true, nullptr);
  }
  return was_visible;
}
'@
# Normalize generated line endings before exact template edits.
$frame=$frame.Replace("`r`n","`n")
if(!$frame.Contains($showOld.Replace("`r`n","`n"))){throw 'Unexpected Win32 Show template'}
$frame=$frame.Replace($showOld.Replace("`r`n","`n"),$showNew.Replace("`r`n","`n"))
$frame=$frame.Replace('case WM_DESTROY:',"case WM_DESTROY:`n      RemovePropW(hwnd, L`"CassetteDropInitialVisibleSize`");")
$dpiNew=@'
    case WM_GETMINMAXINFO: {
      auto info = reinterpret_cast<MINMAXINFO*>(lparam);
      RECT work{};
      if (CassetteWorkArea(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &work)) {
        info->ptMinTrackSize.x = FitPhysical(kCassetteMinWidth, work.right - work.left);
        info->ptMinTrackSize.y = FitPhysical(kCassetteMinHeight, work.bottom - work.top);
        return 0;
      }
      break;
    }
    case WM_DPICHANGED: {
      auto suggested = reinterpret_cast<RECT*>(lparam);
      if (IsZoomed(hwnd)) {
        // Normal maximized window behavior across monitors.
        SetWindowPos(hwnd, nullptr, suggested->left, suggested->top,
                     suggested->right - suggested->left, suggested->bottom - suggested->top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
        return 0;
      }
      RECT old_outer{};
      if (GetWindowRect(hwnd, &old_outer)) {
        RECT old_visible = CassetteVisibleFrame(hwnd, old_outer);
        // Preserve the user's current physical visible dimensions if the new work area fits.
        FitCassetteVisibleWindow(hwnd, MonitorFromRect(suggested, MONITOR_DEFAULTTONEAREST),
            old_visible.right - old_visible.left, old_visible.bottom - old_visible.top,
            false, suggested);
      }
      return 0;
    }
'@
$dpiPattern='(?s)    case WM_DPICHANGED:\s*\{.*?\n    \}\s*\n(?=    case WM_SIZE:)'
if([regex]::Matches($frame,$dpiPattern).Count -ne 1){throw 'Unexpected Win32 DPI handler template'}
$frame=[regex]::Replace($frame,$dpiPattern,$dpiNew.Replace("`r`n","`n") + "`n")
[IO.File]::WriteAllText($win32,$frame,[Text.UTF8Encoding]::new($false))
if($IconPath){
  Copy-Item -LiteralPath $IconPath -Destination (Join-Path $ProjectDirectory 'windows\runner\resources\app_icon.ico') -Force
}
# Review-only Store distribution metadata. Preserve the accepted owner
# app source/UI/transfer logic; patch only generated Windows resource metadata.
if($StorePayloadReview){
  $rc=Join-Path $ProjectDirectory 'windows\runner\Runner.rc'
  $resource=Get-Content -LiteralPath $rc -Raw
  $versionLine=(Get-Content -LiteralPath (Join-Path $ProjectDirectory 'pubspec.yaml') | Select-String '^version: ([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$').Matches
  if($versionLine.Count -ne 1){throw 'Expected exact semver+build from pubspec'}
  $semver=$versionLine[0].Groups[1].Value
  foreach($pair in @(
    @('VALUE "FileDescription", "mobile"','VALUE "FileDescription", "CassetteDrop native Windows"'),
    @('VALUE "InternalName", "mobile"','VALUE "InternalName", "CassetteDrop"'),
    @('VALUE "OriginalFilename", "mobile.exe"','VALUE "OriginalFilename", "CassetteDrop.exe"'),
    @('VALUE "ProductName", "mobile"','VALUE "ProductName", "CassetteDrop"'),
    @('VALUE "ProductVersion", VERSION_AS_STRING',('VALUE "ProductVersion", "'+$semver+'"'))
  )){
    if([regex]::Matches($resource,[regex]::Escape($pair[0])).Count -ne 1){throw "Unexpected generated PE resource: $($pair[0])"}
    $resource=$resource.Replace($pair[0],$pair[1])
  }
  [IO.File]::WriteAllText($rc,$resource,[Text.UTF8Encoding]::new($false))
}
Push-Location $ProjectDirectory
try {
  RunFlutter pub get
  & python (Join-Path $SourceRoot 'collect-native-notices.py') $ProjectDirectory $SourceRoot
  if($LASTEXITCODE -ne 0){throw 'Resolved notice collection failed'}
  if($VisualReviewOnly){
    if($InstallerSmoke){throw 'Review-only mode cannot package or install'}
    $reviewPng=Join-Path $env:RUNNER_TEMP 'cassettedrop-mini-visual.png'
    & (Join-Path $SourceRoot 'run-mini-visual-probe.ps1') -ProjectDirectory $ProjectDirectory -PngPath $reviewPng
    if(!(Test-Path -LiteralPath $reviewPng)){throw 'Actual native Mini visual review screenshot missing'}
    Write-Host 'Review-only native output, no production installer or package generated'
    return
  }
  RunFlutter analyze --no-fatal-infos --no-fatal-warnings
  if(Test-Path 'test'){RunFlutter test}
  if($StorePayloadReview){RunFlutter test --dart-define=CASSETTEDROP_STORE_BUILD=true test/store_update_policy_test.dart}
  # Opt-in Flutter widget renders of actual application palettes/layouts. These
  # are distinct from the native top-level HWND screenshot, never shipped.
  RunFlutter test --dart-define=CASSETTE_THEME_REVIEW=true --update-goldens test/theme_review_test.dart
  $themeOut=Join-Path $env:RUNNER_TEMP 'cassettedrop-theme-review'
  if(Test-Path $themeOut){throw 'Choose fresh theme review directory'}
  New-Item -ItemType Directory -Path $themeOut | Out-Null
  foreach($mode in @('dark','light')){foreach($accent in @('9cefe4','ff2d46','8d47ff','ffff00')){foreach($view in @('share','settings')){
    $image="theme-review-$mode-$accent-$view.png"
    $file=Join-Path $ProjectDirectory "test\goldens\$image"
    if(!(Test-Path -LiteralPath $file)){throw "Theme test render missing: $image"}
    $bytes=[IO.File]::ReadAllBytes($file)
    if($bytes.Length -lt 25 -or ([BitConverter]::ToString($bytes,0,8)) -ne '89-50-4E-47-0D-0A-1A-0A' -or ([Text.Encoding]::ASCII.GetString($bytes,12,4)) -ne 'IHDR'){throw "Theme render invalid PNG: $image"}
    $width=[int]$bytes[16]*16777216+[int]$bytes[17]*65536+[int]$bytes[18]*256+[int]$bytes[19]
    $height=[int]$bytes[20]*16777216+[int]$bytes[21]*65536+[int]$bytes[22]*256+[int]$bytes[23]
    if($width -ne 1170 -or $height -ne 764){throw "Unexpected theme render dimensions: $image"}
    Copy-Item -LiteralPath $file -Destination (Join-Path $themeOut $image)
  }}}
  if(@(Get-ChildItem -LiteralPath $themeOut -Filter '*.png' -File).Count -ne 16){throw 'Theme review set incomplete'}
  Write-Host 'PASS 16 actual Flutter widget-test renders (not native HWND screenshots)'
  # Real native libWebRTC regression gate, alternate entrypoint only. Never package it.
  $probeScript=Join-Path $SourceRoot 'run-quick-pair-probe.ps1'
  $probeResult=Join-Path $env:RUNNER_TEMP 'native-probe.json'
  if(!(Test-Path $probeScript)){throw 'Native WebRTC probe source missing'}
  & $probeScript -ProjectDirectory $ProjectDirectory -OutputPath $probeResult
  if(!(Test-Path $probeResult)){throw 'Native WebRTC probe result missing'}
  $probe=Get-Content -LiteralPath $probeResult -Raw | ConvertFrom-Json
  if($probe.secureVaultProbe.writeRead -ne $true -or $probe.secureVaultProbe.deleted -ne $true){throw 'Actual Windows secure vault write/read/delete verification failed'}
  Write-Host 'PASS actual native Windows secure vault write/read/delete fixture'
  $explicit=$probe.explicitDataOnlyOffer
  if($explicit.nativeOfferShape.mLineCount -ne 1 -or $explicit.nativeOfferShape.media[0].media -ne 'application' -or $explicit.validatorOutcome -ne 'accepted' -or $explicit.quickPairTokenCreated -ne $true){throw 'Actual native data-only offer did not pass strict LAN validation and token creation'}
  if($explicit.nativeDefaultAnswerShape.mLineCount -ne 1 -or $explicit.nativeDefaultAnswerShape.media[0].media -ne 'application' -or $explicit.localDataChannelBytesVerified -ne $true){throw 'Actual native default-answer compatibility/data-channel fixture failed'}
  if($probe.productionQuickPair.quickPairTokenCreated -ne $true -or $probe.productionQuickPair.closed -ne $true){throw 'Actual production Quick Pair token generation/cleanup failed'}
  Write-Host 'PASS actual native data-only offer, strict LAN token, default-answer compatibility, local bytes and production controller'
  $appSo=Join-Path $ProjectDirectory 'build\windows\x64\runner\Release\data\app.so'
  if(!(Test-Path $appSo)){throw 'Native probe compiled app missing'}
  $probeHash=(Get-FileHash $appSo -Algorithm SHA256).Hash
  # Build actual shared Mini component in an independent owned-window review target.
  $visualScript=Join-Path $SourceRoot 'run-mini-visual-probe.ps1'
  $visualPng=Join-Path $env:RUNNER_TEMP 'cassettedrop-mini-visual.png'
  if(!(Test-Path $visualScript)){throw 'Mini visual diagnostic script missing'}
  & $visualScript -ProjectDirectory $ProjectDirectory -PngPath $visualPng
  if(!(Test-Path $visualPng)){throw 'Actual native Mini screenshot missing'}
  $visualHash=(Get-FileHash $appSo -Algorithm SHA256).Hash
  if($visualHash -eq $probeHash){throw 'Mini visual diagnostic entrypoint did not replace WebRTC diagnostic'}
  if($StorePayloadReview){RunFlutter build windows --release --target lib/main.dart --dart-define=CASSETTEDROP_STORE_BUILD=true}else{RunFlutter build windows --release --target lib/main.dart}
  $productionHash=(Get-FileHash $appSo -Algorithm SHA256).Hash
  if($productionHash -eq $probeHash -or $productionHash -eq $visualHash){throw 'Production Flutter app still contains diagnostic entrypoint'}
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
if($StorePayloadReview){
  $collector=Join-Path $SourceRoot 'future-store-msix\collect-store-payload-evidence.ps1'
  if(!(Test-Path -LiteralPath $collector)){throw 'Store review evidence collector missing'}
  & $collector -ProjectDirectory $ProjectDirectory -SourceRoot $SourceRoot -ReleaseDirectory $release -OutputDirectory $OutputDirectory
  return # No NSIS, app-local CRT, installer, signing or MSIX packaging.
}
New-Item -ItemType Directory -Path $OutputDirectory | Out-Null
$stage=Join-Path $OutputDirectory 'payload'
Copy-Item -LiteralPath $release -Destination $stage -Recurse
$collected=Join-Path $ProjectDirectory 'assets\third_party_notices.txt'
$builtNotice=Join-Path $stage 'data\flutter_assets\assets\third_party_notices.txt'
if(!(Test-Path $builtNotice) -or ((Get-FileHash $collected).Hash -ne (Get-FileHash $builtNotice).Hash)){throw 'Native notice asset missing or differs from resolved build notice'}
$noticePath=Join-Path $OutputDirectory 'THIRD_PARTY_NOTICES.txt'
$licensePath=Join-Path $OutputDirectory 'LICENSE.txt'
Copy-Item -LiteralPath $collected -Destination $noticePath
Copy-Item -LiteralPath (Join-Path $SourceRoot '..\LICENSE') -Destination $licensePath
Copy-Item -LiteralPath $noticePath,$licensePath -Destination $stage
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
Compress-Archive -LiteralPath @($setup,$setupReadme,$noticePath,$licensePath) -DestinationPath $zip -CompressionLevel Optimal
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
  [StructLayout(LayoutKind.Sequential)] public struct MonitorInfo { public uint Size; public Rect Monitor, Work; public uint Flags; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hwnd,int attribute,out Rect rect,int size);
  [DllImport("user32.dll", EntryPoint="GetWindowLongPtrW")] public static extern IntPtr GetStyle(IntPtr hwnd,int nIndex);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr hwnd,uint flags);
  [DllImport("user32.dll", CharSet=CharSet.Auto)] public static extern bool GetMonitorInfo(IntPtr monitor,ref MonitorInfo info);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd,IntPtr after,int x,int y,int cx,int cy,uint flags);
  public static Rect Visible(IntPtr hwnd) {
    Rect rect;
    if(DwmGetWindowAttribute(hwnd,9,out rect,Marshal.SizeOf<Rect>())==0 && rect.Right>rect.Left && rect.Bottom>rect.Top) return rect;
    if(!GetWindowRect(hwnd,out rect)) throw new Exception("Window rect unavailable");
    return rect;
  }
  public static Rect WorkArea(IntPtr hwnd) {
    var info=new MonitorInfo{Size=(uint)Marshal.SizeOf<MonitorInfo>()};
    if(!GetMonitorInfo(MonitorFromWindow(hwnd,2),ref info)) throw new Exception("Work area unavailable");
    return info.Work;
  }
}
'@
     Start-Sleep -Milliseconds 500
     $rect=[CassetteWindowCheck]::Visible($handle)
     $work=[CassetteWindowCheck]::WorkArea($handle)
     $style=[CassetteWindowCheck]::GetStyle($handle,-16).ToInt64()
     if(($style -band 0x00040000) -eq 0 -or ($style -band 0x00010000) -eq 0){throw 'Window resize/maximize styles missing'}
     $dpi=[CassetteWindowCheck]::GetDpiForWindow($handle)
     if($dpi -eq 0){$dpi=96}
     $width=$rect.Right-$rect.Left;$height=$rect.Bottom-$rect.Top
     $expectedWidth=[math]::Min(1170,$work.Right-$work.Left)
     $expectedHeight=[math]::Min(764,$work.Bottom-$work.Top)
     if([math]::Abs($width-$expectedWidth) -gt 2 -or [math]::Abs($height-$expectedHeight) -gt 2){throw "Visible physical size mismatch: ${width}x${height}, expected ${expectedWidth}x${expectedHeight}"}
     Write-Host "Actual native visible window: ${width}x${height} physical pixels at ${dpi} DPI, normal resize/maximize styles confirmed"
     $outer=[CassetteWindowCheck+Rect]::new()
     if(![CassetteWindowCheck]::GetWindowRect($handle,[ref]$outer)){throw 'Outer geometry unavailable'}
     $smallerWidth=[math]::Max(680,$outer.Right-$outer.Left-120)
     $smallerHeight=[math]::Max(460,$outer.Bottom-$outer.Top-100)
     if(![CassetteWindowCheck]::SetWindowPos($handle,[IntPtr]::Zero,0,0,$smallerWidth,$smallerHeight,0x16)){throw 'Resize observation failed'}
     Start-Sleep -Milliseconds 500
     $resized=[CassetteWindowCheck]::Visible($handle)
     $resizedWidth=$resized.Right-$resized.Left
     $resizedHeight=$resized.Bottom-$resized.Top
     if($resizedWidth -ge $width -or $resizedHeight -ge $height){throw 'Window cannot be resized smaller'}
     Write-Host "Actual smaller resize: ${resizedWidth}x${resizedHeight} physical pixels"
   }else{Write-Host 'Hosted runner did not expose a native desktop window; physical geometry remains unverified.'}
 }finally{if(!$appProc.HasExited){$appProc.CloseMainWindow()|Out-Null;if(!$appProc.WaitForExit(5000)){$appProc.Kill();$appProc.WaitForExit()}}}
 $uninstall=Join-Path $installed 'Uninstall.exe'
 $p=Start-Process -FilePath $uninstall -ArgumentList '/S' -Wait -PassThru
 if($p.ExitCode -ne 0 -or (Test-Path $installedExe)){throw 'Uninstall smoke failed'}
 Write-Host 'Installer/uninstaller smoke passed (application runtime and peer-to-peer transfers remain unverified).'
}
Write-Host "Native Windows artifacts ready: $OutputDirectory"
