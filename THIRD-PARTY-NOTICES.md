# Third-party notices

DLSS 5 Deploy bundles the following third-party components. Each is the property of
its authors and is distributed under its own license. DLSS 5 Deploy's own code is MIT
(see LICENSE). **NVIDIA's runtimes (`nvngx_dlssnr.dll`, `nvngx_dlss.dll`) are NOT
included** — you import them from a game you own (see the README).

| Component | Role | License |
|---|---|---|
| **ReShade** (crosire) | Post-processing injector (`dxgi.dll`, shaders) | ReShade license — free redistribution |
| **RenoDX** (clshortfuse) | DLSS 5 neural-rendering add-ons | MIT |
| **DLSS5-Feeder** (Jean-Laurent Rouzies) | DLSS into non-DLSS / 32-bit games | MIT — `payload/_feeder/licenses/DLSS5-Feeder-LICENSE.txt` |
| **VORT** motion shaders | Motion-vector provider | see `payload/_feeder/licenses/VORT-LICENSE.txt` |
| **LumeniteFX** | Motion-vector provider | see `payload/_feeder/reshade-shaders/Licenses/LumeniteFX-LICENSE.md` |
| **dgVoodoo2** (Dege) | DirectX 9 → DX11 wrapper (`D3D9.dll`) | Freeware (dgVoodoo2 license) |

Bundled license texts live under `payload/_feeder/licenses/` and
`payload/_feeder/reshade-shaders/Licenses/`. If you redistribute this project, keep
those files in place.

NVIDIA, DLSS and RTX are trademarks of NVIDIA Corporation. DLSS 5 Deploy is not
affiliated with or endorsed by NVIDIA.
