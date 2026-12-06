# DLSS 5 Deploy - shared logic
# Dot-sourced by DLSS5Deploy.ps1, Uninstall-DLSS5Deploy.ps1 and the background worker.

$AppVersion   = '1.5.9'
$AppDir       = $PSScriptRoot
$Payload      = Join-Path $AppDir 'payload'
$Templates    = Join-Path $AppDir 'templates'
$AddonLib     = Join-Path $Payload '_addons'       # optional per-game add-ons (e.g. renodx-stalker2.addon64)
$LogFile      = Join-Path $AppDir 'install.log'
$InstallsFile = Join-Path $AppDir 'installs.json'
$InstallsTxt  = Join-Path $AppDir 'Installations.txt'
$ManifestName = 'RenoDX-manifest.json'
$BackupName   = '.renodx-backup'
# Files that ReShade / RenoDX / DLSS5-Feeder create by themselves in the game folder while the game runs
# DLL names ReShade can be loaded as
$ProxyNames = @('dxgi.dll', 'd3d9.dll', 'd3d10.dll', 'd3d11.dll', 'd3d12.dll', 'opengl32.dll', 'dinput8.dll', 'winmm.dll', 'version.dll')
$GeneratedPattern = '^(ReShade.*\.(log|ini)|dlss5-feed.*\.(cfg|log)|renodx.*\.log)$'

# ================= helpers =================
function Write-Log([string]$msg) {
    $line = '{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $msg
    $enc = New-Object Text.UTF8Encoding($false)
    for ($try = 0; $try -lt 5; $try++) {          # the UI and the background worker can both be writing
        try { [IO.File]::AppendAllText($LogFile, $line + "`r`n", $enc); return }
        catch { Start-Sleep -Milliseconds 40 }
    }
}

function Limit-Log([int]$keepLines = 3000) {
    try {
        if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 512KB) {
            $keep = Get-Content -LiteralPath $LogFile -Tail $keepLines
            Set-Content -LiteralPath $LogFile -Value $keep -Encoding UTF8
        }
    } catch { }
}

function Read-Json([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try { return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function Format-Dir([string]$p) { if (-not $p) { return '' }; return $p.TrimEnd('\') }

function Get-RelativePath([string]$from, [string]$to) {
    # Relative path from one folder to another (e.g. '..\Win64Shared'); '' if same folder, $null if on another drive
    $f = (Format-Dir $from).Split('\'); $t = (Format-Dir $to).Split('\')
    if ($f[0] -ine $t[0]) { return $null }
    $i = 0
    while ($i -lt $f.Length -and $i -lt $t.Length -and $f[$i] -ieq $t[$i]) { $i++ }
    $parts = @()
    for ($j = $i; $j -lt $f.Length; $j++) { $parts += '..' }
    if ($i -lt $t.Length) { $parts += $t[$i..($t.Length - 1)] }
    return ($parts -join '\')
}

function Get-BackupPath([string]$gameDir, [string]$rel) {
    # '..' segments are renamed so backups of files outside the exe folder stay inside .renodx-backup
    return (Join-Path (Join-Path $gameDir $BackupName) ($rel -replace '\.\.', '_up_'))
}

# ================= installs list =================
function Get-Installs { return @(Read-Json $InstallsFile | Where-Object { $_ -and $_.gameDir }) }

function Save-Installs($list) {
    $list = @($list)
    ConvertTo-Json -InputObject $list -Depth 4 | Set-Content -LiteralPath $InstallsFile -Encoding UTF8
    $txt = @('Active DLSS 5 Deploy installations', '===================================')
    foreach ($i in $list) { $txt += ('{0}   [{1}]   {2}' -f $i.gameDir, $i.profile, $i.installed) }
    if ($list.Count -eq 0) { $txt += '(none)' }
    Set-Content -LiteralPath $InstallsTxt -Value $txt -Encoding UTF8
}

function Update-Registry([string]$gameDir, [string]$profile, [bool]$remove) {
    $gameDir = Format-Dir $gameDir
    $list = @(Get-Installs | Where-Object { (Format-Dir $_.gameDir) -ine $gameDir })
    if (-not $remove) {
        $list += [pscustomobject]@{ gameDir = $gameDir; profile = $profile; installed = (Get-Date).ToString('yyyy-MM-dd HH:mm') }
    }
    Save-Installs $list
}

function Sync-Registry {
    # Drop entries that were uninstalled outside the app (manifest gone).
    # If the folder itself is missing (external drive unplugged), keep the record.
    $keep = @(); $changed = $false
    foreach ($i in Get-Installs) {
        $dir = Format-Dir ([string]$i.gameDir)
        if (-not (Test-Path -LiteralPath $dir)) { $keep += $i; continue }
        if (Test-Path -LiteralPath (Join-Path $dir $ManifestName)) { $keep += $i }
        else { Write-Log "Pruned (uninstalled outside the app): $dir"; $changed = $true }
    }
    if ($changed) { Save-Installs $keep }
}

# ================= payload / profiles =================
function Get-Profiles {
    if (-not (Test-Path -LiteralPath $Payload)) { return @() }
    return @(Get-ChildItem -LiteralPath $Payload -Directory | Where-Object { -not $_.Name.StartsWith('_') } |
             Where-Object { Get-ChildItem -LiteralPath $_.FullName -Recurse -File | Select-Object -First 1 } |
             Select-Object -ExpandProperty Name)
}

function Get-PayloadMap([string]$profile) {
    $map = [ordered]@{}
    foreach ($src in @((Join-Path $Payload '_common'), (Join-Path $Payload $profile))) {
        if (Test-Path -LiteralPath $src) {
            foreach ($f in (Get-ChildItem -LiteralPath $src -Recurse -File)) {
                $map[$f.FullName.Substring($src.Length).TrimStart('\')] = $f.FullName
            }
        }
    }
    return $map
}

# ================= install / uninstall =================
function Remove-TrackedFile([string]$gameDir, [string]$rel, [bool]$backedUp) {
    $dest = Join-Path $gameDir $rel
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force; Write-Log "  removed: $rel" }
    if ($backedUp) {
        $bk = Get-BackupPath $gameDir $rel
        if (Test-Path -LiteralPath $bk) { Move-Item -LiteralPath $bk -Destination $dest -Force; Write-Log "  restored original: $rel" }
    }
}

function Write-Manifest([string]$path, [string]$profile, [hashtable]$entries, $dirs, $preExisting, $extras = @(), $foreign = @(), [string]$vulkanExe = '') {
    $m = [ordered]@{
        app         = 'DLSS 5 Deploy'
        version     = $AppVersion
        installed   = (Get-Date).ToString('s')
        profile     = $profile
        files       = @($entries.GetEnumerator() | Sort-Object Key | ForEach-Object { [ordered]@{ path = $_.Key; backedUp = [bool]$_.Value } })
        dirs        = @($dirs | Where-Object { $_ } | Sort-Object -Unique)
        preExisting = @($preExisting | Where-Object { $_ })
        extras      = @($extras | Where-Object { $_ })
        foreign     = @($foreign | Where-Object { $_ })       # other ReShade setups moved into the backup folder
        vulkanExe   = $vulkanExe                              # set when ReShade is loaded through its Vulkan layer
    }
    $m | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path -Encoding UTF8
}

# ---------------- other ReShade setups already in the game folder ----------------
function Test-ReShadeDll([string]$path) {
    try { return ((Get-Item -LiteralPath $path).VersionInfo.ProductName -match 'ReShade') } catch { return $false }
}

function Get-ForeignItems([string]$gameDir, $map, [hashtable]$entries, $dirs, $known) {
    # ReShade / add-on files that DLSS 5 Deploy didn't put there: other .addon files, ReShade DLLs under any proxy
    # name, ReShadePreset.ini and a reshade-shaders folder. Files the payload overwrites are backed up separately.
    $out = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $gameDir -File -ErrorAction SilentlyContinue)) {
        $n = $f.Name
        if ($map.Contains($n) -or $entries.ContainsKey($n) -or $known -contains $n) { continue }
        if ($n -match '\.addon(32|64)$' -or $n -ieq 'ReShadePreset.ini' -or
            ($ProxyNames -contains $n.ToLower() -and (Test-ReShadeDll $f.FullName))) { $out += $n }
    }
    $rs = 'reshade-shaders'
    if ((Test-Path -LiteralPath (Join-Path $gameDir $rs) -PathType Container) -and $dirs -notcontains $rs -and $known -notcontains $rs -and
        -not (@($entries.Keys) | Where-Object { $_ -like "$rs\*" })) { $out += $rs }
    return $out
}

# ---------------- ReShade Vulkan layer ----------------
$VkCommon = Join-Path $env:ProgramData 'ReShade'
$VkSource = Join-Path $Payload '_vulkan'
$VkOwned  = Join-Path $VkCommon '.dlss5deploy'

function Install-VulkanLayer {
    # Same steps as ReShade's own installer: DLLs + layer manifests in ProgramData\ReShade, registered as implicit layers.
    if (-not (Test-Path -LiteralPath (Join-Path $VkSource 'ReShade64.dll')) -or -not (Test-Path -LiteralPath (Join-Path $VkSource 'ReShade64.json'))) {
        throw "ReShade's Vulkan layer files are missing. Use Update components > Update ReShade first."
    }
    New-Item -ItemType Directory -Path $VkCommon -Force | Out-Null
    $existing = Test-Path -LiteralPath (Join-Path $VkCommon 'ReShade64.dll')
    if (-not $existing -or (Test-Path -LiteralPath $VkOwned)) {
        foreach ($f in 'ReShade64.dll', 'ReShade64.json', 'ReShade32.dll', 'ReShade32.json') {
            $src = Join-Path $VkSource $f
            if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $VkCommon $f) -Force }
        }
        if (-not $existing) { Set-Content -LiteralPath $VkOwned -Value 'Vulkan layer installed by DLSS 5 Deploy' -Encoding ASCII }
    }
    foreach ($pair in @(@('ReShade64.json', 'HKLM:\SOFTWARE\Khronos\Vulkan\ImplicitLayers'), @('ReShade32.json', 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers'))) {
        $json = Join-Path $VkCommon $pair[0]
        if (-not (Test-Path -LiteralPath $json)) { continue }
        if (-not (Test-Path $pair[1])) { New-Item -Path $pair[1] -Force | Out-Null }
        New-ItemProperty -Path $pair[1] -Name $json -Value 0 -PropertyType DWord -Force | Out-Null
    }
}

function Get-VulkanApps {
    $ini = Join-Path $VkCommon 'ReShadeApps.ini'
    if (-not (Test-Path -LiteralPath $ini)) { return @() }
    $line = Get-Content -LiteralPath $ini | Where-Object { $_ -match '^Apps=' } | Select-Object -First 1
    if (-not $line) { return @() }
    return @($line.Substring(5).Split(',') | Where-Object { $_ })
}

function Set-VulkanApps($apps) {
    # ReShade's installer keeps this list; keeping our games in it stops it removing the layer while they use it
    $ini = Join-Path $VkCommon 'ReShadeApps.ini'
    $lines = @(); if (Test-Path -LiteralPath $ini) { $lines = @(Get-Content -LiteralPath $ini | Where-Object { $_ -notmatch '^Apps=' }) }
    $lines = @('Apps=' + (@($apps) -join ',')) + $lines
    Set-Content -LiteralPath $ini -Value $lines -Encoding UTF8
}

function Remove-VulkanLayerIfUnused {
    if (-not (Test-Path -LiteralPath $VkOwned) -or @(Get-VulkanApps).Count -gt 0) { return }
    foreach ($pair in @(@('ReShade64.json', 'HKLM:\SOFTWARE\Khronos\Vulkan\ImplicitLayers'), @('ReShade32.json', 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers'))) {
        Remove-ItemProperty -Path $pair[1] -Name (Join-Path $VkCommon $pair[0]) -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $VkCommon -Recurse -Force -ErrorAction SilentlyContinue
    Write-Log '  removed the ReShade Vulkan layer (no games use it any more)'
}

function Install-Instance([string]$gameDir, [string]$profile, [string[]]$dlssDirs = $null, [string[]]$extras = $null, [string]$vulkanExe = $null) {
    # $dlssDirs:  folders where the game keeps its own nvngx_dlss*.dll, if different from the exe folder
    #             (e.g. Kingdom Come II's Bin\Win64Shared). DLSS files go there too.
    # $extras:    names of add-ons from the payload\_addons library to add for this game only.
    # $vulkanExe: the game's exe for Vulkan games - ReShade then loads through its Vulkan layer (no proxy DLL is copied).
    # Leave any of them as $null on an update to keep what the game already has.
    $gameDir = Format-Dir (Resolve-Path -LiteralPath $gameDir).ProviderPath
    $old = Read-Json (Join-Path $gameDir $ManifestName)
    if ($null -eq $dlssDirs) {
        $dlssDirs = @()
        if ($old) {
            foreach ($e in @($old.files)) {
                $p = [string]$e.path
                if ($p -match '\\' -and (Split-Path $p -Leaf) -match '^nvngx_.*\.dll$') { $dlssDirs += (Join-Path $gameDir (Split-Path $p -Parent)) }
            }
        }
    }
    if ($null -eq $extras) { $extras = @(); if ($old) { $extras = @($old.extras | Where-Object { $_ }) } }
    if ([string]::IsNullOrEmpty($vulkanExe) -and $old -and $old.vulkanExe) { $vulkanExe = [string]$old.vulkanExe }

    $map = Get-PayloadMap $profile
    if ($map.Count -eq 0) { throw "Profile '$profile' has no files in $Payload" }
    if ($vulkanExe) {
        foreach ($k in @($map.Keys)) { if ($k -notmatch '\\' -and $ProxyNames -contains $k.ToLower()) { $map.Remove($k) } }
        Install-VulkanLayer
    }
    $usedExtras = @()
    foreach ($x in @($extras | Where-Object { $_ } | Select-Object -Unique)) {
        $src = Join-Path $AddonLib $x
        if (Test-Path -LiteralPath $src) { $map[$x] = $src; $usedExtras += $x } else { Write-Log "  extra add-on not in library any more: $x" }
    }
    foreach ($dd in @($dlssDirs | Where-Object { $_ } | Select-Object -Unique)) {
        $relDir = Get-RelativePath $gameDir $dd
        if (-not $relDir -or -not (Test-Path -LiteralPath $dd)) { continue }   # same folder, other drive, or gone
        foreach ($k in @($map.Keys)) {
            if ($k -notmatch '\\' -and $k -match '^nvngx_.*\.dll$') { $map["$relDir\$k"] = $map[$k] }
        }
    }

    $manifestPath = Join-Path $gameDir $ManifestName
    $entries = @{}
    $dirs = New-Object System.Collections.ArrayList
    $preExisting = @()
    $foreign = @()

    if ($old) {
        foreach ($e in @($old.files)) { if ($e) { $entries[[string]$e.path] = [bool]$e.backedUp } }
        foreach ($d in @($old.dirs))  { if ($d) { [void]$dirs.Add([string]$d) } }
        $preExisting = @($old.preExisting | Where-Object { $_ })
        $foreign = @($old.foreign | Where-Object { $_ })
        Write-Log "UPDATE start: $gameDir  profile=$profile (was $($old.profile))"
        # Files from the previous profile that the new one doesn't contain: remove them, restore originals.
        foreach ($rel in @($entries.Keys)) {
            if (-not $map.Contains($rel)) {
                try { Remove-TrackedFile $gameDir $rel $entries[$rel]; $entries.Remove($rel) }
                catch { Write-Log "  FAILED removing old file ${rel}: $($_.Exception.Message)" }
            }
        }
    } else {
        Write-Log "INSTALL start: $gameDir  profile=$profile$(if ($vulkanExe) { ' (Vulkan layer)' })"
        # Remember which ReShade-style generated files already existed, so uninstall leaves those alone.
        $preExisting = @(Get-ChildItem -LiteralPath $gameDir -File -ErrorAction SilentlyContinue |
                         Where-Object { $_.Name -match $GeneratedPattern } | ForEach-Object { $_.Name })
    }

    try {
        # Move any other ReShade / add-on setup out of the way (restored on uninstall)
        foreach ($item in @(Get-ForeignItems $gameDir $map $entries $dirs $foreign)) {
            $bk = Get-BackupPath $gameDir $item
            if (Test-Path -LiteralPath $bk) { Write-Log "  left in place (a backup with that name exists): $item"; continue }
            New-Item -ItemType Directory -Path (Split-Path $bk -Parent) -Force | Out-Null
            Move-Item -LiteralPath (Join-Path $gameDir $item) -Destination $bk -Force
            $foreign += $item
            Write-Log "  moved existing ReShade/add-on item to backup: $item"
        }

        foreach ($rel in $map.Keys) {
            $dest = Join-Path $gameDir $rel
            $destDir = Split-Path $dest -Parent
            if (-not (Test-Path -LiteralPath $destDir)) {
                $cur = $destDir; $toMake = @()
                while ($cur -and -not (Test-Path -LiteralPath $cur)) { $toMake += $cur; $cur = Split-Path $cur -Parent }
                New-Item -ItemType Directory -Path $destDir -Force | Out-Null
                foreach ($d in $toMake) { [void]$dirs.Add($d.Substring($gameDir.Length).TrimStart('\')) }
            }
            if (-not $entries.ContainsKey($rel)) {
                $backedUp = $false
                if (Test-Path -LiteralPath $dest) {
                    $bk = Get-BackupPath $gameDir $rel
                    New-Item -ItemType Directory -Path (Split-Path $bk -Parent) -Force | Out-Null
                    Move-Item -LiteralPath $dest -Destination $bk -Force
                    $backedUp = $true
                    Write-Log "  backed up original: $rel"
                }
                $entries[$rel] = $backedUp     # recorded before copying, so a failed copy can still be undone
            }
            Copy-Item -LiteralPath $map[$rel] -Destination $dest -Force
            Write-Log "  installed: $rel"
        }
    }
    finally {
        # Always write the manifest, so even a partial install can be cleanly uninstalled
        Write-Manifest $manifestPath $profile $entries $dirs $preExisting $usedExtras $foreign ([string]$vulkanExe)
    }

    if ($vulkanExe) {
        $apps = @(Get-VulkanApps)
        if (-not ($apps | Where-Object { $_ -ieq $vulkanExe })) { Set-VulkanApps ($apps + $vulkanExe) }
    }

    Copy-Item -LiteralPath (Join-Path $Templates 'Uninstall-RenoDX.ps1') -Destination (Join-Path $gameDir 'Uninstall-RenoDX.ps1') -Force
    $bat = "@echo off`r`npowershell -NoProfile -ExecutionPolicy Bypass -File `"%~dp0Uninstall-RenoDX.ps1`"`r`npause`r`n"
    Set-Content -LiteralPath (Join-Path $gameDir 'Uninstall-RenoDX.bat') -Value $bat -Encoding ASCII

    Update-Registry $gameDir $profile $false
    Write-Log "INSTALL done: $gameDir"
}

function Uninstall-Instance([string]$gameDir) {
    $gameDir = Format-Dir $gameDir
    Write-Log "UNINSTALL start: $gameDir"
    $manifestPath = Join-Path $gameDir $ManifestName
    $backupDir    = Join-Path $gameDir $BackupName
    $m = Read-Json $manifestPath
    if (-not $m) {
        Write-Log "  no manifest found - removing from list only"
        Update-Registry $gameDir '' $true
        return
    }

    $remaining = @{}
    foreach ($e in @($m.files)) {
        if (-not $e) { continue }
        try { Remove-TrackedFile $gameDir ([string]$e.path) ([bool]$e.backedUp) }
        catch { $remaining[[string]$e.path] = [bool]$e.backedUp; Write-Log "  FAILED on $($e.path): $($_.Exception.Message)" }
    }
    if ($remaining.Count -gt 0) {
        # Keep only what is still left, so a retry never removes an original that was already restored
        Write-Manifest $manifestPath ([string]$m.profile) $remaining @($m.dirs) @($m.preExisting) @($m.extras) @($m.foreign) ([string]$m.vulkanExe)
        Write-Log "UNINSTALL incomplete: $($remaining.Count) file(s) locked"
        throw "$($remaining.Count) file(s) could not be removed. Close the game and try again."
    }

    # Files ReShade / RenoDX / the Feeder generated while the game ran (only for manifests that recorded what pre-existed)
    if ($m.PSObject.Properties['preExisting']) {
        $pre = @($m.preExisting)
        foreach ($f in @(Get-ChildItem -LiteralPath $gameDir -File -ErrorAction SilentlyContinue |
                         Where-Object { $_.Name -match $GeneratedPattern -and $pre -notcontains $_.Name })) {
            try { Remove-Item -LiteralPath $f.FullName -Force; Write-Log "  removed generated: $($f.Name)" } catch { }
        }
    }
    # The Feeder's helper folder collects its own ReShade / helper logs
    $hostDir = Join-Path $gameDir 'host64'
    if (@($m.dirs) -contains 'host64' -and (Test-Path -LiteralPath $hostDir)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $hostDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(ReShade.*\.(log|ini)|dlss5-feed.*\.(cfg|log)|renodx.*\.log)$' })) {
            try { Remove-Item -LiteralPath $f.FullName -Force } catch { }
        }
    }
    foreach ($d in (@($m.dirs) | Where-Object { $_ } | Sort-Object { $_.Length } -Descending)) {
        $p = Join-Path $gameDir $d
        if ((Test-Path -LiteralPath $p) -and -not (Get-ChildItem -LiteralPath $p -Force)) { Remove-Item -LiteralPath $p -Force }
    }
    # Put back any ReShade / add-on setup that was there before
    foreach ($item in @($m.foreign | Where-Object { $_ })) {
        $bk = Get-BackupPath $gameDir $item
        $dest = Join-Path $gameDir $item
        if ((Test-Path -LiteralPath $bk) -and -not (Test-Path -LiteralPath $dest)) {
            try { Move-Item -LiteralPath $bk -Destination $dest -Force; Write-Log "  restored previous: $item" }
            catch { Write-Log "  could not restore ${item}: $($_.Exception.Message)" }
        }
    }
    if ((Test-Path -LiteralPath $backupDir) -and -not (Get-ChildItem -LiteralPath $backupDir -Recurse -File)) {
        Remove-Item -LiteralPath $backupDir -Recurse -Force
    }
    foreach ($f in $ManifestName, 'Uninstall-RenoDX.ps1', 'Uninstall-RenoDX.bat') {
        $p = Join-Path $gameDir $f
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
    if ($m.vulkanExe) {
        try {
            Set-VulkanApps @(Get-VulkanApps | Where-Object { $_ -ine [string]$m.vulkanExe })
            Remove-VulkanLayerIfUnused
        } catch { Write-Log "  could not update the Vulkan layer app list: $($_.Exception.Message)" }
    }
    Update-Registry $gameDir '' $true
    Write-Log "UNINSTALL done: $gameDir"
}

# ================= component updates (add-ons / neural shader DLL) =================
# Library add-ons are game-specific unless marked universal. Universal = additive, safe next to the DLSS 5 / HDR add-ons.
$AddonMetaFile    = Join-Path $AddonLib 'addons.json'
$UniversalDefault = '^renodx-dlssfix\.addon(32|64)$'      # RenoDX's DLSS frame-generation fix

function Get-AddonMeta {
    $h = @{}
    $j = Read-Json $AddonMetaFile
    if ($j) { foreach ($p in $j.PSObject.Properties) { $h[$p.Name] = [bool]$p.Value.universal } }
    return $h
}

function Test-UniversalAddon([string]$name, $meta) {
    if ($null -eq $meta) { $meta = Get-AddonMeta }
    if ($meta.ContainsKey($name)) { return [bool]$meta[$name] }
    return ($name -match $UniversalDefault)
}

function Set-AddonUniversal([string]$name, [bool]$universal) {
    $meta = Get-AddonMeta
    $meta[$name] = $universal
    $o = [ordered]@{}
    foreach ($k in ($meta.Keys | Sort-Object)) { $o[$k] = [ordered]@{ universal = [bool]$meta[$k] } }
    New-Item -ItemType Directory -Path $AddonLib -Force | Out-Null
    ConvertTo-Json -InputObject $o -Depth 3 | Set-Content -LiteralPath $AddonMetaFile -Encoding UTF8
    Write-Log "COMPONENTS: $name marked $(if ($universal) { 'universal' } else { 'game-specific' })"
}

function Get-FileVersionText([string]$path) {
    try { $v = (Get-Item -LiteralPath $path).VersionInfo; if ($v.FileVersion) { return $v.FileVersion.Trim() } } catch { }
    return ''
}

function Get-ComponentList {
    # Add-ons, nvngx_dlssnr.dll and dgVoodoo2 D3D9.dll. Identical copies across profiles are shown as ONE row
    # ("All profiles (N)"); the row carries every underlying path in .Paths so actions apply to all of them.
    $raw = @()
    $meta = Get-AddonMeta
    foreach ($p in (Get-ChildItem -LiteralPath $Payload -Directory -ErrorAction SilentlyContinue)) {
        if ($p.Name -eq '_vulkan') { continue }
        $kind = 'profile'; $label = $p.Name
        if ($p.Name -eq '_addons') { $kind = 'library'; $label = 'Add-on library (per game)' }
        elseif ($p.Name -eq '_feeder') { $kind = 'source'; $label = 'DLSS5-Feeder source files' }
        foreach ($f in (Get-ChildItem -LiteralPath $p.FullName -File -Recurse -ErrorAction SilentlyContinue)) {
            if ($f.FullName -match '\\reshade-shaders\\') { continue }
            $isVg = ($f.Name -ieq 'D3D9.dll') -and (($kind -eq 'source' -and $f.FullName -match '\\dgvoodoo\\') -or ($kind -eq 'profile' -and $p.Name -match 'DX9'))
            if (-not ($f.Name -match '\.addon(32|64)$' -or $f.Name -ieq 'nvngx_dlssnr.dll' -or $isVg)) { continue }
            $sub = $f.DirectoryName.Substring($p.FullName.Length).TrimStart('\')
            $raw += [pscustomobject]@{ Place = $label; PlaceKind = $kind; Sub = $sub; File = $f; Vg = $isVg }
        }
    }
    $rows = @()
    $mk = {
        param($g, $where, $scope, $kind)
        $f = $g[0].File
        $dirs = @($g | ForEach-Object { $_.File.DirectoryName })
        $display = if ($g[0].Vg) { 'dgVoodoo2 D3D9.dll' } else { $f.Name }
        [pscustomobject]@{ Where = $where; Kind = $kind; Dir = $f.DirectoryName; Name = $f.Name; Display = $display; Path = $f.FullName
                           Paths = @($g | ForEach-Object { $_.File.FullName }); Count = $g.Count; Scope = $scope
                           Version = (Get-FileVersionText $f.FullName); SizeMB = [math]::Round($f.Length / 1MB, 1); Modified = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
    }
    # profile copies: group by sub-folder + name + size + version
    $prof = @($raw | Where-Object { $_.PlaceKind -eq 'profile' })
    $groups = $prof | Group-Object { "$($_.Sub)|$($_.File.Name)|$($_.File.Length)|$(Get-FileVersionText $_.File.FullName)" }
    foreach ($gr in $groups) {
        $g = @($gr.Group)
        $sub = $g[0].Sub
        $where = if ($g.Count -gt 1) { "All profiles ($($g.Count))" } else { $g[0].Place }
        if ($sub) { $where += "\$sub" }
        if ($g[0].Vg) { $where = $where -replace '^All profiles', 'DX9 profiles' }
        $scope = if ($g[0].Vg) { 'DX9 games (via profile)' } else { 'all games (profile)' }
        $rows += & $mk $g $where $scope $(if ($g[0].Vg) { 'dgvoodoo' } else { 'profile' })
    }
    foreach ($r in @($raw | Where-Object { $_.PlaceKind -ne 'profile' })) {
        $where = if ($r.Sub) { "$($r.Place)\$($r.Sub)" } else { $r.Place }
        if ($r.PlaceKind -eq 'library') { $scope = if (Test-UniversalAddon $r.File.Name $meta) { 'universal' } else { 'game-specific' } }
        elseif ($r.Vg) { $scope = 'source for DX9 profiles' } else { $scope = 'all games (profile)' }
        $rows += & $mk @($r) $where $scope $(if ($r.PlaceKind -eq 'library') { 'library' } elseif ($r.Vg) { 'dgvoodoo' } else { 'profile' })
    }
    return $rows
}

function Repair-StreamlineHooks {
    # The RenoDX DLSS 5 add-on tells us in ReShade.log when a game feeds DLSS through NVIDIA Streamline and needs
    # EnableHooks=1 in the [RenoDX.DLSS5] section of ReShade.ini ("set EnableHooks=1 in the [RenoDX.DLSS5] section").
    # Apply that for every installed game whose last log says so - skipped while the game is running (log file locked).
    $fixed = @()
    foreach ($i in (Get-Installs)) {
        try {
            $dir = [string]$i.gameDir
            $log = Join-Path $dir 'ReShade.log'; $ini = Join-Path $dir 'ReShade.ini'
            if (-not (Test-Path -LiteralPath $log) -or -not (Test-Path -LiteralPath $ini)) { continue }
            try { $fs = [IO.File]::Open($log, 'Open', 'Read', 'None'); $fs.Close() } catch { continue }   # in use = game running
            $fs = New-Object IO.FileStream($log, 'Open', 'Read', 'ReadWrite')
            try { if ($fs.Length -gt 2MB) { $fs.Position = $fs.Length - 2MB }; $sr = New-Object IO.StreamReader($fs); $tail = $sr.ReadToEnd() } finally { $fs.Close() }
            if ($tail -notmatch 'set EnableHooks=1 in the \[RenoDX\.DLSS5\] section') { continue }
            $t = [IO.File]::ReadAllText($ini)
            if ($t -match '(?m)^EnableHooks\s*=\s*1\s*$') { continue }
            if ($t -match '(?m)^EnableHooks\s*=') { $t = [regex]::Replace($t, '(?m)^EnableHooks\s*=.*$', 'EnableHooks=1', 1) }
            elseif ($t -match '(?m)^\[RenoDX\.DLSS5\]\s*$') { $t = ([regex]'(?m)^(\[RenoDX\.DLSS5\])\s*$').Replace($t, "`$1`r`nEnableHooks=1", 1) }
            else { $t = $t.TrimEnd() + "`r`n`r`n[RenoDX.DLSS5]`r`nEnableHooks=1`r`n" }
            [IO.File]::WriteAllText($ini, $t, (New-Object Text.UTF8Encoding $false))
            Write-Log "STREAMLINE: set EnableHooks=1 in $ini (the add-on asked for it)"
            $fixed += $dir
        } catch { }
    }
    return $fixed
}

function Test-PEFile([string]$path) {
    try { $fs = [IO.File]::OpenRead($path); $b = New-Object byte[] 2; [void]$fs.Read($b, 0, 2); $fs.Close(); return ($b[0] -eq 0x4D -and $b[1] -eq 0x5A) }
    catch { return $false }
}

function Add-LibraryAddon([string]$file) {
    if ($file -notmatch '\.addon(32|64)$') { throw 'Add-ons must be .addon64 or .addon32 files.' }
    if (-not (Test-PEFile $file)) { throw "$(Split-Path $file -Leaf) is not a valid add-on file." }
    New-Item -ItemType Directory -Path $AddonLib -Force | Out-Null
    Copy-Item -LiteralPath $file -Destination (Join-Path $AddonLib (Split-Path $file -Leaf)) -Force
    Write-Log "COMPONENTS: added to add-on library: $(Split-Path $file -Leaf)"
}

function Set-ProfileAddon([string]$file, [string[]]$profiles, [bool]$replaceOthers) {
    # Put an add-on into profiles. With $replaceOthers, other RenoDX add-ons of the same bitness are removed
    # from those profiles first (two RenoDX DLSS add-ons loaded together conflict).
    if ($file -notmatch '\.addon(32|64)$') { throw 'Add-ons must be .addon64 or .addon32 files.' }
    if (-not (Test-PEFile $file)) { throw "$(Split-Path $file -Leaf) is not a valid add-on file." }
    $name = Split-Path $file -Leaf
    $ext = [IO.Path]::GetExtension($name)
    foreach ($p in $profiles) {
        $dir = Join-Path $Payload $p
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        if ($replaceOthers) {
            foreach ($o in (Get-ChildItem -LiteralPath $dir -File -Filter "renodx*$ext" -ErrorAction SilentlyContinue | Where-Object { $_.Name -ine $name })) {
                Remove-Item -LiteralPath $o.FullName -Force
                Write-Log "COMPONENTS: removed $($o.Name) from $p"
            }
        }
        Copy-Item -LiteralPath $file -Destination (Join-Path $dir $name) -Force
        Write-Log "COMPONENTS: $name -> $p"
    }
}

function Remove-Component([string]$dir, [string]$name) {
    $p = Join-Path $dir $name
    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force; Write-Log "COMPONENTS: removed $name from $(Split-Path $dir -Leaf)" }
}

function Set-NeuralDll([string]$file) {
    # Wholesale replace nvngx_dlssnr.dll in every profile that has one (or in all profiles if none has it yet)
    if (-not (Test-PEFile $file)) { throw "$(Split-Path $file -Leaf) is not a valid DLL." }
    # Includes copies inside sub-folders (the Feeder profiles keep one in host64\)
    $found = @(Get-ChildItem -LiteralPath $Payload -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin '_addons', '_vulkan' } |
               ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Filter 'nvngx_dlssnr.dll' -ErrorAction SilentlyContinue })
    if ($found.Count -eq 0) {
        foreach ($t in @(Get-ChildItem -LiteralPath $Payload -Directory | Where-Object { -not $_.Name.StartsWith('_') })) {
            Copy-Item -LiteralPath $file -Destination (Join-Path $t.FullName 'nvngx_dlssnr.dll') -Force
            Write-Log "COMPONENTS: nvngx_dlssnr.dll added to $($t.Name)"
        }
        return @(Get-ChildItem -LiteralPath $Payload -Directory | Where-Object { -not $_.Name.StartsWith('_') } | ForEach-Object { $_.Name })
    }
    $names = @()
    foreach ($f in $found) {
        Copy-Item -LiteralPath $file -Destination $f.FullName -Force
        $top = $f.FullName.Substring($Payload.Length).TrimStart('\').Split('\')[0]
        Write-Log "COMPONENTS: nvngx_dlssnr.dll replaced in $($f.FullName.Substring($Payload.Length).TrimStart('\'))"
        if ($names -notcontains $top) { $names += $top }
    }
    return $names
}

function Update-AllInstalls([scriptblock]$onProgress) {
    # Re-apply each installed game's profile so it picks up the new add-ons / DLL
    $failed = @(); $n = 0
    $all = @(Get-Installs)
    foreach ($i in $all) {
        $n++
        if ($onProgress) { & $onProgress "Updating $n/$($all.Count): $($i.gameDir)" }
        if (-not (Test-Path -LiteralPath $i.gameDir)) { $failed += "$($i.gameDir) (folder not found)"; continue }
        try { Install-Instance $i.gameDir ([string]$i.profile) }
        catch { $failed += "$($i.gameDir) ($($_.Exception.Message))"; Write-Log "UPDATE FAILED: $($i.gameDir): $($_.Exception.Message)" }
    }
    return @($failed)
}
