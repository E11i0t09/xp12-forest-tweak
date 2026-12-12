@echo off
rem Starts the XP12 Forest Tweak window (no admin rights needed). Console menu: Start_ForestTweak_Console.bat
rem 1.7: started through conhost.exe with a hidden console, so no PowerShell window stays open - also when
rem Windows Terminal is the default terminal. Errors at start are shown in a message box by the window.
rem (c) E11i0t09. Free community project, not for sale. License: CC BY-NC-SA 4.0 with additional permission (free use also for companies and flight schools), see the LICENSE file.
if exist "%SystemRoot%\System32\conhost.exe" (
    start "" "%SystemRoot%\System32\conhost.exe" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0XP12_ForestTweak_Gui.ps1"
) else (
    start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0XP12_ForestTweak_Gui.ps1"
)
