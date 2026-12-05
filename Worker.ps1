param([string]$appDir, $shared, [string]$job)
# Background worker: runs one named job (scan, install, ...) so the window stays responsive.
try {
    Add-Type -AssemblyName System.Drawing
    . (Join-Path $appDir 'Core.ps1')
    . (Join-Path $appDir 'Scanner.ps1')
    . (Join-Path $appDir 'Mods.ps1')
    $ScanState = $shared
    $A  = $shared.Args
    $cb = { param($m) $shared.Msg = $m }
    $out = switch ($job) {
        'neural'     { Set-NeuralDll $A.File }
        'modcatalog' { $null = Update-ModCatalog $true; @(Get-ModCatalog).Count }
        'reshade'    { Update-ReShade $A.Src $A.Create $cb }
        'updateall'  { Update-AllInstalls $cb }
        'uninstall'  { Uninstall-Instance $A.Dir }
        'dgvoodoo'   { Update-DgVoodoo $A.Dir $cb }
        'scan' {
            if ($A.Mods) { & $cb 'Downloading the RenoDX mod list...'; $null = Update-ModCatalog $false }
            Invoke-Scan $A.Drives $A.Custom $A.Fetch $cb $A.Store
        }
        'addgame' {
            $g = Analyze-Game (Get-FolderGameName $A.Dir) $A.Dir 'Manual' -Force
            $g.cover = Get-CoverArt (Get-CacheKey $g.name $g.dir) '' $g.name $A.Fetch
            $g
        }
        'install' {
            $x = @($A.Extras)
            if ($A.ModUrl -and ($x -contains $A.ModFile) -and -not (Test-Path -LiteralPath (Join-Path $AddonLib $A.ModFile))) {
                & $cb "Downloading $($A.ModFile) from the RenoDX wiki link..."
                Save-ModToLibrary $A.ModUrl $A.ModFile
            }
            & $cb 'Copying files...'
            Install-Instance $A.Dir $A.Profile $A.DlssDirs $A.Extras $A.VulkanExe
        }
        default { throw "Unknown job: $job" }
    }
    $shared.Result = $(if ($null -eq $out) { @() } else { @($out) })
} catch { $shared.Error = $_.Exception.Message }
$shared.Done = $true
