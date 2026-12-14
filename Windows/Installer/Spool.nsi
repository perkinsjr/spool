; build.py supplies ARCH, SOURCE, DEST, VERSION, SIZE and the exact uninstall manifest.
Unicode True
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "WinVer.nsh"
!include "x64.nsh"
!define UNINSTALL "Software\Microsoft\Windows\CurrentVersion\Uninstall\Spool"
!define FILEAPP "Software\Classes\Applications\Spool.exe"

Name "Spool"
OutFile "${DEST}"
InstallDir "$LOCALAPPDATA\Programs\Spool"
RequestExecutionLevel user
ManifestDPIAware true
ManifestSupportedOS all
SetCompressor /SOLID lzma
SetCompressorDictSize 32
SetDatablockOptimize on
BrandingText "Spool for Windows"
VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "Spool"
VIAddVersionKey "CompanyName" "Spool"
VIAddVersionKey "FileDescription" "Spool for Windows (${ARCH})"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "Spool contributors"

!define MUI_ICON "../Spool/Assets/Spool.ico"
!define MUI_UNICON "../Spool/Assets/Spool.ico"
!define MUI_WELCOMEFINISHPAGE_BITMAP "Brand.bmp"
!define MUI_UNWELCOMEFINISHPAGE_BITMAP "Brand.bmp"
!define MUI_WELCOMEFINISHPAGE_BITMAP_STRETCH "FitControl"
!define MUI_WELCOMEPAGE_TITLE "Install Spool"
!define MUI_WELCOMEPAGE_TEXT "Search for movies and TV shows, download with TorBox and watch offline.$\r$\n$\r$\nSpool includes a local video player and installs for your Windows account. You can find it in the Start menu.$\r$\n$\r$\nClose Spool before updating.$\r$\n$\r$\nChoose Install to continue."
!define MUI_WELCOMEPAGE_NEXTBUTTON_TEXT "Install"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\Spool.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Open Spool"
!define MUI_FINISHPAGE_TITLE "Spool is ready"
!define MUI_FINISHPAGE_TEXT "Open Spool and choose TorBox to connect your account. You can also open a local video with Ctrl+O."
!insertmacro MUI_PAGE_FINISH
!define MUI_UNCONFIRMPAGE_TEXT_TOP "Uninstall Spool and remove the saved TorBox login from this PC? Your library, preferences and video files will be kept."
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

!macro MustBeClosed
    System::Call 'kernel32::OpenMutexW(i 0x00100000,i 0,w "Local\Spool.Media.1")p.r0'
    ${If} $0 != 0
        System::Call 'kernel32::CloseHandle(p r0)'
        MessageBox MB_OK|MB_ICONEXCLAMATION "Close Spool, then run setup again." /SD IDOK
        SetErrorLevel 2
        Abort
    ${EndIf}
!macroend

Function .onInit
    ${IfNot} ${AtLeastWin10}
        MessageBox MB_OK|MB_ICONSTOP "Spool requires Windows 10 or later." /SD IDOK
        SetErrorLevel 3
        Abort
    ${EndIf}
    !if "${ARCH}" == "arm64"
        ${IfNot} ${IsNativeARM64}
            MessageBox MB_OK|MB_ICONSTOP "This installer is for Windows on Arm. Use the x64 installer on an Intel or AMD PC." /SD IDOK
            SetErrorLevel 4
            Abort
        ${EndIf}
    !else
        ${IfNot} ${IsNativeAMD64}
            MessageBox MB_OK|MB_ICONSTOP "This installer requires 64-bit Windows on an Intel or AMD PC. Use the Arm64 installer on Windows on Arm." /SD IDOK
            SetErrorLevel 4
            Abort
        ${EndIf}
    !endif
    !insertmacro MustBeClosed
FunctionEnd

Function un.onInit
    !insertmacro MustBeClosed
FunctionEnd

Section "Spool"
    SetShellVarContext current
    SetRegView 64
    SetOutPath "$INSTDIR"
    File /r "${SOURCE}/*"
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    CreateShortCut "$SMPROGRAMS\Spool.lnk" "$INSTDIR\Spool.exe" "" "$INSTDIR\Spool.exe" 0
    WriteRegStr HKCU "${UNINSTALL}" "DisplayName" "Spool"
    WriteRegStr HKCU "${UNINSTALL}" "DisplayVersion" "${VERSION}"
    WriteRegStr HKCU "${UNINSTALL}" "Publisher" "Spool"
    WriteRegStr HKCU "${UNINSTALL}" "DisplayIcon" "$INSTDIR\Spool.exe,0"
    WriteRegStr HKCU "${UNINSTALL}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "${UNINSTALL}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegStr HKCU "${UNINSTALL}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
    WriteRegDWORD HKCU "${UNINSTALL}" "EstimatedSize" ${SIZE}
    WriteRegDWORD HKCU "${UNINSTALL}" "NoModify" 1
    WriteRegDWORD HKCU "${UNINSTALL}" "NoRepair" 1
    WriteRegStr HKCU "${FILEAPP}" "FriendlyAppName" "Spool"
    WriteRegStr HKCU "${FILEAPP}\shell\open\command" "" '"$INSTDIR\Spool.exe" "%1"'
    !include "${TYPES}"
    System::Call 'shell32::SHChangeNotify(i 0x08000000,i 0,p 0,p 0)'
SectionEnd

Section "Uninstall"
    SetShellVarContext current
    SetRegView 64
    Delete "$SMPROGRAMS\Spool.lnk"
    DeleteRegKey HKCU "${UNINSTALL}"
    DeleteRegKey HKCU "${FILEAPP}"
    Delete "$LOCALAPPDATA\Spool\TorBox.bin"
    !include "${CLEANUP}"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
    System::Call 'shell32::SHChangeNotify(i 0x08000000,i 0,p 0,p 0)'
SectionEnd
