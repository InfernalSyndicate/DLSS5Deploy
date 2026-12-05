# Stand-alone uninstaller placed in each game folder by DLSS 5 Deploy.
# Works even if the DLSS 5 Deploy app itself has been removed.
$root = $PSScriptRoot
$manifestPath = Join-Path $root 'RenoDX-manifest.json'
$backupDir    = Join-Path $root '.renodx-backup'
$generated    = '^(ReShade.*\.(log|ini)|dlss5-feed.*\.(cfg|log)|renodx.*\.log)$'

if (-not (Test-Path -LiteralPath $manifestPath)) { Write-Host 'RenoDX-manifest.json not found - nothing to uninstall.'; return }
$m = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json

$failed = @()
foreach ($e in @($m.files)) {
    if (-not $e) { continue }
    $dest = Join-Path $root $e.path
    try {
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force; Write-Host "removed: $($e.path)" }
        if ($e.backedUp) {
            $bk = Join-Path $backupDir ($e.path -replace '\.\.', '_up_')
            if (Test-Path -LiteralPath $bk) { Move-Item -LiteralPath $bk -Destination $dest -Force; Write-Host "restored original: $($e.path)" }
        }
    } catch { $failed += $e; Write-Host "FAILED: $($e.path) - $($_.Exception.Message)" -ForegroundColor Red }
}

if ($failed.Count -gt 0) {
    # Keep only the files still left, so running this again is safe
    $m.files = @($failed)
    $m | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
    Write-Host ''
    Write-Host "$($failed.Count) file(s) are in use. Close the game and run this uninstaller again." -ForegroundColor Yellow
    return
}

if ($m.PSObject.Properties['preExisting']) {
    $pre = @($m.preExisting)
    Get-ChildItem -LiteralPath $root -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match $generated -and $pre -notcontains $_.Name } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue; Write-Host "removed generated: $($_.Name)" }
}
foreach ($d in (@($m.dirs) | Where-Object { $_ } | Sort-Object { $_.Length } -Descending)) {
    $p = Join-Path $root $d
    if ((Test-Path -LiteralPath $p) -and -not (Get-ChildItem -LiteralPath $p -Force)) { Remove-Item -LiteralPath $p -Force }
}
# Put back any ReShade / add-on setup that was there before DLSS 5 Deploy
foreach ($item in @($m.foreign | Where-Object { $_ })) {
    $bk = Join-Path $backupDir ($item -replace '\.\.', '_up_')
    $dest = Join-Path $root $item
    if ((Test-Path -LiteralPath $bk) -and -not (Test-Path -LiteralPath $dest)) { Move-Item -LiteralPath $bk -Destination $dest -Force; Write-Host "restored previous: $item" }
}
if ($m.vulkanExe) {
    try {
        $ini = Join-Path $env:ProgramData 'ReShade\ReShadeApps.ini'
        $lines = @(Get-Content -LiteralPath $ini)
        $lines = $lines | ForEach-Object { if ($_ -match '^Apps=') { 'Apps=' + (($_.Substring(5).Split(',') | Where-Object { $_ -and $_ -ine [string]$m.vulkanExe }) -join ',') } else { $_ } }
        Set-Content -LiteralPath $ini -Value $lines -Encoding UTF8
    } catch { Write-Host 'Note: could not update ReShade''s Vulkan app list (run as administrator, or ignore - it is harmless).' }
}
if ((Test-Path -LiteralPath $backupDir) -and -not (Get-ChildItem -LiteralPath $backupDir -Recurse -File)) {
    Remove-Item -LiteralPath $backupDir -Recurse -Force
}
Remove-Item -LiteralPath $manifestPath -Force
Write-Host ''
Write-Host 'Uninstall complete. DLSS 5 Deploy will drop this game from its list next time it opens.' -ForegroundColor Green

# Remove this uninstaller and its .bat a few seconds after this window closes
$self = $MyInvocation.MyCommand.Path
$bat  = Join-Path $root 'Uninstall-RenoDX.bat'
Start-Process cmd -WindowStyle Hidden -ArgumentList "/c ping -n 3 127.0.0.1 >nul & del `"$self`" `"$bat`""
