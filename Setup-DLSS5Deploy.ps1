# DLSS 5 Deploy setup: installs or updates the app in C:\Program Files (x86)\DLSS 5 Deploy,
# imports your payload on first install, adds shortcuts and registers it in Windows "Installed apps".
#
#   -Source           folder to import the first payload profile from (default: Downloads\Reshade Deploy)
#   -ReimportPayload  copy -Source over the DX10-12_64bit profile again, even if it already has files
param(
    [string]$Source = (Join-Path $env:USERPROFILE 'Downloads\Reshade Deploy'),
    [switch]$ReimportPayload
)
$Here = $PSScriptRoot

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $extra = if ($ReimportPayload) { ' -ReimportPayload' } else { '' }
    Start-Process powershell -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Source `"$Source`"$extra"
    exit
}
$ErrorActionPreference = 'Stop'
try {
    $version     = '1.5.9'
    $dest        = Join-Path ${env:ProgramFiles(x86)} 'DLSS 5 Deploy'
    $profileName = 'DX10-12_64bit'
    $isUpdate    = Test-Path -LiteralPath (Join-Path $dest 'DLSS5Deploy.ps1')

    # ---- app files ----
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    foreach ($f in 'DLSS5Deploy.ps1', 'Core.ps1', 'Scanner.ps1', 'Mods.ps1', 'Worker.ps1', 'Uninstall-DLSS5Deploy.ps1', 'app.ico', 'app.png') {
        Copy-Item -LiteralPath (Join-Path $Here $f) -Destination $dest -Force
    }
    New-Item -ItemType Directory -Path (Join-Path $dest 'templates') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $Here 'templates\Uninstall-RenoDX.ps1') -Destination (Join-Path $dest 'templates') -Force
    # leftovers from earlier builds
    foreach ($f in 'DLSS5Deploy.exe', 'Uninstall-DLSS5Deploy.exe') {
        $p = Join-Path $dest $f; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }

    # ---- payload ----
    # A "payload" folder bundled next to this script wins; otherwise -Source is imported into DX10-12_64bit.
    # A profile that already has files is never overwritten unless -ReimportPayload is given.
    New-Item -ItemType Directory -Path (Join-Path $dest 'payload\_common') -Force | Out-Null
    $bundled = Join-Path $Here 'payload'
    if (Test-Path -LiteralPath $bundled) {
        foreach ($pd in (Get-ChildItem -LiteralPath $bundled -Directory)) {
            $target = Join-Path $dest "payload\$($pd.Name)"
            if ($pd.Name -like '_*') {
                # helper folders (_addons library, _vulkan ReShade DLLs) are merged: missing files are added, existing ones kept
                New-Item -ItemType Directory -Path $target -Force | Out-Null
                $added = 0
                foreach ($f in (Get-ChildItem -LiteralPath $pd.FullName -File -Recurse)) {
                    $t = Join-Path $target $f.FullName.Substring($pd.FullName.Length).TrimStart('\')
                    if ($ReimportPayload -or -not (Test-Path -LiteralPath $t)) {
                        New-Item -ItemType Directory -Path (Split-Path $t -Parent) -Force | Out-Null
                        Copy-Item -LiteralPath $f.FullName -Destination $t -Force; $added++
                    }
                }
                Write-Host "$($pd.Name): $added file(s) added"
                continue
            }
            $has = [bool](Get-ChildItem -LiteralPath $target -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($has -and -not $ReimportPayload) { Write-Host "Kept your existing profile $($pd.Name) (use -ReimportPayload to replace it)"; continue }
            New-Item -ItemType Directory -Path $target -Force | Out-Null
            foreach ($item in (Get-ChildItem -LiteralPath $pd.FullName)) {
                Copy-Item -LiteralPath $item.FullName -Destination $target -Recurse -Force
            }
            Write-Host "Installed bundled profile $($pd.Name)"
        }
    } else {
        if (-not (Test-Path -LiteralPath (Join-Path $dest 'payload\_feeder'))) {
            Write-Host ''
            Write-Host 'WARNING: this setup has no payload folder next to it (you extracted the app-only zip).' -ForegroundColor Red
            Write-Host 'The 32-bit / DLSS5-Feeder profiles need the bundled files. Extract DLSS5Deploy-Setup-with-payload-*.zip and run Setup again.' -ForegroundColor Red
            Write-Host ''
        }
        $prof = Join-Path $dest "payload\$profileName"
        New-Item -ItemType Directory -Path $prof -Force | Out-Null
        $profHasFiles = [bool](Get-ChildItem -LiteralPath $prof -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($ReimportPayload -or -not $profHasFiles) {
            if (Test-Path -LiteralPath $Source) {
                $srcRoot = (Resolve-Path -LiteralPath $Source).ProviderPath.TrimEnd('\')
                $n = 0
                Get-ChildItem -LiteralPath $srcRoot -Recurse -File | Where-Object {
                    $isRoot = ($_.DirectoryName.TrimEnd('\') -eq $srcRoot)
                    $_.Name -ne 'ReShade.log' -and
                    -not ($_.Name -eq 'ReShadePreset.ini' -and $_.Length -eq 0) -and
                    -not ($isRoot -and $_.Extension -in '.jpg', '.jpeg', '.png', '.ico', '.bmp')
                } | ForEach-Object {
                    $t = Join-Path $prof ($_.FullName.Substring($srcRoot.Length).TrimStart('\'))
                    New-Item -ItemType Directory -Path (Split-Path $t -Parent) -Force | Out-Null
                    Copy-Item -LiteralPath $_.FullName -Destination $t -Force
                    $n++
                }
                Write-Host "Imported $n payload file(s) into profile $profileName"
            } else {
                Write-Host "Payload source not found ($Source) - add your files to $prof later." -ForegroundColor Yellow
            }
        } else {
            Write-Host "Kept your existing payload profiles (run with -ReimportPayload to re-import from $Source)."
        }
    }

    @"
PAYLOAD LAYOUT
Each folder here (except _common and _addons) is a PROFILE shown in the DLSS 5 Deploy dropdown.
Files in _common are added to every profile first; profile files override them.
_addons is the add-on library: game-specific add-ons you tick per game in the app.
Use the app's 'Update components' button to swap add-ons or replace nvngx_dlssnr.dll.
Empty profile folders are ignored.

Suggested profiles (create the folder and drop the matching files in):
  DX10-12_64bit   dxgi.dll (ReShade 64-bit), renodx-*.addon64, nvngx_dlssnr.dll, ReShade.ini, reshade-shaders
  DX10-12_32bit   dxgi.dll (ReShade 32-bit), renodx-*.addon32, ReShade.ini, reshade-shaders
  DX9_32bit       d3d9.dll (ReShade 32-bit; rename ReShade32.dll), ReShade.ini, reshade-shaders
  DX9_64bit       d3d9.dll (ReShade 64-bit; rename ReShade64.dll), ReShade.ini, reshade-shaders
  OpenGL_64bit    opengl32.dll (ReShade 64-bit; rename ReShade64.dll), ReShade.ini, reshade-shaders
  NoDLSS_DX11-12_64bit   (games with NO native DLSS - uses DLSS5-Feeder; the app suggests this automatically)
      dxgi.dll (ReShade 6.8+ WITH add-on support), ReShade.ini,
      dlss5-feed.addon64, renodx-dlss5.addon64, nvngx_dlssnr.dll, nvngx_dlss.dll,
      reshade-shaders\Shaders\DLSS5_Feed.fx,
      iMMERSE LaunchPad: reshade-shaders\Shaders\MartysMods_LAUNCHPAD.fx, reshade-shaders\Shaders\MartysMods\*, bluenoise texture
      (keep the same folder layout as the DLSS5-Feeder README shows)
  NoDLSS_DX11-12_32bit   32-bit games (beta): 32-bit ReShade dxgi.dll, dlss5-feed.addon32, the same shader files,
      plus the host64\ folder (dlss5-feed-host64.exe, a 64-bit dxgi.dll and the 64-bit DLSS 5 / NGX files)
  NoDLSS_DX9_32bit / NoDLSS_DX9_64bit   DirectX 9 games (beta): the matching NoDLSS_DX11-12 files plus dgVoodoo2's D3D9.dll + dgVoodoo.conf (DX9 -> DX11).
      Needs payload\_feeder\dgvoodoo\x86\D3D9.dll and x64\D3D9.dll - use Update components > Update dgVoodoo2 to download them.
Vulkan: ReShade uses a global layer, not a dropped DLL - it can't be deployed by copying files.
"@ | Set-Content -LiteralPath (Join-Path $dest 'payload\README.txt') -Encoding UTF8

    # ---- NVIDIA's DLSS DLLs are not shipped: copy them from a game the user owns ----
    $needNr   = -not (Test-Path -LiteralPath (Join-Path $dest 'payload\DX10-12_64bit\nvngx_dlssnr.dll'))
    $needDlss = -not (Test-Path -LiteralPath (Join-Path $dest 'payload\_feeder\runtime\nvngx_dlss.dll'))
    $importer = Join-Path $Here 'Import-DLSSRuntime.ps1'
    if (($needNr -or $needDlss) -and (Test-Path -LiteralPath $importer)) {
        Write-Host ''
        Write-Host "Looking in your Steam libraries for NVIDIA's DLSS files (they are not included in this package)..." -ForegroundColor Cyan
        # a child process: the importer ends with 'exit', which must not end Setup
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $importer -Scan -PayloadDir (Join-Path $dest 'payload')
    }
    $needNr   = -not (Test-Path -LiteralPath (Join-Path $dest 'payload\DX10-12_64bit\nvngx_dlssnr.dll'))
    $needDlss = -not (Test-Path -LiteralPath (Join-Path $dest 'payload\_feeder\runtime\nvngx_dlss.dll'))
    if ($needNr -or $needDlss) {
        Write-Host ''
        Write-Host 'NVIDIA DLSS files are still missing:' -ForegroundColor Yellow
        if ($needNr)   { Write-Host '  nvngx_dlssnr.dll (DLSS 5) - nothing can be installed into games without it' -ForegroundColor Yellow }
        if ($needDlss) { Write-Host '  nvngx_dlss.dll - the NoDLSS (DLSS5-Feeder) profiles will not be created without it' -ForegroundColor Yellow }
        Write-Host 'Install a game that ships DLSS 5 (War Thunder is free), then run from this folder:' -ForegroundColor Yellow
        Write-Host "  powershell -ExecutionPolicy Bypass -File Import-DLSSRuntime.ps1 -Scan -PayloadDir `"$dest\payload`"" -ForegroundColor Yellow
        Write-Host '  (or -From "D:\path\to\the game" instead of -Scan)' -ForegroundColor Yellow
    }

    # ---- shortcuts ----
    $ws = New-Object -ComObject WScript.Shell
    foreach ($dir in @([Environment]::GetFolderPath('CommonDesktopDirectory'), [Environment]::GetFolderPath('CommonPrograms'))) {
        $lnk = Join-Path $dir 'DLSS 5 Deploy.lnk'
        $sc = $ws.CreateShortcut($lnk)
        # conhost --headless runs PowerShell with no console window (and bypasses Windows Terminal)
        $sc.TargetPath = "$env:SystemRoot\System32\conhost.exe"
        $sc.Arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$dest\DLSS5Deploy.ps1`""
        $sc.WorkingDirectory = $dest
        $sc.IconLocation = "$dest\app.ico"
        $sc.Description = 'DLSS 5 Deploy'
        $sc.Save()
        # mark the shortcut "Run as administrator"
        $bytes = [IO.File]::ReadAllBytes($lnk); $bytes[0x15] = $bytes[0x15] -bor 0x20
        [IO.File]::WriteAllBytes($lnk, $bytes)
    }

    # ---- Windows "Installed apps" entry ----
    $sizeKB = [int]((Get-ChildItem -LiteralPath $dest -Recurse -File | Measure-Object Length -Sum).Sum / 1KB)
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\DLSS 5 Deploy'
    New-Item -Path $key -Force | Out-Null
    $vals = @{
        DisplayName     = 'DLSS 5 Deploy'
        DisplayVersion  = $version
        Publisher       = 'Josh'
        InstallLocation = $dest
        InstallDate     = (Get-Date).ToString('yyyyMMdd')
        DisplayIcon     = "$dest\app.ico"
        UninstallString = "`"$env:SystemRoot\System32\conhost.exe`" --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$dest\Uninstall-DLSS5Deploy.ps1`""
    }
    foreach ($k in $vals.Keys) { New-ItemProperty -Path $key -Name $k -Value $vals[$k] -PropertyType String -Force | Out-Null }
    foreach ($k in 'NoModify', 'NoRepair') { New-ItemProperty -Path $key -Name $k -Value 1 -PropertyType DWord -Force | Out-Null }
    New-ItemProperty -Path $key -Name EstimatedSize -Value $sizeKB -PropertyType DWord -Force | Out-Null

    # ---- antivirus note ----
    Write-Host ''
    Write-Host 'If your antivirus (Windows Security, Malwarebytes, ...) flags anything, add this folder to its exclusions yourself:' -ForegroundColor Cyan
    Write-Host "  $dest"
    Write-Host ''
    Write-Host $(if ($isUpdate) { "Updated DLSS 5 Deploy to $version in $dest" } else { "Installed DLSS 5 Deploy $version to $dest" }) -ForegroundColor Green
    Write-Host 'Shortcut on the desktop and Start menu; listed in Settings > Apps > Installed apps.'
} catch {
    Write-Host "SETUP FAILED: $($_.Exception.Message)" -ForegroundColor Red
}
Read-Host 'Press Enter to close'
