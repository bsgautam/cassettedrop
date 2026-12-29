Unicode True
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"

Name "CassetteDrop"
OutFile "CassetteDrop-Setup.exe"
InstallDir "$LOCALAPPDATA\CassetteDrop"
InstallDirRegKey HKCU "Software\CassetteDrop" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma
BrandingText "CassetteDrop"
VIProductVersion "1.0.1.0"
VIAddVersionKey /LANG=1033 "ProductName" "CassetteDrop"
VIAddVersionKey /LANG=1033 "ProductVersion" "1.0.1"
VIAddVersionKey /LANG=1033 "FileVersion" "1.0.1"
VIAddVersionKey /LANG=1033 "FileDescription" "CassetteDrop browser app launcher installer"
VIAddVersionKey /LANG=1033 "LegalCopyright" "Copyright CassetteDrop contributors"
ShowInstDetails show
ShowUninstDetails show

!define MUI_ICON "CassetteDrop.ico"
!define MUI_UNICON "CassetteDrop.ico"
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TITLE "Welcome to CassetteDrop"
!define MUI_WELCOMEPAGE_TEXT "Install the CassetteDrop browser app launcher. It opens CassetteDrop in Edge or Chrome for direct encrypted file transfers. No administrator privileges or background services are required."
!define MUI_FINISHPAGE_TEXT "CassetteDrop is ready to open from your Start menu. File transfers run in your browser; keep it open during transfers."
!define MUI_FINISHPAGE_RUN "$INSTDIR\CassetteDrop.cmd"
!define MUI_FINISHPAGE_RUN_TEXT "Open CassetteDrop now"
!define MUI_FINISHPAGE_RUN_FUNCTION LaunchCassetteDrop

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function LaunchCassetteDrop
    ExecShell "open" "$INSTDIR\CassetteDrop.cmd"
FunctionEnd

Section "CassetteDrop" Required
    SectionIn RO
    SetShellVarContext current
    SetOutPath "$INSTDIR"
    File "CassetteDrop.cmd"
    File "CassetteDrop.ico"
    CreateShortcut "$SMPROGRAMS\CassetteDrop.lnk" "$INSTDIR\CassetteDrop.cmd" "" "$INSTDIR\CassetteDrop.ico"
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    WriteRegStr HKCU "Software\CassetteDrop" "InstallDir" "$INSTDIR"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "DisplayName" "CassetteDrop"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "DisplayVersion" "1.0.1"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "Publisher" "CassetteDrop"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "DisplayIcon" "$INSTDIR\CassetteDrop.ico"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "NoModify" 1
    WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "NoRepair" 1
    ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
    WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "EstimatedSize" $0
SectionEnd

Section "Uninstall"
    SetShellVarContext current
    Delete "$SMPROGRAMS\CassetteDrop.lnk"
    Delete "$INSTDIR\CassetteDrop.cmd"
    Delete "$INSTDIR\CassetteDrop.ico"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
    DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop"
    DeleteRegKey HKCU "Software\CassetteDrop"
SectionEnd
