Unicode true
ManifestDPIAware true
SetCompressor /SOLID lzma

!include "LogicLib.nsh"
!include "MUI2.nsh"
!include "FileFunc.nsh"
!include "Sections.nsh"
!include "WinVer.nsh"
!include "x64.nsh"

!define APP_UNINSTALL "Software\Microsoft\Windows\CurrentVersion\Uninstall\SystemSound"
!define ENGINE_UNINSTALL "Software\Microsoft\Windows\CurrentVersion\Uninstall\SystemSoundEngine"
!define PROJECT_URL "https://github.com/oigorbrazil/equalizer-app"

OutFile "${SETUP_OUTPUT}"
Icon "${PROJECT_ROOT}\PeaceFrontend\Peace\Images\icon.ico"
UninstallIcon "${PROJECT_ROOT}\PeaceFrontend\Peace\Images\icon.ico"
VIProductVersion "${APP_VERSION}"
VIAddVersionKey "ProductVersion" "${APP_VERSION}"
VIAddVersionKey "FileVersion" "${APP_VERSION}"
VIAddVersionKey "ProductName" "System Sound"
VIAddVersionKey "CompanyName" "System Sound"
VIAddVersionKey "LegalCopyright" "System Sound contributors"

!ifdef ENGINE_STAGE
  Name "Motor de áudio do System Sound"
  VIAddVersionKey "FileDescription" "Instala o motor de áudio do System Sound"
  RequestExecutionLevel admin
  InstallDir "$PROGRAMFILES64\EqualizerOpus"
  SilentInstall silent
  !insertmacro MUI_UNPAGE_CONFIRM
  !insertmacro MUI_UNPAGE_INSTFILES
!else
  Name "System Sound"
  VIAddVersionKey "FileDescription" "Instalador do System Sound"
  RequestExecutionLevel user
  InstallDir "$LOCALAPPDATA\Programs\System Sound"
  InstallDirRegKey HKCU "${APP_UNINSTALL}" "InstallLocation"
  !define MUI_ABORTWARNING
  !insertmacro MUI_PAGE_WELCOME
  !insertmacro MUI_PAGE_LICENSE "${PROJECT_ROOT}\License.txt"
  !insertmacro MUI_PAGE_COMPONENTS
  !insertmacro MUI_PAGE_DIRECTORY
  !insertmacro MUI_PAGE_INSTFILES
  !define MUI_FINISHPAGE_RUN "$INSTDIR\SystemSound.exe"
  !insertmacro MUI_PAGE_FINISH
  !insertmacro MUI_UNPAGE_CONFIRM
  !insertmacro MUI_UNPAGE_INSTFILES
!endif

!insertmacro MUI_LANGUAGE "PortugueseBR"

!macro VerifyPlatform
  ${IfNot} ${IsNativeAMD64}
  ${OrIfNot} ${AtLeastWin10}
    MessageBox MB_OK|MB_ICONSTOP "Este instalador requer Windows 10 ou 11 x64." /SD IDOK
    SetErrorLevel 1
    Quit
  ${EndIf}
!macroend

!ifdef ENGINE_STAGE
  Function .onInit
    !insertmacro VerifyPlatform
    SetRegView 64
    StrCpy $INSTDIR "$PROGRAMFILES64\EqualizerOpus"
  FunctionEnd

  Section
    InitPluginsDir
    SetOutPath "$PLUGINSDIR"
    File "${PROJECT_ROOT}\Engine\Install-OpusEngine.ps1"
    File "${ENGINE_FILES}\EqualizerOpusAPO.dll"
    File "${ENGINE_FILES}\OpusDevice.exe"
    File "${ENGINE_FILES}\sndfile.dll"
    File "${ENGINE_FILES}\fftw3f.dll"
    File "${ENGINE_FILES}\msvcp140.dll"
    File "${ENGINE_FILES}\vcruntime140.dll"
    File "${ENGINE_FILES}\vcruntime140_1.dll"

    ${DisableX64FSRedirection}
    nsExec::ExecToLog '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PLUGINSDIR\Install-OpusEngine.ps1" -Source "$PLUGINSDIR" -Target "$INSTDIR"'
    Pop $0
    ${EnableX64FSRedirection}
    ${If} $0 != 0
      SetErrorLevel 1
      Quit
    ${EndIf}

    WriteUninstaller "$INSTDIR\UninstallEngine.exe"
    WriteRegStr HKLM "${ENGINE_UNINSTALL}" "DisplayName" "System Sound - Motor de áudio"
    WriteRegStr HKLM "${ENGINE_UNINSTALL}" "UninstallString" '"$INSTDIR\UninstallEngine.exe"'
    WriteRegStr HKLM "${ENGINE_UNINSTALL}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKLM "${ENGINE_UNINSTALL}" "DisplayVersion" "${APP_VERSION}"
    WriteRegStr HKLM "${ENGINE_UNINSTALL}" "Publisher" "System Sound"
    WriteRegStr HKLM "${ENGINE_UNINSTALL}" "URLInfoAbout" "${PROJECT_URL}"
    WriteRegDWORD HKLM "${ENGINE_UNINSTALL}" "NoModify" 1
    WriteRegDWORD HKLM "${ENGINE_UNINSTALL}" "NoRepair" 1

    ${GetParameters} $1
    ClearErrors
    ${GetOptions} $1 "/DEFAULTDEVICE" $2
    IfErrors done
    nsExec::ExecToLog '"$INSTDIR\OpusDevice.exe" install default'
    Pop $0
    ${If} $0 == 3
      SetErrorLevel 3
      Quit
    ${ElseIf} $0 != 0
      SetErrorLevel 2
      Quit
    ${EndIf}
    done:
  SectionEnd

  Function un.onInit
    !insertmacro VerifyPlatform
    SetRegView 64
    StrCpy $INSTDIR "$PROGRAMFILES64\EqualizerOpus"
  FunctionEnd

  Section "Uninstall"
    InitPluginsDir
    SetOutPath "$PLUGINSDIR"
    File "${PROJECT_ROOT}\Engine\Install-OpusEngine.ps1"
    ${DisableX64FSRedirection}
    nsExec::ExecToLog '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PLUGINSDIR\Install-OpusEngine.ps1" -Target "$INSTDIR" -Uninstall'
    Pop $0
    ${EnableX64FSRedirection}
    ${If} $0 != 0
      MessageBox MB_OK|MB_ICONSTOP "Não foi possível remover o motor de áudio. Veja os detalhes da desinstalação." /SD IDOK
      SetErrorLevel 1
      Abort
    ${EndIf}
    DeleteRegKey HKLM "${ENGINE_UNINSTALL}"
    Delete "$INSTDIR\UninstallEngine.exe"
    RMDir "$INSTDIR"
  SectionEnd
!else
  Section "Motor de áudio" Engine
    InitPluginsDir
    SetOutPath "$PLUGINSDIR"
    File /oname=EngineSetup.exe "${ENGINE_SETUP}"
    File "${PROJECT_ROOT}\Setup\Run-EqualizerEngineSetup.ps1"

    StrCpy $1 ""
    MessageBox MB_YESNO|MB_ICONQUESTION "Ativar o System Sound na saída de áudio padrão do Windows?" /SD IDNO IDNO installEngine
    StrCpy $1 "-DefaultDevice"
    installEngine:
    nsExec::ExecToLog '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PLUGINSDIR\Run-EqualizerEngineSetup.ps1" -Setup "$PLUGINSDIR\EngineSetup.exe" $1'
    Pop $0
    ${If} $0 == 3
      MessageBox MB_OK|MB_ICONEXCLAMATION "O motor foi instalado. A saída padrão já usa o Equalizer APO original. Use outra saída ou remova o APO original desse dispositivo para ativar o System Sound." /SD IDOK
    ${ElseIf} $0 == 2
      MessageBox MB_OK|MB_ICONEXCLAMATION "O motor foi instalado. Abra Configurações no System Sound para escolher o dispositivo de áudio." /SD IDOK
    ${ElseIf} $0 != 0
      MessageBox MB_OK|MB_ICONSTOP "A instalação do motor de áudio foi interrompida (código $0)." /SD IDOK
      SetErrorLevel 1
      Abort
    ${EndIf}
  SectionEnd

  Section "Aplicativo System Sound" App
    SectionIn RO
    SetShellVarContext current
    SetOutPath "$INSTDIR"
    ClearErrors
    File /oname=SystemSound.exe "${APP_BINARY}"
    IfErrors appError
    File "${PROJECT_ROOT}\License.txt"
    IfErrors appError
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    IfErrors appError
    CreateShortcut "$SMPROGRAMS\System Sound.lnk" "$INSTDIR\SystemSound.exe"
    WriteRegStr HKCU "${APP_UNINSTALL}" "DisplayName" "System Sound"
    WriteRegStr HKCU "${APP_UNINSTALL}" "DisplayVersion" "${APP_VERSION}"
    WriteRegStr HKCU "${APP_UNINSTALL}" "DisplayIcon" "$INSTDIR\SystemSound.exe"
    WriteRegStr HKCU "${APP_UNINSTALL}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "${APP_UNINSTALL}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegStr HKCU "${APP_UNINSTALL}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
    WriteRegStr HKCU "${APP_UNINSTALL}" "Publisher" "System Sound"
    WriteRegStr HKCU "${APP_UNINSTALL}" "URLInfoAbout" "${PROJECT_URL}"
    WriteRegDWORD HKCU "${APP_UNINSTALL}" "NoModify" 1
    WriteRegDWORD HKCU "${APP_UNINSTALL}" "NoRepair" 1
    Goto appDone
    appError:
    MessageBox MB_OK|MB_ICONSTOP "Não foi possível gravar o aplicativo. Feche o System Sound e tente novamente." /SD IDOK
    SetErrorLevel 1
    Abort
    appDone:
  SectionEnd

  Function .onInit
    !insertmacro VerifyPlatform
    ${GetParameters} $0
    ClearErrors
    ${GetOptions} $0 "/NOENGINE" $1
    IfErrors done
    !insertmacro UnselectSection ${Engine}
    done:
  FunctionEnd

  !insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
    !insertmacro MUI_DESCRIPTION_TEXT ${Engine} "Instala o processamento de áudio no Windows. Requer autorização de administrador."
    !insertmacro MUI_DESCRIPTION_TEXT ${App} "Instala a interface, cria um atalho no menu Iniciar e inicia o System Sound com o Windows. Os perfis ficam em Documentos\System Sound."
  !insertmacro MUI_FUNCTION_DESCRIPTION_END

  Section "Uninstall"
    SetShellVarContext current
    ClearErrors
    Delete "$INSTDIR\SystemSound.exe"
    IfErrors appUninstallError
    Delete "$INSTDIR\License.txt"
    Delete "$SMPROGRAMS\System Sound.lnk"
    Delete "$SMSTARTUP\System Sound.lnk"
    DeleteRegKey HKCU "${APP_UNINSTALL}"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
    Goto appUninstallDone
    appUninstallError:
    MessageBox MB_OK|MB_ICONSTOP "Feche o System Sound para concluir a desinstalação." /SD IDOK
    SetErrorLevel 1
    Abort
    appUninstallDone:
  SectionEnd
!endif
