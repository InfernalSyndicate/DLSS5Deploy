# DLSS 5 Deploy (Windows)

Install **ReShade + RenoDX DLSS 5 neural rendering** into your PC games with a few
clicks: scan your library, pick a game, and DLSS 5 Deploy sets up the right profile,
backs up anything it replaces, and (for Steam) sets the launch option for you. It can
also inject DLSS 5 into games that **don't** have DLSS, including 32-bit titles, via the
bundled DLSS5-Feeder.

> **This build ships no NVIDIA DLLs.** NVIDIA doesn't allow redistributing
> `nvngx_dlssnr.dll` / `nvngx_dlss.dll`, so you supply them yourself from a game you own,
> at your own risk. Everything else (ReShade, RenoDX, the feeder, dgVoodoo2) is bundled.

## Games that ship DLSS 5

You need one game that ships NVIDIA's DLSS 5 files. As of December 2026 there are four on PC:

| Game | Price | Notes |
|---|---|---|
| **War Thunder** | **Free to play** | The no-cost way to get the DLL. Added in the "Eagle's Shadow" update. |
| **Hogwarts Legacy** | Paid | Official DLSS 5 since November 5, 2026. |
| **Where Winds Meet** | see store | DLSS 5 since November 23, 2026. |
| **NBA 2K27** | Paid | The first DLSS 5 game. Its early builds shipped an older DLL that newer drivers may refuse. |

> **Don't own any of them? Install War Thunder — it's free.** You only need its files, not to
> play it: let it finish downloading, then run the import step below. Do not install DLSS 5
> Deploy *into* War Thunder or other online games (see the anti-cheat notes in `README.txt`).

## Install (three steps)

1. **Whitelist in Windows Defender first.** Defender flags ReShade/DLSS injectors and can
   quarantine the app or block its game scan. Right-click `Add-DefenderExclusion.ps1` →
   *Run with PowerShell* (approve the admin prompt). It adds folder exclusions for this
   folder and the install folder only — it does not disable Defender. (Manual steps are in
   `README.txt`.)
2. **Import the NVIDIA runtime** from a game you own:
   ```powershell
   powershell -ExecutionPolicy Bypass -File Import-DLSSRuntime.ps1 -Scan
   ```
   This searches your Steam libraries for an NVIDIA-signed `nvngx_dlssnr.dll` (from one
   of the games above) and `nvngx_dlss.dll`, and copies them into `payload\`.
   Point it at one game with `-From "D:\...\Hogwarts Legacy"`.
3. **Run `Setup-DLSS5Deploy.bat`** (asks for admin). Installs to
   `C:\Program Files (x86)\DLSS 5 Deploy` and adds it to Settings → Apps.

See **README.txt** for the full guide (anti-cheat notes, components, RenoDX mods).

## Features

- Scans Steam / Epic / GOG, detects API and bitness, flags anti-cheat / ban risk
- RenoDX DLSS 5 neural-rendering profiles for DirectX 10–12 games
- **DLSS5-Feeder**: DLSS 5 for games without native DLSS, incl. 32-bit (via a 64-bit helper)
- DirectX 9 support via dgVoodoo2; Vulkan via ReShade's Vulkan layer
- RenoDX HDR mod matching from the RenoDX wiki; one-click component updates
- Backs up existing ReShade setups and restores them on uninstall

## Requirements

- Windows, an NVIDIA RTX GPU, and an NVIDIA-signed `nvngx_dlssnr.dll` from a game you own
- PowerShell 5+ (built into Windows)

## Credits & licenses

Built on [ReShade](https://reshade.me), [RenoDX](https://github.com/clshortfuse/renodx),
DLSS5-Feeder, and [dgVoodoo2](https://dege.freeweb.hu). See
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). DLSS 5 Deploy's own code is [MIT](LICENSE).

NVIDIA, DLSS and RTX are trademarks of NVIDIA Corporation; this project is not affiliated
with or endorsed by NVIDIA.
