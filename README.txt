DLSS 5 Deploy 1.5.8 - Windows
=============================

This build does NOT include NVIDIA's runtime DLLs (nvngx_dlssnr.dll, nvngx_dlss.dll).
NVIDIA does not allow redistributing them, so you supply them yourself from a game you
own, at your own risk. Everything else (ReShade, RenoDX add-ons, the DLSS5-Feeder, dgVoodoo2)
is bundled.

INSTALL (three steps)

  1. Whitelist in Windows Defender  (do this FIRST)
     Defender flags ReShade/DLSS injectors and can quarantine the app or block its game scan.
     Easiest: right-click Add-DefenderExclusion.ps1 > "Run with PowerShell" (approve the admin
     prompt). It adds a folder exclusion for this folder and the install folder only - it does
     not disable Defender.
     Manual alternative: Windows Security > Virus & threat protection > Manage settings >
     Exclusions > Add or remove exclusions > Add an exclusion > Folder, and add BOTH:
        this extracted folder
        C:\Program Files (x86)\DLSS 5 Deploy
     If the scan still finds nothing, also allow the app under Ransomware protection >
     Controlled folder access (or turn it off while scanning).

  2. Import the NVIDIA runtime from a game you own
     In this folder, right-click Import-DLSSRuntime.ps1 > "Run with PowerShell", or run:
        powershell -ExecutionPolicy Bypass -File Import-DLSSRuntime.ps1 -Scan
     That searches your Steam libraries and copies the newest NVIDIA-signed
     nvngx_dlssnr.dll (a DLSS 5 game, e.g. Hogwarts Legacy) and nvngx_dlss.dll into payload\.
     Or point it at one game:  -From "D:\SteamLibrary\steamapps\common\Hogwarts Legacy"

  3. Install
     Double-click Setup-DLSS5Deploy.bat (asks for admin). Installs to
     C:\Program Files (x86)\DLSS 5 Deploy with the bundled payload, and adds it to
     Settings > Apps. Use the app's "Update components" button later to swap add-ons or
     replace nvngx_dlssnr.dll.

NOTES

  Multiplayer / anti-cheat: games with anti-cheat files (Easy Anti-Cheat, BattlEye,
  EA Javelin, ...) or online multiplayer / VAC on their Steam store page get a red "!"
  badge and their own "ban risk" section, and installing asks you to confirm.
  "Mark as safe" overrides it for games you only play offline. Single-player / offline
  games only - anti-cheat may flag ReShade.

  Existing ReShade setups in a game folder (other .addon files, ReShade DLLs,
  ReShadePreset.ini, a reshade-shaders folder) are moved into the game's .renodx-backup
  folder on install and put back on uninstall.

  Vulkan games (e.g. No Man's Sky): ReShade loads through its Vulkan layer, installed
  once for the PC the same way ReShade's own installer does it.

  Update components (button in the app): swap RenoDX add-ons in profiles, keep a library
  of game-specific add-ons, replace nvngx_dlssnr.dll everywhere at once, refresh the RenoDX
  mod list and download the latest ReShade - then push the changes to all installed games.

  RenoDX mods: scans match games against the RenoDX wiki
  (github.com/clshortfuse/renodx/wiki/Mods). A matched mod with a direct download is ticked
  under "Extra add-ons" and downloaded when you install. Mods only on Nexus / Discord / other
  sites show "Manual intervention needed" with the link.

  The bundled payload is only copied on first install - profiles you have edited are kept on
  updates unless you use -ReimportPayload. Profiles live in the "payload" folder
  (button "Profiles folder" in the app); payload\README.txt lists what each profile needs.
