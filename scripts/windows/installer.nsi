; Tag Explosion — Per-User NSIS Installer (Windows x64)
; Kein Administratorrecht erforderlich (HKCU + %LOCALAPPDATA%\Programs\TagExplosion).
; Alle kritischen Datei-/Registry-Operationen (atomarer MoveFileExW-Wechsel von current.json,
; UTF-16-Win32-PATH/Kontextmenü und eigentumsgeprüfte Versionsbereinigung) delegiert das Skript
; ohne PowerShell-Quoting direkt an launcher.exe.

Unicode True
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "Sections.nsh"

!ifndef APP_VERSION
  !error "APP_VERSION muss definiert werden (z. B. /DAPP_VERSION=0.61.2)"
!endif
!ifndef STAGE_DIR
  !error "STAGE_DIR muss auf das geprüfte Staging-Verzeichnis zeigen"
!endif
!ifndef OUTPUT_FILE
  !error "OUTPUT_FILE muss den Zielpfad der Setup-EXE angeben"
!endif

!define APP_NAME "Tag Explosion"
!define APP_PUBLISHER "Daniel Müller"
!define APP_UNINST_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\TagExplosion"
!define APP_PROGID "TagExplosion.MediaFile"
!define INSTALL_MARKER_TOKEN "tag-explosion-install-v1"

Name "${APP_NAME} ${APP_VERSION}"
OutFile "${OUTPUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\TagExplosion"
InstallDirRegKey HKCU "${APP_UNINST_KEY}" "InstallLocation"
RequestExecutionLevel user
SetCompressor /SOLID lzma
ManifestDPIAware true

!define MUI_ABORTWARNING
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "German"
!insertmacro MUI_LANGUAGE "English"

; Prüft, ob `$INSTDIR\.tagx-install-marker` exakt den produktspezifischen Marker enthält.
; Liefert `1` in $R8 bei gültigem Eigentumsnachweis, sonst `0`. Eine fremde `current.json` genügt nie!
Function CheckOwnedInstallMarker
  Push $0
  Push $1
  StrCpy $R8 "0"
  IfFileExists "$INSTDIR\.tagx-install-marker" 0 done_marker
  FileOpen $0 "$INSTDIR\.tagx-install-marker" r
  IfErrors done_marker
  FileRead $0 $1
  FileClose $0
  ; Zeilenende CR/LF am Ende abschneiden
trim_eol:
  StrCpy $0 $1 "" -1
  ${If} $0 == "$\r"
  ${OrIf} $0 == "$\n"
    StrCpy $1 $1 -1
    Goto trim_eol
  ${EndIf}
  ${If} $1 == "${INSTALL_MARKER_TOKEN}"
    StrCpy $R8 "1"
  ${EndIf}
done_marker:
  Pop $1
  Pop $0
FunctionEnd

; Prüft, ob $INSTDIR entweder leer/neu oder nachweislich eine eigene Tag-Explosion-Installation ist.
; Fremde belegte Verzeichnisse werden strikt abgewiesen, auch wenn sie eine fremde `current.json` enthalten.
Function VerifyInstallDirOwnership
  Push $0
  Push $1
  IfFileExists "$INSTDIR\*.*" 0 dir_ok
  Call CheckOwnedInstallMarker
  ${If} $R8 == "1"
    Goto dir_ok
  ${EndIf}
  FindFirst $0 $1 "$INSTDIR\*.*"
loop_check:
  StrCmp $1 "" dir_empty
  StrCmp $1 "." next_entry
  StrCmp $1 ".." next_entry
  FindClose $0
  Abort "Zielverzeichnis ist nicht leer und enthält keinen gültigen Tag-Explosion-Installationsmarker. Bitte einen leeren Zielordner wählen."
next_entry:
  FindNext $0 $1
  Goto loop_check
dir_empty:
  FindClose $0
dir_ok:
  Pop $1
  Pop $0
FunctionEnd

Function .onVerifyInstDir
  IfFileExists "$INSTDIR\*.*" 0 verify_ok
  Call CheckOwnedInstallMarker
  ${If} $R8 == "1"
    Goto verify_ok
  ${EndIf}
  Push $0
  Push $1
  FindFirst $0 $1 "$INSTDIR\*.*"
verify_loop:
  StrCmp $1 "" verify_empty
  StrCmp $1 "." verify_next
  StrCmp $1 ".." verify_next
  FindClose $0
  Pop $1
  Pop $0
  Abort
verify_next:
  FindNext $0 $1
  Goto verify_loop
verify_empty:
  FindClose $0
  Pop $1
  Pop $0
verify_ok:
FunctionEnd

; Prozess- und sitzungsübergreifend für genau diesen Installationsordner.
; OPEN_ALWAYS und FILE_FLAG_DELETE_ON_CLOSE lassen auch bei Abbruch keine
; Sperre zurück. Die Sperre gilt über die Lebenszeit des Helfers hinaus.
Var MaintenanceHandle
Var StagingDirectory

; Ausschließlich das von diesem Lauf exklusiv angelegte Entpackziel aufräumen.
Function .onInstFailed
  ${If} $StagingDirectory != ""
    SetOutPath "$INSTDIR"
    RMDir /r "$StagingDirectory"
  ${EndIf}
FunctionEnd
!macro BeginMaintenance
  System::Call 'kernel32::CreateFileW(w "$INSTDIR\.tagx-maintenance.lock", i 0x10000, i 0, p 0, i 4, i 0x04200000, p 0) p.r0'
  StrCpy $MaintenanceHandle $0
  ${If} $0 == -1
    Abort "Eine andere Installation oder Deinstallation läuft."
  ${EndIf}
!macroend

Section "!Tag Explosion (Kernprogramm)" SecCore
  SectionIn RO

  ; Fremde/belegte Zielverzeichnisse auch im stillen Modus (/S) abweisen.
  Call VerifyInstallDirOwnership
  CreateDirectory "$INSTDIR"
  !insertmacro BeginMaintenance

  ; 1. Niemals eine aktive oder als Rückfallziel vorhandene Version überschreiben.
  ; Ein abgebrochener Entpackvorgang darf den nächsten Versuch nicht blockieren.
  CreateDirectory "$INSTDIR\versions"
  IfFileExists "$INSTDIR\versions\${APP_VERSION}\*.*" 0 +2
    Abort "Diese Version ist bereits installiert. Der vorhandene Stand bleibt unverändert."
  SetOutPath "$INSTDIR"
  File "${STAGE_DIR}\.tagx-install-marker"
  ClearErrors
  GetTempFileName $R9 "$INSTDIR\versions"
  ${If} ${Errors}
    Abort "Kein freier temporärer Versionsordner."
  ${EndIf}
  Delete "$R9"
  System::Call 'kernel32::CreateDirectoryW(w R9, p 0) i.r0'
  ${If} $0 == 0
    Abort "Temporärer Versionsordner konnte nicht angelegt werden."
  ${EndIf}
  StrCpy $StagingDirectory "$R9"
  SetOutPath "$R9"
  File /r "${STAGE_DIR}\versions\${APP_VERSION}\*"

  ; 2. Stabile Einstiegspunkte + app-lokale MSVC-Runtime + Eigentumsmarker bereitstellen
  SetOutPath "$INSTDIR"
  File "${STAGE_DIR}\launcher.exe"
  File /nonfatal "${STAGE_DIR}\vcruntime140.dll"
  File /nonfatal "${STAGE_DIR}\vcruntime140_1.dll"
  SetOutPath "$INSTDIR\bin"
  File "${STAGE_DIR}\bin\tagx.exe"
  File /nonfatal "${STAGE_DIR}\bin\vcruntime140.dll"
  File /nonfatal "${STAGE_DIR}\bin\vcruntime140_1.dll"

  ; Den vollständigen Baum innerhalb desselben Volumes veröffentlichen.
  ClearErrors
  Rename "$R9" "$INSTDIR\versions\${APP_VERSION}"
  ${If} ${Errors}
    Abort "Die neue Version konnte nicht bereitgestellt werden."
  ${EndIf}

  StrCpy $StagingDirectory ""

  ; 3. current.json atomar per Win32 MoveFileExW aktivieren (previous bleibt für Rollback erhalten)
  ClearErrors
  ExecWait '"$INSTDIR\launcher.exe" --nsis-activate "${APP_VERSION}" "${__TIMESTAMP__}"' $0
  ; Nur bei Startfehler oder bestätigtem Abbruch vor dem Zeigerwechsel
  ; zurücknehmen. Bei unbekanntem Prozessabbruch könnte die Version aktiv sein.
  ${If} ${Errors}
  ${OrIf} $0 == 42
    ClearErrors
    Rename "$INSTDIR\versions\${APP_VERSION}" "$R9"
    ${Unless} ${Errors}
      StrCpy $StagingDirectory "$R9"
    ${EndUnless}
    Abort "current.json konnte nicht atomar aktiviert werden (Exit-Code $0)."
  ${ElseIf} $0 != 0
    Abort "Aktivierungsstatus unbekannt (Exit-Code $0). Die bereitgestellte Version bleibt erhalten."
  ${EndIf}

  ; 4. Startmenü-Verknüpfung & Uninstaller
  CreateDirectory "$SMPROGRAMS\${APP_NAME}"
  CreateShortCut "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk" "$INSTDIR\launcher.exe" "" "$INSTDIR\launcher.exe" 0
  WriteUninstaller "$INSTDIR\Uninstall.exe"

  ; 5. Per-User Uninstall-Metadaten + „Öffnen mit“ (HKCU)
  WriteRegStr HKCU "${APP_UNINST_KEY}" "DisplayName" "${APP_NAME}"
  WriteRegStr HKCU "${APP_UNINST_KEY}" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKCU "${APP_UNINST_KEY}" "Publisher" "${APP_PUBLISHER}"
  WriteRegStr HKCU "${APP_UNINST_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${APP_UNINST_KEY}" "DisplayIcon" "$INSTDIR\launcher.exe"
  WriteRegStr HKCU "${APP_UNINST_KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${APP_UNINST_KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${APP_UNINST_KEY}" "NoRepair" 1

  WriteRegStr HKCU "Software\Classes\Applications\TagExplosion.exe" "FriendlyAppName" "${APP_NAME}"
  WriteRegStr HKCU "Software\Classes\Applications\TagExplosion.exe\shell\open\command" "" '"$INSTDIR\launcher.exe" "%1"'
  WriteRegStr HKCU "Software\Classes\${APP_PROGID}" "" "${APP_NAME} Media File"
  WriteRegStr HKCU "Software\Classes\${APP_PROGID}\DefaultIcon" "" "$INSTDIR\launcher.exe,0"
  WriteRegStr HKCU "Software\Classes\${APP_PROGID}\shell\open\command" "" '"$INSTDIR\launcher.exe" "%1"'
SectionEnd

Section "CLI (tagx) im Benutzer-PATH eintragen" SecPath
  ; Direkter UTF-16-Win32-Registry-Aufruf über launcher.exe (kein PowerShell, kein Quoting-Risiko).
  ClearErrors
  ExecWait '"$INSTDIR\launcher.exe" --nsis-path-add' $0
  ${If} ${Errors}
  ${OrIf} $0 != 0
    DetailPrint "Hinweis: Benutzer-PATH konnte nicht aktualisiert werden (Exit-Code $0)."
  ${EndIf}
SectionEnd

Section /o "Explorer-Kontextmenü („Mit Tag Explosion öffnen“)" SecContextMenu
  ClearErrors
  ExecWait '"$INSTDIR\launcher.exe" --nsis-context-menu-add' $0
  ${If} ${Errors}
  ${OrIf} $0 != 0
    DetailPrint "Hinweis: Explorer-Kontextmenü konnte nicht eingetragen werden (Exit-Code $0)."
  ${EndIf}
SectionEnd

; Bei Updates (gültiger eigener Installationsmarker) bleibt die bisherige PATH-/Kontextmenü-Wahl
; unverändert, damit ein stilles Update eine abgewählte PATH-Integration nicht erneut aktiviert.
Function .onInit
  Call CheckOwnedInstallMarker
  ${If} $R8 == "1"
    SectionSetFlags ${SecPath} 0
  ${EndIf}
FunctionEnd

Section "Uninstall"
  !insertmacro BeginMaintenance
  ; 1. Eigentumsgeprüfte Versionsbereinigung ZUERST: schlägt sie fehl (z. B. laufende App /
  ; gesperrte Datei), bricht die Deinstallation ab, sodass Installation und Uninstaller reparierbar bleiben.
  IfFileExists "$INSTDIR\launcher.exe" 0 missing_launcher
  ClearErrors
  ExecWait '"$INSTDIR\launcher.exe" --nsis-uninstall-owned' $0
  ${If} ${Errors}
  ${OrIf} $0 != 0
    Abort "Deinstallation abgebrochen: Programmdateien sind noch in Verwendung (Exit-Code $0). Bitte Tag Explosion schließen und erneut versuchen."
  ${EndIf}
  ClearErrors
  ExecWait '"$INSTDIR\launcher.exe" --nsis-path-remove' $0
  ${If} ${Errors}
  ${OrIf} $0 != 0
    Abort "Deinstallation abgebrochen: Benutzer-PATH konnte nicht bereinigt werden (Exit-Code $0)."
  ${EndIf}
  ClearErrors
  ExecWait '"$INSTDIR\launcher.exe" --nsis-context-menu-remove' $0
  ${If} ${Errors}
  ${OrIf} $0 != 0
    Abort "Deinstallation abgebrochen: Explorer-Kontextmenü konnte nicht bereinigt werden (Exit-Code $0)."
  ${EndIf}
  Goto cleanup_entries

missing_launcher:
  Abort "Deinstallation abgebrochen: launcher.exe fehlt im Installationsverzeichnis; Bereinigung nicht sicher möglich."

cleanup_entries:
  DeleteRegKey HKCU "Software\Classes\*\shell\TagExplosion"
  DeleteRegKey HKCU "Software\Classes\Directory\shell\TagExplosion"
  DeleteRegKey HKCU "Software\Classes\Applications\TagExplosion.exe"
  DeleteRegKey HKCU "Software\Classes\${APP_PROGID}"
  DeleteRegKey HKCU "${APP_UNINST_KEY}"

  Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk"
  RMDir "$SMPROGRAMS\${APP_NAME}"

  ; 2. Ausschließlich eigene Einzeldateien entfernen; RMDir ohne /r bewahrt fremde Dateien!
  Delete "$INSTDIR\bin\tagx.exe"
  Delete "$INSTDIR\bin\vcruntime140.dll"
  Delete "$INSTDIR\bin\vcruntime140_1.dll"
  RMDir "$INSTDIR\bin"
  RMDir "$INSTDIR\versions"
  Delete "$INSTDIR\launcher.exe"
  Delete "$INSTDIR\vcruntime140.dll"
  Delete "$INSTDIR\vcruntime140_1.dll"
  Delete "$INSTDIR\current.json"
  Delete "$INSTDIR\.tagx-pointer.lock"
  Delete "$INSTDIR\.tagx-running.lock"
  Delete "$INSTDIR\.tagx-install-marker"
  Delete "$INSTDIR\Uninstall.exe"
  System::Call 'kernel32::CloseHandle(p $MaintenanceHandle)'
  RMDir "$INSTDIR"
SectionEnd
