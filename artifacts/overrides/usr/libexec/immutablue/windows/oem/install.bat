@echo off
rem immutablue-windows OEM setup
rem
rem dockur copies this folder to C:\OEM during setup and runs install.bat once,
rem at the end of the unattended install. It prepares Windows for
rem immutablue-windows: seamless RemoteApp windows, no sleep (the host decides
rem when the VM stops), then runs your own hooks from
rem ~/.config/immutablue/windows/<instance>/oem.d/*.bat in name order.
rem Output goes to C:\OEM\install.log.

echo [immutablue] OEM setup starting >> "%~dp0install.log"

rem RemoteApp: allow FreeRDP /app:program:<any path>, not only registered apps.
reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Terminal Server\TSAppAllowList" /v fDisabledAllowList /t REG_DWORD /d 1 /f >> "%~dp0install.log" 2>&1
reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services" /v fAllowUnlistedRemotePrograms /t REG_DWORD /d 1 /f >> "%~dp0install.log" 2>&1

rem Keep RDP enabled and reachable (dockur enables it; make it explicit).
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server" /v fDenyTSConnections /t REG_DWORD /d 0 /f >> "%~dp0install.log" 2>&1
netsh advfirewall firewall set rule group="remote desktop" new enable=Yes >> "%~dp0install.log" 2>&1

rem dockur signs the user in automatically (AutoLogon, 65432 times) so that
rem setup can finish unattended - which is how this script runs. Once it has
rem run, an automatic console session only gets in the way: Windows refuses to
rem start a RemoteApp into a session that already has a desktop shell, so
rem every `app run` after a reboot would fail. Turn it off from here on; RDP
rem and RemoteApp create their own session on demand.
reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon" /v AutoAdminLogon /t REG_SZ /d 0 /f >> "%~dp0install.log" 2>&1
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon" /v AutoLogonCount /f >> "%~dp0install.log" 2>&1

rem A VM must not sleep or hibernate on its own: RDP would just drop.
powercfg /change standby-timeout-ac 0 >> "%~dp0install.log" 2>&1
powercfg /change hibernate-timeout-ac 0 >> "%~dp0install.log" 2>&1
powercfg /change monitor-timeout-ac 0 >> "%~dp0install.log" 2>&1
powercfg /hibernate off >> "%~dp0install.log" 2>&1

rem User hooks.
if exist "%~dp0oem.d\*.bat" (
	for %%F in ("%~dp0oem.d\*.bat") do (
		echo [immutablue] running hook %%~nxF >> "%~dp0install.log"
		call "%%F" >> "%~dp0install.log" 2>&1
	)
)

echo [immutablue] OEM setup done >> "%~dp0install.log"
exit /b 0
