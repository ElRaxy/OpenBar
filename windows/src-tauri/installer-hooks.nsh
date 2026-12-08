; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Vorssaint
;
; Hooks into Tauri's NSIS installer. Uninstalling closes the island and
; takes out what the app added for this user: its Start with Windows entry,
; its hooks in Claude Code's settings (with a backup, as Settings does),
; so Claude never calls a program that's gone, the IDE bridge extension in
; its editors, and the network helper an administrator may have allowed
; (docs/process-metrics.md). An update keeps them all.
;
; An installer built with tauri.identity.conf.json also carries the signed
; sparse package that gives Openbar.exe its identity (notifications,
; calendar; see docs/notifications.md). Installing trusts its certificate
; once per PC, which needs an administrator (one UAC prompt), then registers
; the package for this user; uninstalling removes the package, an update
; keeps it. None of it can fail the install: the island runs without an
; identity, only without those two sections.
;
; The `openbar` command (#410: openbar notify, ask, mcp) is $INSTDIR\bin\openbar.exe,
; a copy of Openbar.exe marked as a console program, in a folder of its own
; on this user's Path. Openbar.exe itself is a windowed program a terminal
; would not wait for; a batch file in between would let cmd.exe read the
; text it passes on (an & in a notice would run a command). The copy acts
; as the command line tool only. Uninstalling takes the folder off the Path
; again; an update makes the copy afresh.

; The native PowerShell: the installer is a 32-bit process, and the Appx
; cmdlets refuse to run in 32-bit PowerShell.
!macro OPENBAR_POWERSHELL
  StrCpy $R9 "$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
  ${IfNot} ${FileExists} "$R9"
    StrCpy $R9 "$SYSDIR\WindowsPowerShell\v1.0\powershell.exe"
  ${EndIf}
!macroend

; $INSTDIR\bin added to the user's Path, or taken off it, keeping the other
; entries as written (%VARIABLES% unexpanded, a trailing ';' kept), so the
; two undo each other.
!define OPENBAR_PATH_SCRIPT "$$d = Join-Path $$env:OPENBAR_INSTDIR 'bin'; $$k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment'); $$p = [string]$$k.GetValue('Path', '', 'DoNotExpandEnvironmentNames'); $$parts = @($$p -split ';' | Where-Object { $$_.TrimEnd('\') -ne $$d.TrimEnd('\') -or $$_ -eq '' }); $$p = $$parts -join ';'; if ($$env:OPENBAR_PATH_ACTION -eq 'add') { if ($$p -eq '') { $$p = $$d } elseif ($$p.EndsWith(';')) { $$p = $$p + $$d + ';' } else { $$p = $$p + ';' + $$d } }; $$k.SetValue('Path', $$p, 'ExpandString')"

!macro OPENBAR_PATH ACTION
  !insertmacro OPENBAR_POWERSHELL
  System::Call 'Kernel32::SetEnvironmentVariable(t "OPENBAR_INSTDIR", t "$INSTDIR")'
  System::Call 'Kernel32::SetEnvironmentVariable(t "OPENBAR_PATH_ACTION", t "${ACTION}")'
  nsExec::Exec `"$R9" -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "${OPENBAR_PATH_SCRIPT}"`
  Pop $0
  ; Terminals opened from now on see the new Path.
  ; SMTO_ABORTIFHUNG: a window that doesn't answer must not hold the installer.
  System::Call 'user32::SendMessageTimeout(p 0xFFFF, i 0x1A, p 0, t "Environment", i 0x2, i 1000, *p .r0)'
!macroend

; Openbar.exe copied to $INSTDIR\bin\openbar.exe with its PE header's
; Subsystem (at e_lfanew + 0x5C, the same for 32 and 64 bits) changed from
; Windows GUI (2) to Windows console (3). Anything that isn't that header
; leaves no copy behind.
!macro OPENBAR_CONSOLE_COPY
  CreateDirectory "$INSTDIR\bin"
  Delete "$INSTDIR\bin\openbar.exe"
  CopyFiles /SILENT "$INSTDIR\Openbar.exe" "$INSTDIR\bin\openbar.exe"
  ClearErrors
  FileOpen $0 "$INSTDIR\bin\openbar.exe" a
  ${IfNot} ${Errors}
    FileSeek $0 0x3C SET
    FileReadByte $0 $1
    FileReadByte $0 $2
    FileReadByte $0 $3
    IntOp $2 $2 << 8
    IntOp $3 $3 << 16
    IntOp $1 $1 + $2
    IntOp $1 $1 + $3
    FileSeek $0 $1 SET
    FileReadByte $0 $2
    FileReadByte $0 $3
    IntOp $4 $1 + 0x5C
    FileSeek $0 $4 SET
    FileReadByte $0 $5
    ${If} $2 = 0x50
    ${AndIf} $3 = 0x45
    ${AndIf} $5 = 2
      FileSeek $0 $4 SET
      FileWriteByte $0 3
      StrCpy $6 "ok"
    ${Else}
      StrCpy $6 ""
    ${EndIf}
    FileClose $0
    ${If} $6 != "ok"
      Delete "$INSTDIR\bin\openbar.exe"
    ${EndIf}
  ${EndIf}
!macroend

!define OPENBAR_IDENTITY '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$INSTDIR\identity\identity.ps1"'

!macro NSIS_HOOK_POSTINSTALL
  ; `openbar notify`, `openbar ask` and `openbar mcp` in any terminal (#410).
  !insertmacro OPENBAR_CONSOLE_COPY
  !insertmacro OPENBAR_PATH "add"
  ; The island used to install as Vorssaint. Bring its settings, hooks and
  ; Start with Windows entry over to Openbar, then remove the old app with its
  ; own uninstaller, so the two never run side by side.
  ${If} ${FileExists} "$LOCALAPPDATA\Vorssaint\uninstall.exe"
    nsExec::Exec 'taskkill /IM "Vorssaint.exe" /F'
    Pop $0
    nsExec::Exec '"$INSTDIR\Openbar.exe" --migrate-legacy'
    Pop $0
    ExecWait '"$LOCALAPPDATA\Vorssaint\uninstall.exe" /S _?=$LOCALAPPDATA\Vorssaint'
    ; Run in place, the old uninstaller leaves itself behind, and Windows
    ; may hold the file for a moment after it exits.
    StrCpy $R8 0
    openbar_remove_old_uninstaller:
    Delete "$LOCALAPPDATA\Vorssaint\uninstall.exe"
    ${If} ${FileExists} "$LOCALAPPDATA\Vorssaint\uninstall.exe"
    ${AndIf} $R8 < 20
      Sleep 250
      IntOp $R8 $R8 + 1
      Goto openbar_remove_old_uninstaller
    ${EndIf}
    RMDir "$LOCALAPPDATA\Vorssaint"
  ${EndIf}
  ${If} ${FileExists} "$INSTDIR\identity\Openbar.msix"
    !insertmacro OPENBAR_POWERSHELL
    nsExec::Exec '"$R9" ${OPENBAR_IDENTITY} -Action Trusted'
    Pop $0
    ${If} $0 != 0
      ; The installer runs per user, so only this step asks for elevation.
      ; Elevation starts the program through the AppInfo service, which can't
      ; see Sysnative, so this one uses System32: a 32-bit PowerShell, which is
      ; enough to add a certificate to the machine store.
      ExecShellWait "runas" "$WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" '${OPENBAR_IDENTITY} -Action Trust' SW_HIDE
      ClearErrors
    ${EndIf}
    ; Registered as the user who installs, whom the package is for.
    nsExec::Exec '"$R9" ${OPENBAR_IDENTITY} -Action Register -Directory "$INSTDIR"'
    Pop $0
  ${EndIf}
!macroend

!macro NSIS_HOOK_PREUNINSTALL
  nsExec::Exec 'taskkill /IM "Openbar.exe" /F'
  ${If} $UpdateMode <> 1
    nsExec::Exec '"$INSTDIR\Openbar.exe" --remove-hooks'
    nsExec::Exec '"$INSTDIR\Openbar.exe" --remove-ide-bridge'
    ; The per-app network helper, if it was approved: removing it takes an
    ; administrator again, so Windows asks only on PCs that have it.
    nsExec::Exec '"$INSTDIR\Openbar.exe" --remove-network-helper'
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "Openbar"
    !insertmacro OPENBAR_PATH "remove"
    Delete "$INSTDIR\bin\openbar.exe"
    RMDir "$INSTDIR\bin"
    ${If} ${FileExists} "$INSTDIR\identity\identity.ps1"
      !insertmacro OPENBAR_POWERSHELL
      nsExec::Exec '"$R9" ${OPENBAR_IDENTITY} -Action Unregister'
      Pop $0
    ${EndIf}
  ${EndIf}
!macroend
