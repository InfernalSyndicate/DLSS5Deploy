# DLSS 5 Deploy - game discovery & analysis (dot-sourced after Core.ps1)

$GamesFile    = Join-Path $AppDir 'games.json'
$SettingsFile = Join-Path $AppDir 'settings.json'
$IconDir      = Join-Path $AppDir 'icons'
$CoverDir     = Join-Path $AppDir 'covers'
$ScanState    = @{ Cancel = $false }       # replaced by a shared, thread-safe table in the background worker

# Executables / folders that are never the game itself
$StrictSkip = '^(unins|crashreport|crashhandler|unitycrash|vc_?redist|dxsetup|dotnet|easyanticheat|eac_|beclient|battleye)|installer|setup|updater|helper|webview|cefsub|bootstrap|activation|launcher|swapper|vconsole|workshop|configtool|crashpad|prereq|redist|benchmark'
$LooseSkip  = '^(unins|crashreport|crashhandler|unitycrash|vc_?redist|dxsetup|dotnet|easyanticheat|eac_|beclient|battleye)|installer|setup|redist|crashpad'
$BadDirs    = '\\(Core|Support|__Installer|__overlay|_CommonRedist|Redist|Redistributables?|Installers?|Prerequisites?|DirectX|DotNet|vcredist|Tools|Engine\\Extras)\\'
$IcoSkip    = 'unins|install|setup|eaapp|origin|steam|support|redist|update|launcher|crash|directx'

# Shape of a saved game entry (older games.json files are upgraded to this on load)
$GameDefaults = [ordered]@{
    name = ''; dir = ''; exe = ''; installDir = ''; api = 'Unknown'; bits = 0; dlss = $false; dlssPath = ''
    profile = ''; source = 'Manual'; icon = ''; evidence = ''; appId = ''; cover = ''; dlssDirs = @(); extras = @(); extrasChosen = $false; vulkan = $false
    antiCheat = @(); storeCats = @(); riskChecked = $false; riskOverride = ''
}

# ---------------- settings / saved games ----------------
function Get-Settings {
    # drives = $null means "never saved" -> all fixed drives ticked by default
    $d = [pscustomobject]@{ drives = $null; customRoots = @(); fetchArt = $true; matchMods = $true; checkStore = $true }
    $r = Read-Json $SettingsFile
    if ($r) {
        if ($r.PSObject.Properties['drives'])      { $d.drives = @($r.drives | Where-Object { $_ }) }
        if ($r.PSObject.Properties['customRoots']) { $d.customRoots = @($r.customRoots | Where-Object { $_ }) }
        if ($null -ne $r.fetchArt) { $d.fetchArt = [bool]$r.fetchArt }
        if ($null -ne $r.matchMods) { $d.matchMods = [bool]$r.matchMods }
        if ($null -ne $r.checkStore) { $d.checkStore = [bool]$r.checkStore }
    }
    return $d
}
function Save-Settings($s) { $s | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $SettingsFile -Encoding UTF8 }

function Repair-Game($g) {
    foreach ($k in $GameDefaults.Keys) {
        if (-not $g.PSObject.Properties[$k]) { $g | Add-Member -NotePropertyName $k -NotePropertyValue $GameDefaults[$k] }
    }
    if (-not $g.installDir) { $g.installDir = $g.dir }
    # Older scans mistook a DLSS5-Feeder helper folder (host64\) for the game's own DLSS
    if ($g.dlssPath -and ([string]$g.dlssPath -match '\\host64\\')) {
        $g.dlssDirs = @(@($g.dlssDirs) | Where-Object { $_ -and ([string]$_ -notmatch '\\host64$') })
        if (@($g.dlssDirs).Count -eq 0) { $g.dlss = $false; $g.dlssPath = '' }
    }
    return $g
}
function Get-Games  { return @(Read-Json $GamesFile | Where-Object { $_ -and $_.dir } | ForEach-Object { Repair-Game $_ }) }
function Save-Games($g) { ConvertTo-Json -InputObject @($g) -Depth 4 | Set-Content -LiteralPath $GamesFile -Encoding UTF8 }

# ---------------- naming helpers ----------------
function Clean-Name([string]$n) {
    $n = $n -replace '[\u2122\u00AE\u00A9]', ''
    $n = $n -replace '_', ' '
    $n = $n -replace '\s+', ' '
    return $n.Trim()
}

function Get-FolderGameName([string]$dir) {
    # For a folder like ...\Stalker2\Binaries\Win64 return "Stalker2" instead of "Win64"
    $p = Format-Dir $dir
    while ((Split-Path $p -Leaf) -match '^(Win64|Win32|x64|x86|x64_retail|bin|Binaries|Retail|Build|Final|System|Shipping)$') {
        $parent = Split-Path $p -Parent
        if (-not $parent) { break }
        $p = $parent
    }
    return Clean-Name (Split-Path $p -Leaf)
}

function Get-CacheKey([string]$name, [string]$dir) {
    # File name for cached icons / covers: readable name + short hash of the folder (avoids clashes)
    $sha = [Security.Cryptography.SHA256]::Create()
    $h = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes((Format-Dir $dir).ToLower()))
    $sha.Dispose()
    $hex = -join ($h[0..3] | ForEach-Object { $_.ToString('x2') })
    return (($name -replace '[^\w\-]', '_') + '_' + $hex)
}

# ---------------- launcher discovery ----------------
function Get-SteamRoot {
    foreach ($k in 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam', 'HKCU:\Software\Valve\Steam') {
        try {
            $v = Get-ItemProperty $k -ErrorAction Stop
            $p = $v.InstallPath
            if (-not $p) { $p = $v.SteamPath }
            if ($p) { return ($p -replace '/', '\') }
        } catch { }
    }
    return $null
}

function Get-SteamLibraryPaths {
    $steam = Get-SteamRoot
    if (-not $steam) { return @() }
    $paths = @(Join-Path $steam 'steamapps')
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        foreach ($m in [regex]::Matches((Get-Content -LiteralPath $vdf -Raw -Encoding UTF8), '"path"\s+"([^"]+)"')) {
            $paths += (Join-Path ($m.Groups[1].Value -replace '\\\\', '\') 'steamapps')
        }
    }
    return @($paths | Select-Object -Unique | Where-Object { Test-Path -LiteralPath $_ })
}

function Get-SteamGames {
    $out = @()
    foreach ($lib in (Get-SteamLibraryPaths)) {
        foreach ($f in (Get-ChildItem -LiteralPath $lib -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue)) {
            $t = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8
            $n = [regex]::Match($t, '"name"\s+"([^"]*)"')
            $d = [regex]::Match($t, '"installdir"\s+"([^"]*)"')
            if (-not $n.Success -or -not $d.Success) { continue }
            $name = Clean-Name $n.Groups[1].Value
            if ($name -match 'Steamworks|Proton|Steam Linux Runtime|Redistributable|^SteamVR|^Wallpaper Engine') { continue }
            $dir = Join-Path $lib ('common\' + $d.Groups[1].Value)
            if (Test-Path -LiteralPath $dir) {
                $out += [pscustomobject]@{ Name = $name; Dir = $dir; Source = 'Steam'; AppId = ($f.BaseName -replace 'appmanifest_', '') }
            }
        }
    }
    return $out
}

function Get-EpicGames {
    $out = @()
    $dir = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    if (Test-Path -LiteralPath $dir) {
        foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter *.item -ErrorAction SilentlyContinue)) {
            $j = Read-Json $f.FullName
            if ($j -and $j.DisplayName -and $j.InstallLocation -and (Test-Path -LiteralPath $j.InstallLocation)) {
                $out += [pscustomobject]@{ Name = (Clean-Name $j.DisplayName); Dir = $j.InstallLocation; Source = 'Epic'; AppId = '' }
            }
        }
    }
    return $out
}

function Get-GogGames {
    $out = @()
    try {
        foreach ($k in (Get-ChildItem 'HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games' -ErrorAction Stop)) {
            $p = Get-ItemProperty $k.PSPath
            if ($p.gameName -and $p.path -and (Test-Path -LiteralPath $p.path)) {
                $out += [pscustomobject]@{ Name = (Clean-Name $p.gameName); Dir = $p.path; Source = 'GOG'; AppId = '' }
            }
        }
    } catch { }
    return $out
}

function Get-ChildGames([string]$root, [string]$source) {
    $out = @()
    foreach ($d in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
        if ($d.Name -match '^(\$|System Volume|Windows|Recovery|Common Files|_CommonRedist|Steamworks)') { continue }
        # Steam tools and compatibility layers (also met as plain folders, e.g. in a library shared with Linux)
        if ($d.Name -match '^(Proton([ ._-]|$)|GE-Proton|SteamVR|Steam ?Linux ?Runtime|Steamworks|Steam Controller|Wallpaper Engine)') { continue }
        # launchers and store clients are not games
        if ($d.Name -match '^(Battle\.?net|Steam|SteamVR|Epic Games( Launcher)?|Epic Online Services|Ubisoft (Connect|Game Launcher)|Uplay|EA (app|Desktop)|Origin|GOG Galaxy|Rockstar Games( Launcher)?|Launcher|Riot Client|Bethesda\.net Launcher|Amazon Games|Xbox|DirectX)$') { continue }
        $out += [pscustomobject]@{ Name = (Clean-Name $d.Name); Dir = $d.FullName; Source = $source; AppId = '' }
    }
    return $out
}

function Test-UnderRoot([string]$path, [string[]]$roots) {
    foreach ($r in $roots) {
        if (-not $r) { continue }
        $rr = $r.TrimEnd('\') + '\'
        if ($path.StartsWith($rr, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Find-GameCandidates([string[]]$drives, [string[]]$customRoots, [scriptblock]$onProgress) {
    $all = @($drives) + @($customRoots)
    $found = @()

    & $onProgress 'Reading Steam / Epic / GOG libraries...'
    foreach ($g in @(Get-SteamGames) + @(Get-EpicGames) + @(Get-GogGames)) {
        if ($g -and (Test-UnderRoot $g.Dir $all)) { $found += $g }
    }

    $subs = 'Games', 'Game', 'SteamLibrary\steamapps\common', 'Steam\steamapps\common',
            'Program Files (x86)\Steam\steamapps\common', 'Epic Games', 'Program Files\Epic Games',
            'GOG Games', 'Program Files (x86)\GOG Galaxy\Games', 'XboxGames', 'Origin Games',
            'Program Files\EA Games', 'Program Files (x86)\EA Games'
    foreach ($d in $drives) {
        foreach ($s in $subs) {
            $p = Join-Path $d $s
            if (Test-Path -LiteralPath $p) {
                & $onProgress "Looking in $p"
                $found += @(Get-ChildGames $p 'Folder')
            }
        }
    }
    foreach ($c in $customRoots) {
        if (-not (Test-Path -LiteralPath $c)) { continue }
        & $onProgress "Looking in $c"
        if (Get-ChildItem -LiteralPath $c -Filter *.exe -File -ErrorAction SilentlyContinue | Select-Object -First 1) {
            # the folder itself is a game - don't treat its sub-folders (bin, data...) as games
            $found += [pscustomobject]@{ Name = (Clean-Name (Split-Path $c -Leaf)); Dir = $c; Source = 'Folder'; AppId = '' }
        } else {
            $found += @(Get-ChildGames $c 'Folder')
        }
    }

    # de-duplicate by directory (launcher entries come first, so they win)
    $seen = @{}; $uniq = @()
    foreach ($g in $found) {
        $k = (Format-Dir $g.Dir).ToLower()
        if (-not $seen.ContainsKey($k)) { $seen[$k] = $true; $uniq += $g }
    }
    return $uniq
}

# ---------------- executable analysis ----------------
function Get-PEInfo([string]$file) {
    # Reads the file in chunks looking for graphics DLL names, as ASCII and as UTF-16
    $bits = 0
    $apis = New-Object 'Collections.Generic.List[string]'
    $tokens = @('d3d12', 'd3d11', 'd3d10', 'd3d9', 'opengl32', 'vulkan-1', 'dxgi')
    $ascii = @{}; $wide = @{}
    foreach ($t in $tokens) {
        $ascii[$t] = "$t.dll"
        $wide[$t]  = ((("$t.dll").ToCharArray() | ForEach-Object { [string]$_ + [char]0 }) -join '')
    }
    $fs = $null
    try {
        $fs = New-Object IO.FileStream($file, 'Open', 'Read', 'ReadWrite')   # works even while the game is running
        $br = New-Object IO.BinaryReader($fs)
        try {
            $fs.Position = 0x3C; $pe = $br.ReadInt32()
            if ($pe -gt 0 -and $pe -lt $fs.Length - 6) {
                $fs.Position = $pe + 4; $machine = $br.ReadUInt16()
                if ($machine -eq 0x8664) { $bits = 64 } elseif ($machine -eq 0x14c) { $bits = 32 }
            }
        } catch { }
        $fs.Position = 0
        $chunk = 32MB; $overlap = 64
        $buf = New-Object byte[] ($chunk + $overlap)
        $carry = 0
        $enc = [Text.Encoding]::GetEncoding(28591)
        while ($true) {
            $n = $fs.Read($buf, $carry, $chunk)
            if ($n -le 0) { break }
            $total = $carry + $n
            $text = $enc.GetString($buf, 0, $total)
            foreach ($t in $tokens) {
                if ($apis.Contains($t)) { continue }
                if ($text.IndexOf($ascii[$t], [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                    $text.IndexOf($wide[$t],  [StringComparison]::OrdinalIgnoreCase) -ge 0) { $apis.Add($t) }
            }
            if ($apis.Contains('d3d12') -or $apis.Contains('d3d11')) { break }   # profile decided - stop early
            if ($total -ge $overlap) { [Array]::Copy($buf, $total - $overlap, $buf, 0, $overlap); $carry = $overlap }
            else { $carry = $total }
        }
    } catch { } finally { if ($fs) { $fs.Close() } }
    return @{ Bits = $bits; Apis = @($apis) }
}

function Find-GameExe([string]$dir, [string]$gameName = '') {
    $dir = Format-Dir $dir
    $leafNorm = ((Split-Path $dir -Leaf).ToLower() -replace '[^a-z0-9]', '')
    $nameNorm = ($gameName.ToLower() -replace '[^a-z0-9]', '')
    $all = @(Get-ChildItem -LiteralPath $dir -Recurse -Depth 4 -Filter *.exe -File -ErrorAction SilentlyContinue |
              Where-Object { $_.Length -ge 100KB -and $_.Name -notlike 'dlss5-feed*' -and $_.DirectoryName -notmatch '\\host64$' })   # never our own DLSS5-Feeder helper
    # Launcher stubs: a tiny exe in the game root with the same name as a much bigger exe deeper down
    # (Hogwarts Legacy: HogwartsLegacy.exe 0.3 MB next to Phoenix\Binaries\Win64\HogwartsLegacy.exe 430 MB). The real game binary is the big one.
    $sizeByBase = @{}
    foreach ($e in $all) { $b = [IO.Path]::GetFileNameWithoutExtension($e.Name).ToLower(); if (-not $sizeByBase.ContainsKey($b) -or $e.Length -gt $sizeByBase[$b]) { $sizeByBase[$b] = $e.Length } }
    $all = @($all | Where-Object { $b = [IO.Path]::GetFileNameWithoutExtension($_.Name).ToLower(); -not ($_.Length -lt 2MB -and $sizeByBase[$b] -gt (20 * $_.Length)) })
    foreach ($pass in 1, 2) {
        $best = $null; $bestScore = -1
        foreach ($e in $all) {
            $relDir = $e.DirectoryName.Substring([Math]::Min($dir.Length, $e.DirectoryName.Length)) + '\'
            if ($pass -eq 1) {
                if ($e.Name -match $StrictSkip) { continue }
                if ($relDir -match $BadDirs) { continue }
            } elseif ($e.Name -match $LooseSkip) { continue }

            $sc = [math]::Min($e.Length / 1MB, 300)
            $base = ([IO.Path]::GetFileNameWithoutExtension($e.Name).ToLower() -replace '[^a-z0-9]', '')
            if ($base -and ($base -eq $leafNorm -or $base -eq $nameNorm)) { $sc += 3000 }
            elseif ($base.Length -ge 5 -and ($nameNorm.Contains($base) -or $leafNorm.Contains($base))) { $sc += 1500 }
            if ($relDir -eq '\') { $sc += 400 }
            if (Get-ChildItem -LiteralPath $e.DirectoryName -Filter 'nvngx_dlss*.dll' -File -ErrorAction SilentlyContinue | Select-Object -First 1) { $sc += 2000 }
            if ($e.Name -match 'Shipping') { $sc += 4000 }
            if ($relDir -match '\\Binaries\\Win(64|32)\\$') { $sc += 1000 }
            if (Test-Path -LiteralPath (Join-Path $e.DirectoryName 'UnityPlayer.dll')) { $sc += 500 }
            if ($sc -gt $bestScore) { $bestScore = $sc; $best = $e }
        }
        if ($best) { return $best }
    }
    return $null
}

# ---------------- icons & cover art ----------------
function Read-IcoImage([string]$path) {
    # Largest frame of an .ico as a Bitmap. Reads PNG-compressed frames directly, because GDI+'s Icon class garbles them.
    $bytes = [IO.File]::ReadAllBytes($path)
    if ($bytes.Length -lt 22 -or [BitConverter]::ToUInt16($bytes, 2) -ne 1) { return $null }
    $count = [BitConverter]::ToUInt16($bytes, 4)
    $best = -1; $bestW = 0
    for ($i = 0; $i -lt $count; $i++) {
        $o = 6 + 16 * $i
        if ($o + 16 -gt $bytes.Length) { break }
        $w = [int]$bytes[$o]; if ($w -eq 0) { $w = 256 }
        if ($w -gt $bestW) { $bestW = $w; $best = $i }
    }
    if ($best -lt 0) { return $null }
    $o = 6 + 16 * $best
    $size = [BitConverter]::ToInt32($bytes, $o + 8); $off = [BitConverter]::ToInt32($bytes, $o + 12)
    if ($size -le 0 -or $off -lt 0 -or ($off + $size) -gt $bytes.Length) { return $null }
    if ($bytes[$off] -eq 0x89 -and $bytes[$off + 1] -eq 0x50) {
        $frame = New-Object byte[] $size
        [Array]::Copy($bytes, $off, $frame, 0, $size)
        $ms = New-Object IO.MemoryStream(, $frame)
        $img = [Drawing.Image]::FromStream($ms)
        $bmp = New-Object Drawing.Bitmap($img)
        $img.Dispose(); $ms.Dispose()
        return $bmp
    }
    $ic = New-Object Drawing.Icon($path, $bestW, $bestW)
    $bmp = $ic.ToBitmap(); $ic.Dispose()
    return $bmp
}

function Save-GameIcon([string]$exe, [string]$key, [string]$gameDir) {
    if (-not (Test-Path -LiteralPath $IconDir)) { New-Item -ItemType Directory -Path $IconDir -Force | Out-Null }
    $out = Join-Path $IconDir ($key + '.png')
    # 1) a real .ico shipped with the game (much sharper than the exe's 32px icon)
    $dirs = @($gameDir); if ($exe) { $dirs += (Split-Path $exe -Parent) }
    foreach ($d in ($dirs | Select-Object -Unique)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter *.ico -File -ErrorAction SilentlyContinue |
                         Where-Object { $_.Name -notmatch $IcoSkip } | Sort-Object Length -Descending)) {
            try {
                $bmp = Read-IcoImage $f.FullName
                if ($bmp) { $bmp.Save($out, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); return $out }
            } catch { }
        }
    }
    # 2) the exe's own icon
    if ($exe) {
        try {
            $ico = [Drawing.Icon]::ExtractAssociatedIcon($exe)
            if ($ico) { $bmp = $ico.ToBitmap(); $bmp.Save($out, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $ico.Dispose(); return $out }
        } catch { }
    }
    return ''
}

function Save-CoverThumb([string]$src, [string]$dest) {
    $img = [Drawing.Image]::FromFile($src)
    try {
        $tw = 280; $th = 400
        $bmp = New-Object Drawing.Bitmap $tw, $th
        $g = [Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'HighQuality'; $g.PixelOffsetMode = 'HighQuality'
        $ta = $tw / $th; $ia = $img.Width / $img.Height
        if ($ia -gt $ta) { $sh = $img.Height; $sw = $sh * $ta; $sx = ($img.Width - $sw) / 2; $sy = 0 }
        else { $sw = $img.Width; $sh = $sw / $ta; $sx = 0; $sy = ($img.Height - $sh) * 0.35 }
        $g.DrawImage($img, (New-Object Drawing.Rectangle 0, 0, $tw, $th), [single]$sx, [single]$sy, [single]$sw, [single]$sh, [Drawing.GraphicsUnit]::Pixel)
        $g.Dispose(); $bmp.Save($dest, [Drawing.Imaging.ImageFormat]::Jpeg); $bmp.Dispose()
    } finally { $img.Dispose() }
}

function Get-Web([string]$url, [string]$out) {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing -TimeoutSec 8 -ErrorAction Stop
        return (Test-Path -LiteralPath $out)
    } catch { if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }; return $false }
}

function Find-SteamAppId([string]$name) {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        $q = [uri]::EscapeDataString($name)
        $r = Invoke-RestMethod -Uri "https://store.steampowered.com/api/storesearch/?term=$q&cc=us&l=en" -TimeoutSec 8
        $n = ($name.ToLower() -replace '[^a-z0-9]', '')
        foreach ($i in @($r.items)) {
            if ((([string]$i.name).ToLower() -replace '[^a-z0-9]', '') -eq $n) { return [string]$i.id }
        }
    } catch { }
    return ''
}

function Find-LocalSteamCover([string]$appId) {
    $root = Get-SteamRoot
    if (-not $root) { return $null }
    $cache = Join-Path $root 'appcache\librarycache'
    if (-not (Test-Path -LiteralPath $cache)) { return $null }
    # Portrait capsule first, then landscape art (Save-CoverThumb crops it to the tile). Newer Steam apps keep
    # their art under a per-asset hash folder and call the portrait "library_capsule".
    $files = @()
    $d = Join-Path $cache $appId
    if (Test-Path -LiteralPath $d) { $files += @(Get-ChildItem -LiteralPath $d -Recurse -File -ErrorAction SilentlyContinue) }
    $files += @(Get-ChildItem -LiteralPath $cache -File -Filter "${appId}_*" -ErrorAction SilentlyContinue)   # old flat layout
    $files = @($files | Where-Object { $_.Extension -match '^\.(jpg|jpeg|png)$' })
    foreach ($want in 'library_600x900', 'library_capsule', 'library_header', 'header', 'library_hero') {
        foreach ($f in $files) {
            $stem = $f.BaseName.ToLower()
            if ($stem.StartsWith("${appId}_")) { $stem = $stem.Substring($appId.Length + 1) }
            if ($stem -eq $want -or ($want -ne 'header' -and $stem.StartsWith($want))) { return $f.FullName }
        }
    }
    return $null
}

function Get-SteamCoverUrls([string]$appId) {
    # Where Steam serves this app's cover, best first. The store API knows the hashed paths newer apps use;
    # the fixed URLs after it still work for older ones.
    $urls = @()
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        $json = '{"ids":[{"appid":' + [int]$appId + '}],"context":{"language":"english","country_code":"US"},"data_request":{"include_assets":true}}'
        $r = Invoke-RestMethod -Uri ('https://api.steampowered.com/IStoreBrowseService/GetItems/v1?input_json=' + [uri]::EscapeDataString($json)) -TimeoutSec 8
        $assets = @($r.response.store_items)[0].assets
        $fmt = [string]$assets.asset_url_format
        foreach ($k in 'library_capsule', 'library_capsule_2x', 'header', 'main_capsule') {
            $name = [string]$assets.$k
            if ($fmt -and $name) { $urls += 'https://shared.cloudflare.steamstatic.com/store_item_assets/' + $fmt.Replace('${FILENAME}', $name) }
        }
    } catch { }
    foreach ($h in 'https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps', 'https://cdn.cloudflare.steamstatic.com/steam/apps', 'https://cdn.akamai.steamstatic.com/steam/apps') {
        $urls += "$h/$appId/library_600x900.jpg"
    }
    $urls += "https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps/$appId/header.jpg"
    return $urls
}

function Get-CoverArt([string]$key, [string]$appId, [string]$name, [bool]$fetch) {
    if (-not (Test-Path -LiteralPath $CoverDir)) { New-Item -ItemType Directory -Path $CoverDir -Force | Out-Null }
    $out = Join-Path $CoverDir ($key + '.jpg')
    if (Test-Path -LiteralPath $out) { return $out }
    if ($appId) {
        $src = Find-LocalSteamCover $appId
        if ($src) { try { Save-CoverThumb $src $out; return $out } catch { } }
    }
    if (-not $fetch) { return '' }
    if (-not $appId) { $appId = Find-SteamAppId $name }
    if ($appId) {
        $tmp = Join-Path $env:TEMP "dlss5deploy_$appId.jpg"
        foreach ($u in @(Get-SteamCoverUrls $appId)) {
            if (Get-Web $u $tmp) {
                try { Save-CoverThumb $tmp $out; return $out }
                catch { }
                finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            }
        }
    }
    return ''
}

# ---------------- classification ----------------
function Get-SuggestedProfile($apis, $bits, [bool]$hasDlss) {
    if (-not $bits) { return '' }
    $dx11or12 = ($apis -contains 'd3d12') -or ($apis -contains 'd3d11')
    $anyDx    = $dx11or12 -or ($apis -contains 'd3d10') -or ($apis -contains 'd3d9')
    if (($apis -contains 'vulkan-1') -and -not $anyDx) {
        # Vulkan: ReShade loads through its Vulkan layer. DLSS5-Feeder is DirectX-only, so this needs native DLSS.
        if ($hasDlss) { return "DX10-12_${bits}bit" } else { return '' }
    }
    if ($dx11or12 -and -not $hasDlss) { return "NoDLSS_DX11-12_${bits}bit" }  # no native DLSS -> DLSS5-Feeder
    # Many DirectX 9 games also name d3d10.dll/dxgi.dll in their exe (optional DX10 code path, e.g. GTA IV): with no
    # d3d11/d3d12 and d3d9 present, treat it as DirectX 9.
    if (-not $dx11or12 -and ($apis -contains 'd3d9')) { return "NoDLSS_DX9_${bits}bit" }
    if ($dx11or12 -or ($apis -contains 'd3d10')) { return "DX10-12_${bits}bit" }
    if ($apis -contains 'd3d9')     { return "NoDLSS_DX9_${bits}bit" }
    if ($apis -contains 'opengl32') { if ($hasDlss) { return "OpenGL_${bits}bit" } else { return "NoDLSS_OpenGL_${bits}bit" } }
    return ''
}

function Get-ProfileCandidates($g) {
    # Profiles that suit a game, best first. A DirectX 11/12 game without native DLSS prefers the DLSS5-Feeder
    # profile and falls back to the plain ReShade profile (ReShade + HDR mods, no DLSS).
    $b = [int]$g.bits
    if (-not $b) { return @() }
    $api = [string]$g.api
    if ($g.vulkan -or $api -like 'Vulkan*') { if ($g.dlss) { return @("DX10-12_${b}bit") } else { return @() } }
    if ($api -match 'DirectX 1[12]') { if ($g.dlss) { return @("DX10-12_${b}bit") } else { return @("NoDLSS_DX11-12_${b}bit", "DX10-12_${b}bit") } }
    if ($api -match 'DirectX 10') { return @("DX10-12_${b}bit") }
    if ($api -match 'DirectX 9') { return @("NoDLSS_DX9_${b}bit", "DX9_${b}bit") }
    if ($api -match 'OpenGL') { if ($g.dlss) { return @("OpenGL_${b}bit") } else { return @("NoDLSS_OpenGL_${b}bit", "OpenGL_${b}bit") } }
    if ($g.profile) { return @([string]$g.profile) }
    return @()
}

function Get-BestProfile($g, $profiles) {
    $c = @(Get-ProfileCandidates $g)
    foreach ($p in $c) { if ($profiles -contains $p) { return $p } }
    if ($c.Count) { return $c[0] }
    return ''
}

function Get-ApiLabel($apis) {
    if (($apis -contains 'd3d9') -and ($apis -contains 'd3d10') -and -not (($apis -contains 'd3d12') -or ($apis -contains 'd3d11'))) { return 'DirectX 9' }
    foreach ($p in @(@('d3d12', 'DirectX 12'), @('d3d11', 'DirectX 11'), @('d3d10', 'DirectX 10'), @('vulkan-1', 'Vulkan'), @('d3d9', 'DirectX 9'), @('opengl32', 'OpenGL'))) {
        if ($apis -contains $p[0]) { return $p[1] }
    }
    return 'Unknown'
}

function Get-OwnFiles([string]$installDir) {
    # Files DLSS 5 Deploy itself added (not originals it replaced) - ignored when detecting native DLSS
    $set = @{}
    $m = Read-Json (Join-Path $installDir $ManifestName)
    if ($m) { foreach ($e in @($m.files)) { if ($e -and -not $e.backedUp) { $set[(Join-Path $installDir $e.path).ToLower()] = $true } } }
    return $set
}

# ---------------- multiplayer / anti-cheat ----------------
# File or folder names that anti-cheat systems leave in a game's folder
$AntiCheatSigs = @(
    @('easyanticheat|^start_protected_game\.exe$|^eac_launcher', 'Easy Anti-Cheat'),
    @('^battleye$|^beservice|^beclient|_be\.exe$', 'BattlEye'),
    @('^eaanticheat', 'EA Javelin Anti-Cheat'),
    @('^gameguard$|^gameguard\.des$|^npggnt', 'nProtect GameGuard'),
    @('^xigncode', 'XIGNCODE3'),
    @('^pbsvc|^punkbuster$|^pbcl\.dll$', 'PunkBuster'),
    @('^equ8', 'EQU8'),
    @('^anticheatexpert$|^ace-base|^sguard', 'Anti-Cheat Expert'),
    @('^mhyprot', 'mhyprot'),
    @('^vgk\.sys$|^vanguard$', 'Riot Vanguard'),
    @('denuvo.?anti.?cheat|^dac\.sys$', 'Denuvo Anti-Cheat'),
    @('^faceit', 'FACEIT'),
    @('^hackshield$|^ahnlab$', 'AhnLab HackShield'),
    @('^nprotect$', 'nProtect'),
    @('^ricochet', 'Ricochet')
)
# Steam store categories that mean online play (local split-screen / LAN-only don't count) and VAC
$OnlineCats = @{ 1 = 'Multi-player'; 20 = 'MMO'; 27 = 'Cross-Platform Multiplayer'; 36 = 'Online PvP'; 38 = 'Online Co-op'; 49 = 'PvP'; 8 = 'Valve Anti-Cheat' }

function Find-AntiCheat([string]$dir) {
    $found = @()
    foreach ($it in @(Get-ChildItem -LiteralPath $dir -Recurse -Depth 3 -ErrorAction SilentlyContinue)) {
        if ($it.Name -eq $BackupName) { continue }
        foreach ($sig in $AntiCheatSigs) {
            if ($it.Name -match $sig[0] -and $found -notcontains $sig[1]) { $found += $sig[1] }
        }
    }
    return $found
}

function Get-SteamCategories([string]$appId) {
    # Steam store categories relevant to ban risk, e.g. 'Online PvP', 'Valve Anti-Cheat'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        $r = Invoke-RestMethod -Uri "https://store.steampowered.com/api/appdetails?appids=$appId&filters=categories" -TimeoutSec 8
        $d = $r.$appId
        if (-not $d -or -not $d.success) { return @() }
        return @($d.data.categories | Where-Object { $OnlineCats.ContainsKey([int]$_.id) } | ForEach-Object { $OnlineCats[[int]$_.id] })
    } catch { return @() }
}

function Get-GameRisk($g) {
    # level: 'high' (anti-cheat), 'caution' (online multiplayer), 'none'
    $reasons = @()
    foreach ($a in @($g.antiCheat | Where-Object { $_ })) { $reasons += "$a files in the game folder" }
    if (@($g.storeCats) -contains 'Valve Anti-Cheat') { $reasons += 'Valve Anti-Cheat (Steam store)' }
    $online = @($g.storeCats | Where-Object { $_ -and $_ -ne 'Valve Anti-Cheat' })
    if ($online.Count) { $reasons += ('online play: ' + ($online -join ', ')) }
    $level = if (@($g.antiCheat | Where-Object { $_ }).Count -or @($g.storeCats) -contains 'Valve Anti-Cheat') { 'high' } elseif ($online.Count) { 'caution' } else { 'none' }
    $overridden = $false
    if ($g.riskOverride -eq 'safe' -and $level -ne 'none') { $overridden = $true; $level = 'none' }
    elseif ($g.riskOverride -eq 'risky' -and $level -eq 'none') { $level = 'caution'; $reasons += 'marked risky by you' }
    return [pscustomobject]@{ level = $level; reasons = $reasons; overridden = $overridden }
}

function Analyze-Game([string]$name, [string]$dir, [string]$source, [string]$appId = '', [switch]$Force) {
    $dir = Format-Dir $dir
    $exe = Find-GameExe $dir $name
    if (-not $exe -and -not $Force) { return $null }
    $key = Get-CacheKey $name $dir
    $apis = @(); $bits = 0; $exePath = ''; $installDir = $dir; $icon = ''; $ev = @(); $inferred = $false
    if ($exe) { $installDir = $exe.DirectoryName }

    $own = Get-OwnFiles $installDir
    $dlAll = @(Get-ChildItem -LiteralPath $dir -Recurse -Depth 8 -Filter 'nvngx_dlss*.dll' -File -ErrorAction SilentlyContinue |
               Where-Object { $_.Name -notlike 'nvngx_dlssnr*' -and -not $own.ContainsKey($_.FullName.ToLower()) -and $_.FullName -notmatch '\\host64\\' })   # host64 = a DLSS5-Feeder helper folder, not the game's own DLSS
    $dl = $dlAll | Where-Object { $_.DirectoryName -ieq $installDir } | Select-Object -First 1
    if (-not $dl) { $dl = $dlAll | Select-Object -First 1 }
    # every folder the game loads DLSS from, other than the exe folder (max 4)
    $dlssDirs = @($dlAll | ForEach-Object { $_.DirectoryName } | Where-Object { $_ -ine $installDir } | Select-Object -Unique | Select-Object -First 4)

    if ($exe) {
        $exePath = $exe.FullName
        $bins = @($exePath)
        $isUnity = Test-Path -LiteralPath (Join-Path $installDir 'UnityPlayer.dll')
        if ($isUnity) { $bins += (Join-Path $installDir 'UnityPlayer.dll') }
        foreach ($b in $bins) {
            $i = Get-PEInfo $b
            if (-not $bits) { $bits = $i.Bits }
            $apis += @($i.Apis)
        }
        $apis = @($apis | Select-Object -Unique)
        if ($apis.Count) { $ev += ('names inside ' + (Split-Path $exePath -Leaf) + ': ' + (($apis | ForEach-Object { "$_.dll" }) -join ', ')) }

        # A Vulkan renderer shipped as its own DLL next to the exe (e.g. triforce_vk.dll, amd_fidelityfx_*_vk.dll) wins over
        # DirectX names found inside the exe - those usually come from DLSS/Streamline/NGX helper code, not from rendering.
        # (Putting ReShade's dxgi.dll in such a game crashes the NVIDIA driver's own internal D3D12 use.)
        $vkDll = Get-ChildItem -LiteralPath $installDir -File -Filter '*_vk.dll' -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $vkDll) { $vkDll = Get-ChildItem -LiteralPath $installDir -File -Filter '*vulkan*.dll' -ErrorAction SilentlyContinue | Where-Object { $_.Name -ine 'vulkan-1.dll' } | Select-Object -First 1 }
        if ($vkDll) {
            $dxDll = Get-ChildItem -LiteralPath $installDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)(_dx1[12]|_d3d1[12]|_dx12|dx12)\.dll$' } | Select-Object -First 1
            if (-not $dxDll) {
                $apis = @('vulkan-1'); $inferred = $true
                $ev += ('Vulkan renderer: ' + $vkDll.Name + ' (DirectX names inside the exe ignored)')
            }
        }

        # Unreal Engine 3 (Outlast, BioShock Infinite, Batman Arkham...) renders with DirectX 9 by default; the exe usually also
        # mentions d3d11 because a DX11 renderer is compiled in, which must not make it a "DirectX 11" game.
        $isUE3 = (Test-Path -LiteralPath (Join-Path $dir 'Engine\Config\BaseEngine.ini')) -or (Test-Path -LiteralPath (Join-Path $installDir 'UE3ShaderCompileWorker.exe')) -or
                 (Test-Path -LiteralPath (Join-Path $dir 'Binaries\UnrealFrontend.exe')) -or (Test-Path -LiteralPath (Join-Path (Split-Path $installDir -Parent) 'UnrealFrontend.exe'))
        $ue3Dx9 = $false
        if ($isUE3 -and -not ($apis -contains 'd3d12') -and -not ($apis -contains 'vulkan-1') -and -not (Test-Path -LiteralPath (Join-Path $dir 'Engine\Plugins'))) {
            $apis = @($apis | Where-Object { $_ -notin 'd3d11', 'd3d10', 'dxgi' }) + 'd3d9' | Select-Object -Unique
            $inferred = $true; $ue3Dx9 = $true; $ev += 'Unreal Engine 3 layout (DirectX 9 by default)'
        }
        $hasDx = ($apis -contains 'd3d12') -or ($apis -contains 'd3d11') -or ($apis -contains 'd3d10') -or $ue3Dx9
        $names = @(Get-ChildItem -LiteralPath $installDir -File -Name -ErrorAction SilentlyContinue)

        if (-not $hasDx) {
            # renderer DLLs named after the API (e.g. Source engine's materialsystem_dx11.dll)
            foreach ($p in @(@('dx12', 'd3d12'), @('d3d12', 'd3d12'), @('dx11', 'd3d11'), @('d3d11', 'd3d11'))) {
                $hit = Get-ChildItem -LiteralPath $dir -Recurse -Depth 4 -File -Filter ('*' + $p[0] + '*.dll') -ErrorAction SilentlyContinue |
                       Where-Object { -not $own.ContainsKey($_.FullName.ToLower()) -and $_.Name -notmatch '^d3dx\d+_\d+\.dll$|^d3dcompiler' } | Select-Object -First 1
                if ($hit) { $apis += $p[1]; $hasDx = $true; $inferred = $true; $ev += ('has ' + $hit.Name + ' (' + $p[1] + ' renderer)'); break }
            }
        }
        if (-not $hasDx -and ($names -contains 'D3D12Core.dll' -or (Test-Path -LiteralPath (Join-Path $installDir 'D3D12\D3D12Core.dll')))) {
            $apis += 'd3d12'; $hasDx = $true; $inferred = $true; $ev += 'ships the DirectX 12 Agility runtime'
        }
        if (-not $hasDx -and ($apis -contains 'dxgi') -and -not ($apis -contains 'd3d9')) {
            $apis += 'd3d11'; $hasDx = $true; $inferred = $true; $ev += 'uses dxgi.dll (DirectX 10+)'
        }
        if (-not $hasDx -and -not ($apis -contains 'vulkan-1') -and ((Test-Path -LiteralPath (Join-Path $dir 'Engine')) -or $exe.Name -match 'Shipping')) {
            $apis += 'd3d12'; $hasDx = $true; $inferred = $true; $ev += 'Engine folder / Shipping exe layout (DirectX 11/12 assumed)'
        }
        if (-not $hasDx -and $isUnity -and -not ($apis -contains 'vulkan-1')) {
            $apis += 'd3d11'; $hasDx = $true; $inferred = $true; $ev += 'Unity player (DirectX 11 by default)'
        }
        if (-not $hasDx -and $dl -and -not ($apis -contains 'vulkan-1')) {
            $apis += 'd3d12'; $hasDx = $true; $inferred = $true; $ev += 'DLSS present (DirectX 11/12 assumed)'
        }

        # Unreal "Shipping" exes usually have no icon - use the launcher exe in the game root for the icon
        $iconExe = $exePath
        if ($exe.Name -match 'Shipping') {
            $rootExe = Get-ChildItem -LiteralPath $dir -Filter *.exe -File -ErrorAction SilentlyContinue |
                       Where-Object { $_.Name -notmatch $StrictSkip -and $_.Length -ge 100KB } |
                       Sort-Object Length -Descending | Select-Object -First 1
            if ($rootExe) { $iconExe = $rootExe.FullName }
        }
        $icon = Save-GameIcon $iconExe $key $dir
    } else {
        $icon = Save-GameIcon '' $key $dir
        $ev += 'no game executable found'
    }
    if ($dl) { $ev += ('native DLSS file: ' + $dl.Name) }
    if ($dlssDirs.Count) { $ev += ('game loads DLSS from: ' + (($dlssDirs | ForEach-Object { Get-RelativePath $installDir $_ }) -join ', ')) }
    $label = Get-ApiLabel $apis
    if ($inferred -and $label -ne 'Unknown') { $label += ' (inferred)' }

    return [pscustomobject]@{
        name = $name; dir = $dir; exe = $exePath; installDir = $installDir
        api = $label; bits = $bits
        dlss = [bool]$dl; dlssPath = $(if ($dl) { $dl.FullName } else { '' })
        profile = (Get-SuggestedProfile $apis $bits ([bool]$dl)); source = $source; icon = $icon
        evidence = ($ev -join '; '); appId = $appId; cover = ''; dlssDirs = $dlssDirs
        antiCheat = @(Find-AntiCheat $dir); storeCats = @(); riskChecked = $true; riskOverride = ''
        vulkan = (($apis -contains 'vulkan-1') -and -not (($apis -contains 'd3d12') -or ($apis -contains 'd3d11') -or ($apis -contains 'd3d10') -or ($apis -contains 'd3d9')))
    }
}

function Invoke-Scan([string[]]$drives, [string[]]$customRoots, [bool]$fetchArt, [scriptblock]$onProgress, [bool]$checkStore = $false) {
    $ScanState.Cancel = $false
    $cands = @(Find-GameCandidates $drives $customRoots $onProgress)
    $res = @(); $i = 0
    foreach ($c in $cands) {
        if ($ScanState.Cancel) { break }
        $i++
        & $onProgress "($i/$($cands.Count))  $($c.Name)"
        try {
            $g = Analyze-Game $c.Name $c.Dir $c.Source ([string]$c.AppId)
            if ($g) {
                $aid = $g.appId
                if (-not $aid -and ($fetchArt -or $checkStore)) { $aid = Find-SteamAppId $g.name }   # Steam store page for non-Steam copies
                if ($fetchArt -or $aid) { & $onProgress "($i/$($cands.Count))  $($c.Name)  - artwork" }
                $g.cover = Get-CoverArt (Get-CacheKey $g.name $g.dir) $aid $g.name $fetchArt
                if ($checkStore -and $aid) {
                    & $onProgress "($i/$($cands.Count))  $($c.Name)  - multiplayer / anti-cheat check"
                    $g.storeCats = @(Get-SteamCategories $aid)
                }
                $res += $g
            }
        } catch { Write-Log "SCAN: skipped $($c.Dir): $($_.Exception.Message)" }
    }
    Write-Log ("SCAN: {0} candidate folders, {1} games with executables{2}" -f $cands.Count, $res.Count, $(if ($ScanState.Cancel) { ' (cancelled)' } else { '' }))
    return $res
}
