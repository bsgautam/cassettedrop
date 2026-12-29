Unicode True
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!ifndef PAYLOAD
  !error "Set PAYLOAD to the compiled native Flutter Windows release folder."
!endif
!ifndef OUTPUT
  !error "Set OUTPUT to the output installer filename."
!endif

Name "CassetteDrop"
OutFile "${OUTPUT}"
InstallDir "$LOCALAPPDATA\CassetteDrop"
InstallDirRegKey HKCU "Software\CassetteDrop" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma
BrandingText "CassetteDrop Native"
VIProductVersion "0.1.7.0"
VIAddVersionKey /LANG=1033 "ProductName" "CassetteDrop"
VIAddVersionKey /LANG=1033 "ProductVersion" "0.1.7"
VIAddVersionKey /LANG=1033 "FileVersion" "0.1.7"
VIAddVersionKey /LANG=1033 "FileDescription" "CassetteDrop native Flutter Windows x64 preview installer"
!ifdef APPICON
  !define MUI_ICON "${APPICON}"
  !define MUI_UNICON "${APPICON}"
!endif
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TITLE "CassetteDrop Native"
!define MUI_WELCOMEPAGE_TEXT "Install the native Flutter Windows x64 preview of CassetteDrop. Close any previous CassetteDrop window before installing."
!define MUI_FINISHPAGE_TEXT "Open the native CassetteDrop app from the Start menu. No browser launcher is required."
!define MUI_FINISHPAGE_RUN "$INSTDIR\native\CassetteDrop.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Open CassetteDrop now"
!define MUI_FINISHPAGE_RUN_NOTCHECKED
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Section "CassetteDrop Native" Required
  SectionIn RO
  SetShellVarContext current
  SetOutPath "$INSTDIR\native"
  File /r "${PAYLOAD}\*"
  CreateShortcut "$SMPROGRAMS\CassetteDrop.lnk" "$INSTDIR\native\CassetteDrop.exe"
  SetOutPath "$INSTDIR"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  WriteRegStr HKCU "Software\CassetteDrop" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "DisplayName" "CassetteDrop"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "DisplayVersion" "0.1.7 Native Preview"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "Publisher" "CassetteDrop"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "DisplayIcon" "$INSTDIR\native\CassetteDrop.exe"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "NoModify" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "NoRepair" 1
  ${GetSize} "$INSTDIR\native" "/S=0K" $0 $1 $2
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop" "EstimatedSize" $0
SectionEnd

; Optional shortcut is selected by default and only creates our own link.
Section "Create desktop shortcut" DesktopShortcut
  SetShellVarContext current
  SetOutPath "$INSTDIR\native"
  ReadRegDWORD $0 HKCU "Software\CassetteDrop" "DesktopShortcutCreated"
  ${If} $0 != 1
    IfFileExists "$DESKTOP\CassetteDrop.lnk" shortcut_done
  ${EndIf}
  ClearErrors
  CreateShortcut "$DESKTOP\CassetteDrop.lnk" "$INSTDIR\native\CassetteDrop.exe"
  IfErrors shortcut_done
  WriteRegDWORD HKCU "Software\CassetteDrop" "DesktopShortcutCreated" 1
  shortcut_done:
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  Delete "$SMPROGRAMS\CassetteDrop.lnk"
  ReadRegDWORD $0 HKCU "Software\CassetteDrop" "DesktopShortcutCreated"
  ${If} $0 == 1
    Delete "$DESKTOP\CassetteDrop.lnk"
  ${EndIf}
  ; Only the exact installer-owned native app directory and old launcher files.
  ; Downloads, browser data and user preferences are not deleted.
  RMDir /r "$INSTDIR\native"
  Delete "$INSTDIR\CassetteDrop.cmd"
  Delete "$INSTDIR\CassetteDrop.ico"
  Delete "$INSTDIR\Uninstall-CassetteDrop.cmd"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CassetteDrop"
  DeleteRegKey HKCU "Software\CassetteDrop"
SectionEnd

; CI and unattended installs can explicitly opt out, equivalent to clearing the checkbox.
Function .onInit
  ${GetParameters} $R0
  ClearErrors
  ${GetOptions} $R0 "/NODESKTOPSHORTCUT" $R1
  IfErrors shortcut_default
  SectionSetFlags ${DesktopShortcut} 0
  shortcut_default:
FunctionEnd
