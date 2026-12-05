<#  Add-DefenderExclusion.ps1
    Windows Defender (and other antivirus) flags ReShade/DLSS injectors as suspicious and can
    quarantine this app's files or block its game scan. This adds Defender *folder exclusions*
    for DLSS 5 Deploy only - it does NOT turn Defender off. Needs an elevated (admin) PowerShell;
    it will try to relaunch itself elevated.
#>
$here    = $PSScriptRoot
$install = Join-Path ${env:ProgramFiles(x86)} 'DLSS 5 Deploy'

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
         ).IsInRole([Security.Principal.WindowsBuiltinRole]::Administrator)
if (-not $admin) {
    Write-Host "Re-launching as administrator..." -ForegroundColor Cyan
    Start-Process powershell -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$PSCommandPath`"")
    return
}

foreach ($p in @($here, $install) | Select-Object -Unique) {
    try {
        Add-MpPreference -ExclusionPath $p -ErrorAction Stop
        Write-Host "Excluded: $p" -ForegroundColor Green
    } catch {
        Write-Host "Could not add exclusion for $p : $($_.Exception.Message)" -ForegroundColor Yellow
    }
}
Write-Host ""
Write-Host "Done. If the game scan is still blocked, also check:" -ForegroundColor Cyan
Write-Host "  Windows Security > Virus & threat protection > Ransomware protection >"
Write-Host "  Controlled folder access - allow DLSS 5 Deploy, or turn it off while scanning."
