# Uninstaller for DLSS 5 Deploy - this is what Windows "Apps > Installed apps" runs.
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process "$env:SystemRoot\System32\conhost.exe" -Verb RunAs -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    exit
}
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $PSScriptRoot 'Core.ps1')

try {
    Sync-Registry
    $active = @(Get-Installs)
    if ($active.Count -gt 0) {
        $list = ($active | ForEach-Object { $_.gameDir }) -join "`n"
        $ans = [Windows.Forms.MessageBox]::Show(
            "$($active.Count) game installation(s) are still active:`n`n$list`n`nYES = also remove the files from those games (recommended)`nNO = uninstall only the app; games keep their files (each game folder has its own Uninstall-RenoDX.bat)`nCANCEL = abort",
            'Uninstall DLSS 5 Deploy', 'YesNoCancel', 'Question')
        if ($ans -eq 'Cancel') { exit }
        if ($ans -eq 'Yes') {
            $failedGames = @()
            foreach ($i in $active) {
                try { Uninstall-Instance $i.gameDir }
                catch { $failedGames += $i.gameDir; Write-Log "ERROR uninstalling $($i.gameDir): $($_.Exception.Message)" }
            }
            if ($failedGames.Count -gt 0) {
                $a2 = [Windows.Forms.MessageBox]::Show("Some files are in use (is a game running?) in:`n`n$($failedGames -join "`n")`n`nYES = continue removing the app (those games keep their own Uninstall-RenoDX.bat)`nNO = stop so you can close the game and try again",
                    'Uninstall DLSS 5 Deploy', 'YesNo', 'Warning')
                if ($a2 -ne 'Yes') { exit }
            }
        }
    } else {
        $ans = [Windows.Forms.MessageBox]::Show('Uninstall DLSS 5 Deploy?', 'Uninstall DLSS 5 Deploy', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { exit }
    }

    # shortcuts
    foreach ($dir in @([Environment]::GetFolderPath('CommonDesktopDirectory'), [Environment]::GetFolderPath('CommonPrograms'))) {
        $lnk = Join-Path $dir 'DLSS 5 Deploy.lnk'
        if (Test-Path $lnk) { Remove-Item $lnk -Force }
    }
    # Apps list entry
    Remove-Item 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\DLSS 5 Deploy' -Recurse -Force -ErrorAction SilentlyContinue

    # delete the app folder after this process exits
    Start-Process cmd -WindowStyle Hidden -ArgumentList "/c ping -n 4 127.0.0.1 >nul & rmdir /s /q `"$AppDir`""
    [void][Windows.Forms.MessageBox]::Show('DLSS 5 Deploy has been uninstalled.', 'Done')
} catch {
    [void][Windows.Forms.MessageBox]::Show("Uninstall failed:`n$($_.Exception.Message)", 'Error', 'OK', 'Error')
}
