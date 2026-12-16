@echo off
rem Runs once at the end of the automatic Windows install (dockur copies this folder to C:\OEM).
rem dockur keeps the blue screen on screen after a crash. Write the dump, then restart,
rem so the desktop launcher can reconnect.
bcdedit.exe /set {current} nocrashautoreboot off
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\CrashControl" /v AutoReboot /t REG_DWORD /d 1 /f
