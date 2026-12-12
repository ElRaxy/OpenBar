; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Vorssaint
;
; Hooks into Tauri's NSIS installer. Uninstalling closes the island and
; takes out what the app added for this user: its Start with Windows entry,
; its hooks in Claude Code's settings (with a backup, as Settings does),
; so Claude never calls a program that's gone, the IDE bridge extension in
; its editors, and the network helper an administrator may have allowed
; (docs/process-metrics.md). An update keeps them all, and so does installing
; the same version over itself.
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

; A silent or passive install over a running island (winget, a script, the
; in-app update). Tauri's own check, which runs after this hook, closes the
; app through Windows' Restart Manager, which lets the island close properly
; (the exit handler gives back the speaker level it lowered, for one) but
; can't reach a process in another session: an install over SSH or from a
; remote script stopped there with exit code 2 and kept the old version. So
; the hook stops $INSTDIR\Openbar.exe in other sessions itself, chosen by its
; path (the `openbar` command in $INSTDIR\bin, an MCP server an agent runs,
; keeps running), and leaves this session's to the Restart Manager. The
; script exits 10 when the island itself was open, in any session: a process
; started with nothing after the program's path, as the Run entry and the
; shortcuts start it. The hooks, proxies and commands (`--hook`, `mcp`) the
; same exe runs don't count, so the island opens again afterwards only if it
; was open; any other exit code leaves the install as it was. The
; installer's window keeps Tauri's question instead.
Var OpenbarWasRunning
!define OPENBAR_STOP_SCRIPT "$$e = [IO.Path]::GetFullPath($$env:OPENBAR_EXE); $$m = (Get-Process -Id $$PID).SessionId; $$a = @(Get-CimInstance Win32_Process -Filter 'Name = ''Openbar.exe''' | Where-Object { $$_.ExecutablePath -ieq $$e }); $$a | Where-Object { $$_.SessionId -ne $$m } | ForEach-Object { Stop-Process -Id $$_.ProcessId -Force -ErrorAction SilentlyContinue; Wait-Process -Id $$_.ProcessId -Timeout 15 -ErrorAction SilentlyContinue }; if (@($$a | Where-Object { ([string]$$_.CommandLine).Trim().Trim([char]34) -ieq $$e }).Count -gt 0) { exit 10 }; exit 0"

; The island opens again on this user's desktop through a one-off task
; (Interactive: their desktop, whichever session the installer runs in) that
; hands the program to Explorer, so the task ends at once and can go. It may
; start on battery, which a task's default forbids. The island isn't started
; as the installer's own child: a script that waits for the installer with
; `Start-Process -Wait` waits for its children too, and would hang for as
; long as the island runs.
!define OPENBAR_REOPEN_SCRIPT "$$n = 'Openbar reopen ' + [guid]::NewGuid().ToString('N'); try { $$a = New-ScheduledTaskAction -Execute 'explorer.exe' -Argument ([char]34 + $$env:OPENBAR_EXE + [char]34); $$u = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited; $$t = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries; Register-ScheduledTask -TaskName $$n -Action $$a -Principal $$u -Settings $$t -Force | Out-Null; Start-ScheduledTask -TaskName $$n; Start-Sleep -Seconds 3 } catch {} finally { Unregister-ScheduledTask -TaskName $$n -Confirm:$$false -ErrorAction SilentlyContinue }"

!macro NSIS_HOOK_PREINSTALL
  StrCpy $OpenbarWasRunning 0
  ${If} $PassiveMode = 1
  ${OrIf} ${Silent}
    ${If} ${FileExists} "$INSTDIR\Openbar.exe"
      !insertmacro OPENBAR_POWERSHELL
      System::Call 'Kernel32::SetEnvironmentVariable(t "OPENBAR_EXE", t "$INSTDIR\Openbar.exe")'
      nsExec::Exec `"$R9" -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "${OPENBAR_STOP_SCRIPT}"`
      Pop $0
      ${If} $0 = 10
        StrCpy $OpenbarWasRunning 1
      ${EndIf}
    ${EndIf}
  ${EndIf}
  ; The uninstaller of a reinstall closed the island already (#510).
  ReadRegDWORD $0 HKCU "${MANUPRODUCTKEY}" "${OPENBAR_REOPEN_VALUE}"
  DeleteRegValue HKCU "${MANUPRODUCTKEY}" "${OPENBAR_REOPEN_VALUE}"
  ${If} $0 = 1
    ${If} $PassiveMode = 1
    ${OrIf} ${Silent}
      StrCpy $OpenbarWasRunning 1
    ${EndIf}
  ${EndIf}
!macroend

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
  ; The island the install closed opens again, as the person had it (`winget
  ; upgrade` used to leave it closed). With /R the installer starts it itself,
  ; as the in-app update asks.
  ${If} $OpenbarWasRunning = 1
    ClearErrors
    ${GetOptions} $CMDLINE "/R" $R7
    ${If} ${Errors}
      !insertmacro OPENBAR_POWERSHELL
      System::Call 'Kernel32::SetEnvironmentVariable(t "OPENBAR_EXE", t "$INSTDIR\Openbar.exe")'
      nsExec::Exec `"$R9" -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "${OPENBAR_REOPEN_SCRIPT}"`
      Pop $0
    ${EndIf}
  ${EndIf}
!macroend

; Tauri's installer runs the installed uninstaller before it installs over an
; existing copy whenever its reinstall page says so. In passive mode (`/P`,
; and `winget install --force`) that page has no buttons to read, and for the
; same version the template takes that as "uninstall" (#510). It runs this
; uninstaller in place (`_?=$INSTDIR`) and installs right after, so the
; uninstall is part of a reinstall. A real uninstall (Settings, `winget
; uninstall`, uninstall.exe itself) copies the uninstaller to a temporary
; folder first, where no Openbar.exe sits beside it. A reinstall keeps
; everything an update keeps: $UpdateMode tells the template's own part too
; (the Run entry, the shortcuts). The island it closes opens again after the
; install through a value PREINSTALL reads.
!define OPENBAR_REOPEN_VALUE "ReopenAfterReinstall"

!macro NSIS_HOOK_PREUNINSTALL
  ${If} $UpdateMode <> 1
  ${AndIf} ${FileExists} "$EXEDIR\Openbar.exe"
    StrCpy $UpdateMode 1
    !insertmacro OPENBAR_POWERSHELL
    System::Call 'Kernel32::SetEnvironmentVariable(t "OPENBAR_EXE", t "$INSTDIR\Openbar.exe")'
    nsExec::Exec `"$R9" -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "${OPENBAR_STOP_SCRIPT}"`
    Pop $0
    ${If} $0 = 10
      WriteRegDWORD HKCU "${MANUPRODUCTKEY}" "${OPENBAR_REOPEN_VALUE}" 1
    ${EndIf}
  ${EndIf}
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
