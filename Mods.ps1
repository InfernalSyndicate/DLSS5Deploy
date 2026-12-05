# DLSS 5 Deploy - RenoDX mod catalog (from the RenoDX GitHub wiki) and ReShade updates.
# Dot-sourced after Core.ps1 and Scanner.ps1.

$ModsUrl    = 'https://raw.githubusercontent.com/wiki/clshortfuse/renodx/Mods.md'
$ModsWiki   = 'https://github.com/clshortfuse/renodx/wiki/Mods'
$ModsFile   = Join-Path $AppDir 'renodx-mods.json'
$ReShadeUrl = 'https://reshade.me/downloads/ReShade_Setup_Addon.exe'
$Roman      = @{ ii = '2'; iii = '3'; iv = '4'; v = '5'; vi = '6'; vii = '7'; viii = '8'; ix = '9'; x = '10' }
$SuffixRe   = '\b(remastered|remaster|definitive edition|goty edition|game of the year edition|game of the year|goty|directors cut|director s cut|enhanced edition|complete edition|deluxe edition|anniversary edition|special edition|ultimate edition|hd|redux)\b'
$ManualRe   = 'download the build|channel|discord\.com|nexusmods|manual'

# ---------------- wiki parsing ----------------
function Clean-Md([string]$s) {
    $s = $s -replace '!\[[^\]]*\]\([^)]*\)', ''
    $s = $s -replace '\[([^\]]*)\]\([^)]*\)', '$1'
    $s = $s -replace '(?i)<br\s*/?>', ' '
    $s = $s -replace '<[^>]+>', ''
    $s = $s -replace ':white_check_mark:|:construction:|&middot;|&nbsp;', ' '
    return ($s -replace '\s+', ' ').Trim()
}

function Get-AddonUrls([string]$text) {
    $out = @{}
    foreach ($m in [regex]::Matches($text, '\]\((https?://[^)\s]+?\.addon(32|64))\)', 'IgnoreCase')) {
        if (-not $out.ContainsKey($m.Groups[2].Value)) { $out[$m.Groups[2].Value] = $m.Groups[1].Value }
    }
    return $out
}

function ConvertFrom-ModsMarkdown([string]$md) {
    $entries = New-Object System.Collections.ArrayList
    $generic = $null
    foreach ($line in ($md -split "`r?`n")) {
        $s = $line.Trim()
        if ($s.StartsWith('#')) {
            $title = (Clean-Md ($s.TrimStart('#') -replace '\[!\[.*', '')).Trim()
            $u = Get-AddonUrls $s
            if ($title -match '^(?i)related mods') { $generic = $null }
            elseif ($title -match '(?i)engine|generic' -or $u.Count) { $generic = @{ Title = $title; Urls = $u } }
            else { $generic = $null }
            continue
        }
        if (-not $s.StartsWith('|')) {
            if ($generic -and $generic.Urls.Count -eq 0) { $more = Get-AddonUrls $s; foreach ($k in @($more.Keys)) { $generic.Urls[$k] = $more[$k] } }
            continue
        }
        $cells = @($s.Trim('|').Split('|') | ForEach-Object { $_.Trim() })
        if ($cells.Count -eq 0 -or $cells[0] -in @('Name', 'Game') -or $cells[0] -match '^[:\- ]*$') { continue }
        $name = Clean-Md $cells[0]
        if (-not $name) { continue }
        $own = Get-AddonUrls $s
        $nexus = ''; $m = [regex]::Match($s, '\]\((https?://(?:www\.)?nexusmods\.com/[^)\s]+)\)', 'IgnoreCase'); if ($m.Success) { $nexus = $m.Groups[1].Value }
        $other = ''
        foreach ($lm in [regex]::Matches($s, '\]\((https?://[^)\s]+)\)')) {
            $u = $lm.Groups[1].Value
            if ($u -notmatch 'img\.shields\.io|\.addon(32|64)$|nexusmods\.com') { $other = $u; break }
        }
        $status = if ($s -match ':white_check_mark:') { 'ok' } elseif ($s -match ':construction:') { 'wip' } else { '' }
        $notes = @([regex]::Matches($s, '\]\(#\s*"([^"]*)"\)') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_.Trim() })
        if ($generic -and $own.Count -eq 0) { $notes += @($cells | Select-Object -Skip 1 | ForEach-Object { Clean-Md $_ } | Where-Object { $_.Length -gt 2 }) }
        $note = ($notes -join ' ')
        if ($note.Length -gt 400) { $note = $note.Substring(0, 400) }

        if ($own.Count) { $kind = 'game'; $urls = $own; $mod = $name }
        elseif ($generic -and $generic.Urls.Count) { $kind = 'engine'; $urls = $generic.Urls; $mod = $generic.Title }
        elseif ($nexus -or $other) { $kind = 'external'; $urls = @{}; $mod = $name }
        else { continue }
        [void]$entries.Add([pscustomobject]@{
            name = $name; mod = $mod; kind = $kind; status = $status; note = $note
            url64 = [string]$urls['64']; url32 = [string]$urls['32']; link = $(if ($nexus) { $nexus } elseif ($other) { $other } else { $ModsWiki })
        })
    }
    return @($entries)
}

# ---------------- catalog cache ----------------
function Update-ModCatalog([bool]$force) {
    $cache = Read-Json $ModsFile
    if (-not $force -and $cache -and $cache.fetched) {
        try { if (((Get-Date) - [datetime]$cache.fetched).TotalHours -lt 24) { return @($cache.entries) } } catch { }
    }
    $tmp = Join-Path $env:TEMP 'dlss5deploy_mods.md'
    if (Get-Web $ModsUrl $tmp) {
        $entries = @(ConvertFrom-ModsMarkdown (Get-Content -LiteralPath $tmp -Raw -Encoding UTF8))
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        if ($entries.Count -gt 20) {
            ConvertTo-Json -InputObject ([ordered]@{ fetched = (Get-Date).ToString('s'); source = $ModsUrl; entries = $entries }) -Depth 4 |
                Set-Content -LiteralPath $ModsFile -Encoding UTF8
            Write-Log "MODS: RenoDX mod list updated ($($entries.Count) entries)"
            return $entries
        }
    }
    Write-Log 'MODS: could not download the RenoDX mod list - using the cached copy'
    if ($cache) { return @($cache.entries) }
    return @()
}

function Get-ModCatalog {
    # Cached catalog with pre-computed name keys (fast matching)
    $c = Read-Json $ModsFile
    if (-not $c) { return @() }
    $list = @($c.entries | Where-Object { $_ })
    foreach ($e in $list) { $k = Get-NameKeys $e.name; $e | Add-Member -NotePropertyName k0 -NotePropertyValue $k[0] -Force; $e | Add-Member -NotePropertyName k1 -NotePropertyValue $k[1] -Force }
    return $list
}

# ---------------- matching ----------------
function Get-NameKey([string]$s) {
    $s = $s -replace $SuffixRe, ' '
    $w = @([regex]::Matches($s, '[a-z0-9]+') | ForEach-Object { if ($Roman.ContainsKey($_.Value)) { $Roman[$_.Value] } else { $_.Value } })
    if ($w.Count -gt 1 -and $w[0] -eq 'the') { $w = $w[1..($w.Count - 1)] }
    return ($w -join '')
}

function Get-NameKeys([string]$n) {
    $n = ([string]$n).ToLower().Replace('&', ' and ')
    $n = $n -replace '[\u2122\u00AE\u00A9\u2019'']', ''
    $full = Get-NameKey $n
    $base = Get-NameKey (($n -split '\s*[:\u2013\u2014]\s+|\s+-\s+')[0])
    return @($full, $base)
}

function Find-RenoDXMod($game, $catalog) {
    # Best wiki entry for a game: exact name > name without subtitle; game-specific mods beat engine-wide ones.
    $gk = Get-NameKeys $game.name
    $best = $null; $rank = 99
    foreach ($e in $catalog) {
        $mk = if ($e.PSObject.Properties['k0']) { @($e.k0, $e.k1) } else { Get-NameKeys $e.name }
        if ($mk[0].Length -lt 3) { continue }
        $r = -1
        if ($gk[0] -eq $mk[0]) { $r = 0 }
        elseif ($gk[1] -eq $mk[0] -and $gk[1].Length -ge 4) { $r = 1 }
        elseif ($gk[0] -eq $mk[1] -and $mk[1].Length -ge 4 -and $mk[1] -ne $mk[0]) { $r = 2 }
        if ($r -lt 0) { continue }
        $r = $r * 3 + $(switch ($e.kind) { 'game' { 0 } 'external' { 1 } default { 2 } })
        if ($r -lt $rank) { $best = $e; $rank = $r }
    }
    if (-not $best) { return $null }
    $url = if ($game.bits -eq 32) { $best.url32 } else { $best.url64 }
    $manual = (-not $url) -or ($best.kind -eq 'engine' -and $best.note -match $ManualRe)
    $file = if ($url) { [IO.Path]::GetFileName(([uri]$url).AbsolutePath) } else { '' }
    $why = ''
    if ($manual) {
        if ($best.kind -eq 'external') { $why = 'This mod is only offered on an external site.' }
        elseif (-not $url -and ($best.url64 -or $best.url32)) { $why = "No $($game.bits)-bit build is listed for this mod." }
        else { $why = 'The wiki says this game needs a special build or extra steps.' }
    }
    return [pscustomobject]@{ entry = $best; url = $(if ($manual) { '' } else { $url }); file = $(if ($manual) { '' } else { $file }); manual = $manual; why = $why; link = $best.link }
}

function Save-ModToLibrary([string]$url, [string]$file) {
    New-Item -ItemType Directory -Path $AddonLib -Force | Out-Null
    $tmp = Join-Path $env:TEMP ('dlss5deploy_' + $file)
    if (-not (Get-Web $url $tmp)) { throw "Could not download $file from $url" }
    if (-not (Test-PEFile $tmp)) { Remove-Item -LiteralPath $tmp -Force; throw "$file downloaded, but it isn't a valid add-on (the link may point to a web page)." }
    Move-Item -LiteralPath $tmp -Destination (Join-Path $AddonLib $file) -Force
    Write-Log "MODS: downloaded $file into the add-on library"
}

# ---------------- ReShade ----------------
function Get-PEBits([string]$path) {
    try {
        $fs = [IO.File]::OpenRead($path); $br = New-Object IO.BinaryReader($fs)
        $fs.Position = 0x3C; $pe = $br.ReadInt32(); $fs.Position = $pe + 4; $m = $br.ReadUInt16(); $fs.Close()
        if ($m -eq 0x8664) { return 64 } elseif ($m -eq 0x14c) { return 32 }
    } catch { }
    return 0
}

function New-StandardProfiles($dlls) {
    # ReShade-only profiles for 32-bit, DirectX 9 and OpenGL games, built from ReShade's DLLs plus the
    # ReShade.ini / shaders of the main profile. Existing profiles are never touched.
    $base = Join-Path $Payload 'DX10-12_64bit'
    $created = @()
    $plan = @(@('DX10-12_32bit', 'dxgi.dll', '32'), @('DX9_32bit', 'd3d9.dll', '32'), @('DX9_64bit', 'd3d9.dll', '64'), @('OpenGL_64bit', 'opengl32.dll', '64'), @('OpenGL_32bit', 'opengl32.dll', '32'))
    foreach ($pl in $plan) {
        $dir = Join-Path $Payload $pl[0]
        if ((Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1) -or -not $dlls.ContainsKey($pl[2])) { continue }
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -LiteralPath $dlls[$pl[2]] -Destination (Join-Path $dir $pl[1]) -Force
        foreach ($x in 'ReShade.ini', 'reshade-shaders') {
            $src = Join-Path $base $x
            if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $dir -Recurse -Force }
        }
        $created += $pl[0]
    }
    if ($created) { Write-Log "PROFILES: created $($created -join ', ')" }
    return $created
}

# ================= DLSS5-Feeder profiles (DLSS 5 for games with no native DLSS, incl. 32-bit) =================
# How it works (DLSS5-Feeder, MIT): a small ReShade add-on inside the game (dlss5-feed.addon32/64) plus the
# DLSS5_Feed.fx shader copy the game's colour/depth/motion-vector frames into shared textures. A separate
# 64-bit helper process (host64\dlss5-feed-host64.exe, with its own ReShade + renodx-dlss5.addon64 and
# nvngx_dlssnr.dll) runs DLSS 5 on them and hands the result back. The game launches the helper by itself.
$FeederSrc = Join-Path $Payload '_feeder'

function Get-NewestHostAddon {
    # The current RenoDX DLSS add-on from the main 64-bit profile (has the multi-pass options the old Feeder-bundled build lacks)
    $f = Join-Path $Payload 'DX10-12_64bit\renodx-dlss.addon64'
    if ((Test-Path -LiteralPath $f) -and (Test-PEFile $f)) { return $f }
    return $null
}

function Sync-FeederHostAddon {
    # One-time upgrade: Feeder profiles that still hold the add-on bundled with the Feeder get the current RenoDX DLSS add-on.
    # Profiles where the add-on was changed since (Update components) are left alone.
    $newer = Get-NewestHostAddon
    $orig = Join-Path $FeederSrc 'host64\renodx-dlss5.addon64'
    if (-not $newer -or -not (Test-Path -LiteralPath $orig)) { return @() }
    $origHash = (Get-FileHash -LiteralPath $orig -Algorithm SHA256).Hash
    $newHash = (Get-FileHash -LiteralPath $newer -Algorithm SHA256).Hash
    $done = @()
    foreach ($n in 'NoDLSS_DX11-12_64bit', 'NoDLSS_DX11-12_32bit') {
        $dir = Join-Path $Payload $n
        $h = if (Test-Path -LiteralPath (Join-Path $dir 'host64')) { Join-Path $dir 'host64' } else { $dir }
        $t = Join-Path $h 'renodx-dlss5.addon64'
        if (-not (Test-Path -LiteralPath $t)) { continue }
        $cur = (Get-FileHash -LiteralPath $t -Algorithm SHA256).Hash
        if ($cur -eq $origHash -and $cur -ne $newHash) { Copy-Item -LiteralPath $newer -Destination $t -Force; $done += $n }
    }
    if ($done) { Write-Log "PROFILES: upgraded the DLSS add-on in $($done -join ', ') to the current RenoDX DLSS build" }
    return $done
}

function New-FeederProfile([int]$bits, $rs, [string]$neural, [string]$dlss) {
    $name = "NoDLSS_DX11-12_${bits}bit"
    $dir = Join-Path $Payload $name
    if (Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1) { return $null }
    $feed  = Join-Path $FeederSrc "dlss5-feed.addon$bits"
    $hostExe = Join-Path $FeederSrc 'host64\dlss5-feed-host64.exe'
    $hostAddon = Join-Path $FeederSrc 'host64\renodx-dlss5.addon64'
    $shaders = Join-Path $FeederSrc 'reshade-shaders'
    if (-not (Test-Path -LiteralPath $feed) -or -not (Test-Path -LiteralPath $hostAddon) -or -not (Test-Path -LiteralPath $shaders)) { return $null }
    if (-not $rs.ContainsKey("$bits") -or -not $rs.ContainsKey('64')) { return $null }
    if ($bits -eq 32 -and -not (Test-Path -LiteralPath $hostExe)) { return $null }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $utf8 = New-Object Text.UTF8Encoding $false
    $provider = if (Test-Path -LiteralPath (Join-Path $shaders 'Shaders\lumenite_Kernel.fx')) { 3 } else { 2 }
    $tech = if ($provider -eq 3) { 'Lumenite_Kernel@lumenite_Kernel.fx' } else { 'vort_MotionEffects@vort_Motion.fx' }
    Copy-Item -LiteralPath $rs["$bits"] -Destination (Join-Path $dir 'dxgi.dll') -Force
    Copy-Item -LiteralPath $feed -Destination $dir -Force
    Copy-Item -LiteralPath $shaders -Destination $dir -Recurse -Force
    [IO.File]::WriteAllText((Join-Path $dir 'ReShade.ini'), ("[ADDON]`r`nAddonPath=.\`r`n`r`n[GENERAL]`r`nEffectSearchPaths=.\reshade-shaders\Shaders\**`r`nTextureSearchPaths=.\reshade-shaders\Textures\**`r`nPresetPath=.\ReShadePreset.ini`r`nPreprocessorDefinitions=DLSS5_MV_PROVIDER=$provider`r`n"), $utf8)
    [IO.File]::WriteAllText((Join-Path $dir 'ReShadePreset.ini'), ("PreprocessorDefinitions=DLSS5_MV_PROVIDER=$provider`r`nTechniqueSorting=$tech,DLSS5_Feed@DLSS5_Feed.fx`r`nTechniques=$tech,DLSS5_Feed@DLSS5_Feed.fx`r`n"), $utf8)
    [IO.File]::WriteAllText((Join-Path $dir 'dlss5-feed.cfg'), ("enabled=1`r`nmode=2`r`nhdr=-1`r`ndepth_inverted=-1`r`nflags=-1`r`nreset_every=0`r`nwarmup_rebuild=180`r`nrebuild=0`r`nlog_frames=3`r`ncreate_delay=60`r`npreset=0`r`nwork_resolution=100`r`nmv_scale_x=1.000`r`nmv_scale_y=1.000`r`nhost_window=1`r`n"), $utf8)
    if ($bits -eq 32) {
        $h = Join-Path $dir 'host64'
        New-Item -ItemType Directory -Path $h -Force | Out-Null
        Copy-Item -LiteralPath $hostExe -Destination $h -Force
        Copy-Item -LiteralPath $rs['64'] -Destination (Join-Path $h 'dxgi.dll') -Force
        [IO.File]::WriteAllText((Join-Path $h 'ReShade.ini'), "[ADDON]`r`nAddonPath=.\`r`n", $utf8)
        [IO.File]::WriteAllText((Join-Path $h 'ReShadePreset.ini'), '', $utf8)
    } else { $h = $dir }
    Copy-Item -LiteralPath $hostAddon -Destination $h -Force
    $newer = Get-NewestHostAddon
    if ($newer) { Copy-Item -LiteralPath $newer -Destination (Join-Path $h 'renodx-dlss5.addon64') -Force }
    Copy-Item -LiteralPath $neural -Destination (Join-Path $h 'nvngx_dlssnr.dll') -Force
    Copy-Item -LiteralPath $dlss -Destination (Join-Path $h 'nvngx_dlss.dll') -Force
    return $name
}

function Get-DgVoodooDll([int]$bits) {
    # dgVoodoo2's D3D9 wrapper exists as a 32-bit and a 64-bit build; use the one that matches the game
    $vg = Join-Path $FeederSrc 'dgvoodoo'
    foreach ($p in @((Join-Path $vg "x$(if ($bits -eq 32) { '86' } else { '64' })\D3D9.dll"), (Join-Path $vg 'D3D9.dll'))) {
        if ((Test-Path -LiteralPath $p) -and ((Get-PEBits $p) -eq $bits)) { return $p }
    }
    return $null
}

function Set-DgConfText([string]$t) {
    # Settings the DX9 route needs: DX11 output, no watermark, and plenty of virtual video memory
    # (dgVoodoo's default VRAM = 256 MB makes games like Outlast fail with 'out of video memory').
    $t = ([regex]'(?m)^OutputAPI\s*=.*$').Replace($t, 'OutputAPI                            = d3d11_fl11_0', 1)
    $t = [regex]::Replace($t, '(?m)^dgVoodooWatermark\s*=.*$', 'dgVoodooWatermark                   = false')
    $t = [regex]::Replace($t, '(?m)^VRAM\s*=.*$', 'VRAM                                = 4096')
    # Report an NVIDIA card (vendor/device IDs). Games such as GTA IV size their video-memory options from the adapter ID,
    # and an emulated card with no ID is treated as an unknown GPU (low memory, e.g. 512 MB).
    $t = [regex]::Replace($t, '(?m)^AdapterIDType\s*=.*$', 'AdapterIDType                       = nvidia')
    return $t
}

function Repair-DgConf {
    # One-time upgrade of existing DX9 profiles / source config: raise the 256 MB VRAM default and set an NVIDIA adapter ID
    $files = @(Join-Path (Join-Path $FeederSrc 'dgvoodoo') 'dgVoodoo.conf')
    $files += @(Get-ChildItem -LiteralPath $Payload -Directory -Filter 'NoDLSS_DX9_*' -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'dgVoodoo.conf' })
    foreach ($f in $files) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        try {
            $t = [IO.File]::ReadAllText($f); $n = $t
            if ($n -match '(?m)^VRAM\s*=\s*(\d+)\s*$' -and [int]$Matches[1] -lt 2048) { $n = [regex]::Replace($n, '(?m)^VRAM\s*=.*$', 'VRAM                                = 4096') }
            if ($n -match '(?m)^AdapterIDType\s*=\s*$') { $n = [regex]::Replace($n, '(?m)^AdapterIDType\s*=.*$', 'AdapterIDType                       = nvidia') }
            if ($n -ne $t) {
                [IO.File]::WriteAllText($f, $n, (New-Object Text.UTF8Encoding $false))
                Write-Log "PROFILES: dgVoodoo config upgraded (VRAM 4096 MB, NVIDIA adapter ID) in $f"
            }
        } catch { }
    }
}

function New-Dx9FeederProfiles {
    # DirectX 9 games: dgVoodoo2 translates DX9 to DX11 inside the game, then the normal Feeder route applies.
    # = the NoDLSS_DX11-12_<bits>bit profile + dgVoodoo's D3D9.dll and config.
    $created = @()
    $vg = Join-Path $FeederSrc 'dgvoodoo'
    foreach ($bits in 64, 32) {
        $name = "NoDLSS_DX9_${bits}bit"
        $dir = Join-Path $Payload $name
        if (Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1) { continue }
        $base = Join-Path $Payload "NoDLSS_DX11-12_${bits}bit"
        $vgDll = Get-DgVoodooDll $bits
        if (-not (Test-Path -LiteralPath (Join-Path $base 'dxgi.dll')) -or -not $vgDll) { continue }
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -Path (Join-Path $base '*') -Destination $dir -Recurse -Force
        Copy-Item -LiteralPath $vgDll -Destination $dir -Force
        $conf = Join-Path $vg 'dgVoodoo.conf'
        if (Test-Path -LiteralPath $conf) {
            $t = [IO.File]::ReadAllText($conf)
            $t = Set-DgConfText $t
            [IO.File]::WriteAllText((Join-Path $dir 'dgVoodoo.conf'), $t, (New-Object Text.UTF8Encoding $false))
        }
        $created += $name
    }
    if ($created) { Write-Log "PROFILES: created $($created -join ', ') (DX9 via dgVoodoo2)" }
    return $created
}

function Update-DgVoodoo([string]$localDir, [scriptblock]$onProgress) {
    # Keeps dgVoodoo2's 32-bit and 64-bit D3D9.dll for the DX9 profiles.
    # $localDir = an extracted dgVoodoo2 folder; empty = download the latest official release from GitHub.
    $work = Join-Path $env:TEMP 'dlss5deploy_dgvoodoo'
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    try {
        $label = ''
        if ($localDir) {
            if (-not (Test-Path -LiteralPath $localDir -PathType Container)) { throw "Folder not found: $localDir" }
            $ex = $localDir; $label = Split-Path $localDir -Leaf
        } else {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $ProgressPreference = 'SilentlyContinue'
            if ($onProgress) { & $onProgress 'Looking up the latest dgVoodoo2 release...' }
            $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/dege-diosg/dgVoodoo2/releases/latest' -TimeoutSec 20 -Headers @{ 'User-Agent' = 'DLSS5Deploy' }
            $asset = @($rel.assets | Where-Object { $_.name -match '\.zip$' -and $_.name -notmatch 'dbg|debug' }) | Select-Object -First 1
            if (-not $asset) { throw 'No dgVoodoo2 download was found in the latest release.' }
            $zip = Join-Path $work $asset.name
            if ($onProgress) { & $onProgress "Downloading $($asset.name)..." }
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -UseBasicParsing -TimeoutSec 120 -Headers @{ 'User-Agent' = 'DLSS5Deploy' }
            $ex = Join-Path $work 'x'
            Expand-Archive -LiteralPath $zip -DestinationPath $ex -Force
            $label = [string]$asset.name
        }
        $vg = Join-Path $FeederSrc 'dgvoodoo'
        New-Item -ItemType Directory -Path $vg -Force | Out-Null
        # the plain MS\x86 and MS\x64 builds (not the ARM variants, which are also x86/x64 PE files)
        $got = @{}
        foreach ($f in @(Get-ChildItem -LiteralPath $ex -Recurse -File -Filter 'D3D9.dll')) {
            if ($f.FullName -match 'arm') { continue }
            $b = Get-PEBits $f.FullName
            if ($b -and -not $got.ContainsKey("$b")) { $got["$b"] = $f.FullName }
        }
        if (-not $got.ContainsKey('64') -or -not $got.ContainsKey('32')) { throw 'That folder does not contain both the 32-bit and the 64-bit D3D9.dll (MS\x86 and MS\x64).' }
        foreach ($b in '32', '64') {
            $d = Join-Path $vg "x$(if ($b -eq '32') { '86' } else { '64' })"
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            Copy-Item -LiteralPath $got[$b] -Destination (Join-Path $d 'D3D9.dll') -Force
        }
        $confSrc = Get-ChildItem -LiteralPath $ex -Recurse -File -Filter 'dgVoodoo.conf' | Select-Object -First 1
        if ($confSrc -and -not (Test-Path -LiteralPath (Join-Path $vg 'dgVoodoo.conf'))) { Copy-Item -LiteralPath $confSrc.FullName -Destination $vg -Force }
        # refresh the D3D9.dll inside existing DX9 profiles
        $refreshed = @()
        foreach ($b in 32, 64) {
            $pd = Join-Path $Payload "NoDLSS_DX9_${b}bit"
            if (Test-Path -LiteralPath (Join-Path $pd 'D3D9.dll')) {
                Copy-Item -LiteralPath (Join-Path $vg "x$(if ($b -eq 32) { '86' } else { '64' })\D3D9.dll") -Destination $pd -Force
                $refreshed += "NoDLSS_DX9_${b}bit"
            }
        }
        $created = @(New-Dx9FeederProfiles)
        Write-Log "DGVOODOO: $label; updated: $($refreshed -join ', '); created: $($created -join ', ')"
        return [pscustomobject]@{ release = $label; refreshed = $refreshed; created = $created }
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function New-GlFeederProfiles {
    # OpenGL games: the NoDLSS_DX11-12_<bits>bit profile with the game-side ReShade loaded as opengl32.dll.
    # DLSS5-Feeder supports OpenGL itself; the 32-bit helper in host64\ keeps its own dxgi.dll (it runs on D3D12).
    $created = @()
    foreach ($bits in 64, 32) {
        $name = "NoDLSS_OpenGL_${bits}bit"
        $dir = Join-Path $Payload $name
        if (Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1) { continue }
        $base = Join-Path $Payload "NoDLSS_DX11-12_${bits}bit"
        if (-not (Test-Path -LiteralPath (Join-Path $base 'dxgi.dll'))) { continue }
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -Path (Join-Path $base '*') -Destination $dir -Recurse -Force
        Move-Item -LiteralPath (Join-Path $dir 'dxgi.dll') -Destination (Join-Path $dir 'opengl32.dll') -Force
        $created += $name
    }
    if ($created) { Write-Log "PROFILES: created $($created -join ', ') (OpenGL via DLSS5-Feeder)" }
    return $created
}

function New-FeederProfiles($dlls) {
    $created = @()
    if (-not (Test-Path -LiteralPath $FeederSrc)) { return @() }
    $neural = @((Join-Path $Payload 'DX10-12_64bit\nvngx_dlssnr.dll'), (Join-Path $FeederSrc 'runtime\nvngx_dlssnr.dll')) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    $dlss = Join-Path $FeederSrc 'runtime\nvngx_dlss.dll'
    if (-not $neural -or -not (Test-Path -LiteralPath $dlss)) { return @() }
    foreach ($b in 64, 32) {
        $n = New-FeederProfile $b $dlls $neural $dlss
        if ($n) { $created += $n }
    }
    $created += @(New-Dx9FeederProfiles)
    $created += @(New-GlFeederProfiles)
    if ($created) { Write-Log "PROFILES: created $($created -join ', ') (DLSS5-Feeder)" }
    return $created
}

function Repair-ProxyBitness {
    # Makes sure every ReShade proxy DLL in a profile matches the profile's bitness (a 32-bit DLL in a 64-bit game never loads)
    $src = @{}
    foreach ($b in 32, 64) { $f = Join-Path $VkSource "ReShade$b.dll"; if ((Test-Path -LiteralPath $f) -and ((Get-PEBits $f) -eq $b)) { $src["$b"] = $f } }
    $fixed = @()
    foreach ($p in (Get-ChildItem -LiteralPath $Payload -Directory -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('_') })) {
        $want = 0
        if ($p.Name -match '32bit$') { $want = 32 } elseif ($p.Name -match '64bit$') { $want = 64 }
        foreach ($proxy in @(Get-ChildItem -LiteralPath $p.FullName -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $ProxyNames -contains $_.Name.ToLower() -and $_.FullName -notmatch '\\reshade-shaders\\' })) {
            $need = $want
            if ($proxy.FullName -match '\\host64\\') { $need = 64 }
            if (-not $need) { continue }
            $have = Get-PEBits $proxy.FullName
            if ($have -and $have -ne $need -and $src.ContainsKey("$need")) {
                Copy-Item -LiteralPath $src["$need"] -Destination $proxy.FullName -Force
                $fixed += $proxy.FullName.Substring($Payload.Length).TrimStart('\')
            }
        }
    }
    if ($fixed) { Write-Log "PROFILES: repaired wrong-bitness ReShade DLL in: $($fixed -join ', ')" }
    return $fixed
}

function Initialize-StandardProfiles {
    $null = Repair-ProxyBitness
    Repair-DgConf
    $null = Sync-FeederHostAddon
    # Called when the app starts: uses the ReShade DLLs kept for the Vulkan layer (bundled with the installer)
    $dlls = @{}
    foreach ($b in '64', '32') { $p = Join-Path $VkSource "ReShade$b.dll"; if (Test-Path -LiteralPath $p) { $dlls[$b] = $p } }
    # Fallback: reuse the ReShade DLL already sitting in the main 64-bit profile
    if (-not $dlls.ContainsKey('64')) { $p = Join-Path $Payload 'DX10-12_64bit\dxgi.dll'; if ((Test-Path -LiteralPath $p) -and ((Get-PEBits $p) -eq 64)) { $dlls['64'] = $p } }
    if (-not $dlls.Count) { Write-Log 'PROFILES: no ReShade DLLs found in payload\_vulkan - use Update components > Update ReShade to create the 32-bit/DX9/OpenGL profiles'; return @() }
    return @(New-StandardProfiles $dlls) + @(New-FeederProfiles $dlls)
}

function Get-ProfileBits([string]$profile) {
    if ($profile -match '32bit$') { return 32 }
    if ($profile -match '64bit$') { return 64 }
    $dir = Join-Path $Payload $profile
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue)) {
        if ($ProxyNames -contains $f.Name.ToLower()) { $b = Get-PEBits $f.FullName; if ($b) { return $b } }
    }
    if (Get-ChildItem -LiteralPath $dir -File -Filter '*.addon32' -ErrorAction SilentlyContinue | Select-Object -First 1) { return 32 }
    if (Get-ChildItem -LiteralPath $dir -File -Filter '*.addon64' -ErrorAction SilentlyContinue | Select-Object -First 1) { return 64 }
    return 0
}

function Expand-ReShadeSetup([string]$exe, [string]$outDir) {
    # The ReShade installer carries ReShade64.dll / ReShade32.dll in a zip archive appended to the exe.
    Add-Type -AssemblyName System.IO.Compression
    $bytes = [IO.File]::ReadAllBytes($exe)
    $eocd = -1
    for ($i = $bytes.Length - 22; $i -ge [Math]::Max(0, $bytes.Length - 65557); $i--) {
        if ($bytes[$i] -eq 0x50 -and $bytes[$i + 1] -eq 0x4B -and $bytes[$i + 2] -eq 5 -and $bytes[$i + 3] -eq 6) { $eocd = $i; break }
    }
    if ($eocd -lt 0) { throw 'No archive found inside the ReShade installer.' }
    $cdSize = [BitConverter]::ToUInt32($bytes, $eocd + 12); $cdOff = [BitConverter]::ToUInt32($bytes, $eocd + 16)
    $start = [long]$eocd - $cdSize - $cdOff
    if ($start -lt 0) { $start = 0 }
    $sub = New-Object byte[] ($bytes.Length - $start)
    [Array]::Copy($bytes, $start, $sub, 0, $sub.Length)
    $ms = New-Object IO.MemoryStream(, $sub)
    $zip = New-Object IO.Compression.ZipArchive($ms, [IO.Compression.ZipArchiveMode]::Read)
    $found = @{}
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    foreach ($en in $zip.Entries) {
        $leaf = [IO.Path]::GetFileName($en.FullName)
        if ($leaf -in @('ReShade64.dll', 'ReShade32.dll', 'ReShade64.json', 'ReShade32.json')) {
            $dest = Join-Path $outDir $leaf
            $in = $en.Open(); $out = [IO.File]::Create($dest); $in.CopyTo($out); $out.Close(); $in.Close()
            if ($leaf -ieq 'ReShade64.dll') { $found['64'] = $dest } elseif ($leaf -ieq 'ReShade32.dll') { $found['32'] = $dest }
        }
    }
    $zip.Dispose(); $ms.Dispose()
    if ($found.Count -eq 0) { throw 'ReShade64.dll / ReShade32.dll not found in the installer.' }
    return $found
}

function Update-ReShade([string]$source, [bool]$createProfiles, [scriptblock]$onProgress) {
    # $source: '' = download the latest add-on build; a ReShade_Setup*.exe; or a ReShade64/32.dll / dxgi.dll
    $work = Join-Path $env:TEMP 'dlss5deploy_reshade'
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $dlls = @{}
    if (-not $source) {
        if ($onProgress) { & $onProgress 'Downloading the latest ReShade (add-on build)...' }
        $source = Join-Path $work 'ReShade_Setup_Addon.exe'
        if (-not (Get-Web $ReShadeUrl $source)) { throw "Could not download ReShade from $ReShadeUrl" }
    }
    if ($source -match '\.exe$') {
        if ($onProgress) { & $onProgress 'Extracting ReShade DLLs...' }
        $dlls = Expand-ReShadeSetup $source $work
    } else {
        $b = Get-PEBits $source
        if (-not $b) { throw "$(Split-Path $source -Leaf) is not a valid DLL." }
        $dlls["$b"] = $source
    }
    $ver = ($dlls.Values | Select-Object -First 1 | ForEach-Object { Get-FileVersionText $_ })
    # Keep the Vulkan layer files (DLLs + layer manifests) for Vulkan games, and refresh the installed layer if we own it
    New-Item -ItemType Directory -Path $VkSource -Force | Out-Null
    foreach ($f in 'ReShade64.dll', 'ReShade32.dll', 'ReShade64.json', 'ReShade32.json') {
        $src = Join-Path $work $f
        if (-not (Test-Path -LiteralPath $src) -and $f -like '*.dll') { $b = $f.Substring(7, 2); if ($dlls.ContainsKey($b)) { $src = $dlls[$b] } }
        if (Test-Path -LiteralPath $src) {
            Copy-Item -LiteralPath $src -Destination (Join-Path $VkSource $f) -Force
            if (Test-Path -LiteralPath $VkOwned) { Copy-Item -LiteralPath $src -Destination (Join-Path $VkCommon $f) -Force }
        }
    }
    $changed = @()
    foreach ($p in (Get-ChildItem -LiteralPath $Payload -Directory | Where-Object { -not $_.Name.StartsWith('_') })) {
        foreach ($proxy in (Get-ChildItem -LiteralPath $p.FullName -File -Recurse | Where-Object { $ProxyNames -contains $_.Name.ToLower() -and $_.FullName -notmatch '\\reshade-shaders\\' })) {
            $bits = Get-PEBits $proxy.FullName
            if (-not $bits) { $bits = $(if ($p.Name -like '*32bit') { 32 } else { 64 }) }
            if ($dlls.ContainsKey("$bits")) {
                Copy-Item -LiteralPath $dlls["$bits"] -Destination $proxy.FullName -Force
                $changed += $proxy.FullName.Substring($Payload.Length).TrimStart('\')
            }
        }
    }
    $created = @()
    if ($createProfiles) { $created = @(New-StandardProfiles $dlls) + @(New-FeederProfiles $dlls) }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    Write-Log "RESHADE: updated to $ver in: $($changed -join ', ')$(if ($created) { '; created profiles: ' + ($created -join ', ') })"
    return [pscustomobject]@{ version = $ver; changed = $changed; created = $created }
}
