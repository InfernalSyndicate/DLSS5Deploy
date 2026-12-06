<#  Import-DLSSRuntime.ps1
    DLSS 5 Deploy ships WITHOUT NVIDIA's runtime DLLs (nvngx_dlssnr.dll / nvngx_dlss.dll),
    which NVIDIA does not allow to be redistributed. This script copies them out of a game
    you already own into this build's payload, so Setup can install them.

    Run it BEFORE Setup-DLSS5Deploy.bat.

      .\Import-DLSSRuntime.ps1 -Scan                 # search your Steam libraries, use the newest signed copies
      .\Import-DLSSRuntime.ps1 -From "D:\Games\Hogwarts Legacy"   # search one game/folder
      .\Import-DLSSRuntime.ps1 -From "C:\path\nvngx_dlssnr.dll"   # one exact DLL
      add -AllowUnsigned to copy a file NVIDIA did not sign (NR will not load; for testing only)

    nvngx_dlssnr.dll -> payload\DX10-12_64bit        (DLSS 5 neural rendering)
    nvngx_dlss.dll   -> payload\_feeder\runtime      (DLSS super resolution, used by the feeder)
#>
[CmdletBinding()]
param(
    [string]$From,
    [switch]$Scan,
    [switch]$AllowUnsigned,
    [string]$PayloadDir
)
$ErrorActionPreference = 'Stop'
if (-not $PayloadDir) { $PayloadDir = Join-Path $PSScriptRoot 'payload' }
if (-not (Test-Path -LiteralPath $PayloadDir)) { Write-Host "No payload folder at $PayloadDir" -ForegroundColor Red; exit 2 }

$wanted = @{
    'nvngx_dlssnr.dll' = (Join-Path $PayloadDir 'DX10-12_64bit\nvngx_dlssnr.dll')
    'nvngx_dlss.dll'   = (Join-Path $PayloadDir '_feeder\runtime\nvngx_dlss.dll')
}

function Get-Ver([string]$p) { try { return [version]((Get-Item -LiteralPath $p).VersionInfo.FileVersion -replace '[^0-9.]','') } catch { return [version]'0.0.0.0' } }
function Is-NvidiaSigned([string]$p) {
    try { $s = Get-AuthenticodeSignature -LiteralPath $p } catch { return $false }
    return ($s.Status -eq 'Valid' -and $s.SignerCertificate -and $s.SignerCertificate.Subject -match 'NVIDIA')
}

# gather candidate roots to search
$roots = @()
if ($From) {
    if (Test-Path -LiteralPath $From -PathType Leaf) { $roots += (Split-Path -Parent $From) }
    elseif (Test-Path -LiteralPath $From) { $roots += $From }
    else { Write-Host "Path not found: $From" -ForegroundColor Red; exit 2 }
}
if ($Scan -or -not $From) {
    # Steam libraries from libraryfolders.vdf
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if (-not $steam) { $steam = 'C:\Program Files (x86)\Steam' }
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        foreach ($m in [regex]::Matches((Get-Content -Raw $vdf), '"path"\s*"([^"]+)"')) {
            # string concat, not Join-Path: Join-Path throws for a library on a drive that is not connected
            $c = ($m.Groups[1].Value -replace '\\\\','\').TrimEnd('\') + '\steamapps\common'
            if (Test-Path -LiteralPath $c) { $roots += $c }
        }
    }
    $roots += "$steam\steamapps\common"
}
$roots = $roots | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique
if (-not $roots) { Write-Host "Nothing to search. Use -From <game folder or dll> or -Scan." -ForegroundColor Red; exit 2 }

Write-Host "Searching $($roots.Count) location(s)..." -ForegroundColor Cyan
$done = 0
foreach ($name in $wanted.Keys) {
    $hits = @()
    foreach ($r in $roots) { $hits += Get-ChildItem -LiteralPath $r -Recurse -File -Filter $name -ErrorAction SilentlyContinue }
    # prefer signed, then newest version
    $pick = $hits |
        Select-Object FullName, @{n='signed';e={Is-NvidiaSigned $_.FullName}}, @{n='ver';e={Get-Ver $_.FullName}} |
        Sort-Object signed, ver -Descending |
        Where-Object { $AllowUnsigned -or $_.signed } |
        Select-Object -First 1
    if (-not $pick) {
        Write-Host "  $name : none found$(if(-not $AllowUnsigned){' that is signed by NVIDIA'})." -ForegroundColor Yellow
        continue
    }
    $dst = $wanted[$name]
    New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
    Copy-Item -LiteralPath $pick.FullName -Destination $dst -Force
    $tag = if ($pick.signed) { 'signed' } else { 'UNSIGNED' }
    Write-Host "  $name : imported v$($pick.ver) ($tag)" -ForegroundColor Green
    Write-Host "            from $($pick.FullName)" -ForegroundColor DarkGray
    $done++
}
Write-Host ""
if ($done -eq $wanted.Count) {
    Write-Host "Done." -ForegroundColor Green
} elseif ($done -gt 0) {
    Write-Host "Imported $done of $($wanted.Count). The missing one comes from a DLSS game; try -From on a game that has it." -ForegroundColor Yellow
} else {
    Write-Host "Nothing imported. Point -From at a game folder that contains nvngx_dlssnr.dll (a DLSS 5 title) and nvngx_dlss.dll." -ForegroundColor Red
    exit 1
}
