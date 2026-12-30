# scopebuddy-confs

Config snippets for [ScopeBuddy](https://github.com/OpenGamingCollective/scopebuddy) (`scb`) that set up OptiScaler, FSR 4 and frame generation under Proton. Aimed at AMD RDNA3 on Linux.

## Install

```sh
./setup.sh
```

- Copies `*.conf` to `~/.config/scopebuddy/` and `lib/*.sh` and `lib/*.py` to `~/.config/scopebuddy/lib/`.
- A changed existing conf is backed up as `<name>.conf.bak`.
- Moves old per-tool download folders into `~/.local/share/scopebuddy-dlls/` (`$SCB_DLLS`).
- Everything else downloads on first launch.

## How to use

Steam launch options stay:

```
scb -- %command%
```

`scb.conf` is sourced for every game. If `~/.config/scopebuddy/common.conf` exists, `scb.conf` sources it too (after the plugin reset, before its own settings). It is yours: not in this repo, so `setup.sh` never creates, overwrites, backs up or removes it. Put settings for every game there, for example `source "$SCB_CONFIGDIR/fsr-multi.conf"` or `export MANGOHUD_CONFIG=...`. The other confs are opt-in per game. Create `~/.config/scopebuddy/AppID/<appid>.conf`, put settings above the `source` line, then source the conf:

```sh
export PROTON_USE_OPTISCALER=nightly
FSR4_DLL_TARGET=rx7000
source "$SCB_CONFIGDIR/fsr-multi.conf"
```

Commenting out a `source` line removes what that conf installed. `lib/optiscaler-reset.sh` clears it at the start of each launch.

## `opti_config`

Defined in `scb.conf`. It is a shell function that adds OptiScaler settings to `PROTON_OPTISCALER_CONFIG`, which Proton-CachyOS turns into `OptiScaler.ini` values.

```sh
opti_config Section.Key=value [Section.Key=value ...]
```

Example, in a game's AppID conf:

```sh
opti_config FSR.UpscalerIndex=0 FSR.Fsr4GpuSupport=2
```

- Entries are joined with `;`. You can call it as many times as you like.
- For the same key, the later value wins.
- Each argument must look like `Section.Key=value`. The value can't contain `;` or `=`. Anything else is skipped with a warning on stderr.
- It exports `PROTON_OPTISCALER_CONFIG`.
- It only does something when Proton's OptiScaler is on (`PROTON_USE_OPTISCALER=1` or `nightly`).

## Non-Steam launchers (XIVLauncher, Heroic, ...)

Games started through `umu-run` work too, with three differences from Steam:

- `SCB_APPID`: there is no Steam AppID, so set one by hand (e.g. `export SCB_APPID=39210` for FFXIV) above the
  `source ...conf` line. It names the per-game logs and the saved OptiScaler menu settings.
- The prefix: umu gives wine `WINEPREFIX` but not `STEAM_COMPAT_DATA_PATH`. `lib/common.sh` sets
  `STEAM_COMPAT_DATA_PATH` from `WINEPREFIX` when it is empty (umu keeps a `pfx -> .` symlink in the prefix; a
  `WINEPREFIX` that ends in `/pfx` maps to its parent). On the very first launch the symlink does not exist yet,
  so the components skip ("no Proton prefix") and work from the second launch on.
- `PROTON_USE_OPTISCALER=1` only does something with Proton-CachyOS: point umu at it with
  `PROTONPATH=/path/to/proton-cachyos` (or its name).

## Confs

| Conf | What it does | Needs |
|---|---|---|
| `scb.conf` | Global defaults: defines `opti_config`, runs the plugin reset, sets MangoHud, auto resolution/HDR/VRR, gamescope `--fullscreen --mangoapp`. Sources `lib/optipatcher.sh` when OptiScaler is on. | Always sourced by ScopeBuddy |
| `noscope.conf` | Wayland (`PROTON_ENABLE_WAYLAND=1`) plus `scb.conf`. | — |
| `fsr4.conf` | Enables the Proton FSR 4 upgrade (`PROTON_UPSCALER_UPGRADE` on Wineland 20261117+, `PROTON_FSR4_UPGRADE` on GE/EM). On Wineland, export `WINE_FSR4_LITE=1` above the source line for the FSR 4 Lite model. Forces OptiScaler onto the INT8 FSR 4 model (`Fsr4GpuSupport=2`), since RDNA3 is otherwise detected as unsupported (that part only matters with OptiScaler on; the Proton FSR 4 upgrade works without it). | Nothing |
| `fsrsdk.conf` | Copies AMD's official FSR 4 DLLs (FidelityFX-SDK `signedbin`, now 4.1.2) into the prefix's OptiScaler folder. Downloaded and kept up to date automatically; pin a version with `FSR4SDK_REF`. With `FSR4SDK_INJECTOR=1` it also runs [FSR4 Injector](https://github.com/Rayekkk/FSR4Injector) mode: AMD's FSR 4.1.2 runtime plus an open-source amdxc64 stand-in go into the prefix's system32 (no OptiScaler, nothing in the game folder; fetching AMD's DLL means accepting AMD's EULA), so games with FSR 3.1+ get real FSR 4 on GPUs Wine can't identify. | `PROTON_USE_OPTISCALER=nightly`. Not needed with `venom.conf` / `opennr.conf`. |
| `anr.conf` | ANR FG (Apex Neural Rendering frame generation) as a custom FG provider for Proton's OptiScaler. Downloads the newest `FG-*` addon release (SHA256-checked), copies it into the prefix's `OptiScaler/custom/`, sets FGInput/FGNvngxReplacement through `PROTON_OPTISCALER_CONFIG`. Pin with `ANR_TAG`. | `PROTON_USE_OPTISCALER=nightly` with an OptiScaler that supports `FGNvngxReplacement`; turn on DLSS FG in game. |
| `xefg.conf` | dlssg-to-xefg (Intel XeSS Frame Generation in place of DLSS-G) as a custom FG provider for Proton's OptiScaler. Downloads the newest release (SHA256-checked), copies its `custom/` folder into the prefix's `OptiScaler/custom/`, sets FGInput/FGNvngxReplacement through `PROTON_OPTISCALER_CONFIG`. Pin with `XEFG_TAG`; `libxess_fg.dll` via `XEFG_XESS_FG` or the game's own. | `PROTON_USE_OPTISCALER=nightly` with an OptiScaler that supports `FGNvngxReplacement`; turn on DLSS FG in game. |
| `noexcuse.conf` | [NoExcuse-FG](https://github.com/versodv/noexcuse-fg) by versodv (AMD's FSR 4.0.2 ML frame generation, 2x-6x or adaptive) as a custom FG provider for Proton's OptiScaler. Downloads the author's unmodified plugin zip from the official release (SHA256-checked, pinned to v1.7.1, change with `NOEXCUSE_TAG`) and AMD's FSR 4.0.2 DLL from the FidelityFX SDK into the prefix's `OptiScaler/custom/`. `NOEXCUSE_INPUT=dlssg` (default) or `fsrfg` picks which of the game's FG options it replaces. `NOEXCUSE_MODE=quality` (FP8, default), `balanced` or `speed` (INT8) trades image for speed; INT8 needs `lib/noexcuse-shaders.sh` run once and then also shows up as its own provider, `NoExcuse-FG INT8`. `NOEXCUSE_STANDALONE=1` only sets the mode, for programs that load the DLL without OptiScaler. `fsr-multi.conf` and `venom.conf` install it too (`FSRMULTI_NOEXCUSE=0` skips it); there, select it with `FSRMULTI_FG=noexcuse`. All rights reserved by its author, personal non-commercial use only ([license](https://github.com/versodv/noexcuse-fg/blob/main/LICENSE)). The OptiScaler route is untested in a game. | `PROTON_USE_OPTISCALER=nightly`, AMD RDNA3 or RDNA4, a D3D12 single-player game with DLSS FG or FSR 3.1+ FG. |
| `opensr.conf` | OpenSR (DLSS Super Resolution on AMD) as an OptiScaler ASI plugin on Proton's OptiScaler (not the OpenNR fork of `opennr.conf`). Downloads the release zip (SHA256 from GitHub's digest), copies the `.asi` into the prefix's `umu/plugins` and its data folder next to OptiScaler's dll, sets `Plugins.*` and `Upscalers.Dx12Upscaler=OpenSR`. Needs your own `nvngx_dlss.dll` (`OPENSR_NVNGX_DLSS`). From [OpenNeuralRendering/OpenSR](https://github.com/OpenNeuralRendering/OpenSR) (`OpenSR-asi` zip). Experimental, untested. | `PROTON_USE_OPTISCALER=nightly` (plugin API), AMD RDNA4 (RDNA3 experimental), D3D12 game. |
| `openrr.conf` | OpenRR (DLSS Ray Reconstruction on AMD) as an OptiScaler ASI plugin, independent of `opensr.conf`. Same install as above; nothing to select (OptiScaler hands RR to it). Needs your own `nvngx_dlssd.dll` (`OPENRR_NVNGX_DLSSD`). The package carries the RDNA3 kernels (`shaders-gfx11`). Experimental, untested. | `PROTON_USE_OPTISCALER=nightly`, AMD RDNA4 (RDNA3 experimental), a DLSS RR game. |
| `openfg.conf` | OpenFG (DLSS Frame Generation on AMD) as an OptiScaler ASI plugin, from [OpenNeuralRendering/OpenFG](https://github.com/OpenNeuralRendering/OpenFG) (`OpenFG-asi` zip). Same install as above; installed, not selected (pick it in OptiScaler's FG settings). Uses the game's own `nvngx_dlssg.dll` (310.x). Experimental, untested. | `PROTON_USE_OPTISCALER=nightly`, AMD RDNA4 (RDNA3 experimental), a D3D12 game with DLSS FG. |
| `fsr-multi.conf` | Installs extra upscalers as OptiScaler "custom" entries. `cyboman-*` are faster FSR 4.1.1/4.1.2 builds, exact or lossy. `dittosr` is DittoSR (DX12 and Vulkan). `hlx-fsr4` is HelixSR's FSR 4 DLL. `hlx-dlss` is HelixSR's DLSS network and `hlx-dlss-k` its Preset K (DLSS 4 K) network, each once built. HelixSR frame generation (`HelixSR-FG`, 2x-6x) is installed too (`FSRMULTI_HX_FG=0` skips it), and so is NoExcuse-FG (`FSRMULTI_NOEXCUSE=0` skips it). Kept up to date automatically. | `PROTON_USE_OPTISCALER=1` or `nightly`. With `1` (Proton's stable OptiScaler) it swaps the official OptiScaler nightly in itself (`FSRMULTI_NIGHTLY=0` turns that off). |
| `cyboman.conf` | Faster FSR 4.1.1 INT8 shaders from `zgauthier2000/fsr4-shader-performance-overrides`. `override` mode uses vkd3d shader replacement. `dll` mode swaps the patched DLL into Proton's OptiScaler. `auto` picks one. | Nothing to install: override mode downloads the shader sets itself. Not for RDNA4. |
| `mlfg.conf` | Forces FSR 4 (ML) frame generation instead of the FSR 3.1 fallback, with the RDNA3 FP8-to-FP16 workaround. Sets `FSR.FGIndex=0` under OptiScaler nightly. Without OptiScaler, on Wineland, it points `WINE_FSR4_PROVIDER` at the newest `amdxcffx64.dll` Proton has downloaded (your own value wins). | Also needs `fsr4.conf`. Uses Proton's own vkd3d-proton, so `vkd3d.conf` is skipped. |
| `mako.conf` | Downloads MAKO's Renderer (Vulkan layer: frame generation, scaling, shaders) into its own folder, keeps it updated (SHA-256 checked, nothing installed system-wide), wraps the game in its `mako-launch`, and turns OptiScaler/Venom frame generation off so two generators don't run. `MAKO_DISABLE_OPTI_FG=0` keeps it. | A profile for the game in `mako-ui` (`$SCB_DLLS/mako/current/bin/mako-ui`). Source it after the other confs. |
| `mfgunlocker.conf` | Installs MFG Unlocker as an OptiScaler plugin for XeMFG (up to 6x). | `PROTON_USE_OPTISCALER=nightly` (OptiScaler 10). Don't combine with `mlfg.conf`. |
| `opennr.conf` | Installs the OpenNR-OptiScaler fork (DLSS 5 neural rendering bridge, FSR-RR, XeFG) by overwriting Proton's OptiScaler in the prefix (nothing goes in the game folder). Sets `PROTON_USE_OPTISCALER=1` if it is unset. | Neural backend files in `$SCB_DLLS/opennr/backend/` |
| `venom.conf` | Installs [OptiScaler Venom](https://github.com/LorenzoKy/Optiscaler-Venom) (OptiScaler build with extra OSD rows / graphs and FG timing) by overwriting Proton's OptiScaler in the prefix (nothing goes in the game folder). `VENOM_CHANNEL=release` or `nightly`, or pin with `VENOM_TAG`. It also installs the fsr-multi upscalers and the ANR and NoExcuse-FG providers (pick them in OptiScaler's menu); `VENOM_BUNDLE=0` skips that. A background loop waits for wine and overwrites Proton's OptiScaler. | `bsdtar` or `7z`, Python 3. Don't combine with `opennr.conf`. |
| `vkd3d.conf` | Keeps upstream vkd3d-proton (`d3d12.dll`, `d3d12core.dll`) up to date in the prefix instead of the copy Proton ships (SHA-256 checked, Proton's copies kept as `.scb-orig`, nothing goes in the game folder). Adds `d3d12,d3d12core=n,b` to `WINEDLLOVERRIDES`. Pin with `VKD3D_TAG`; `VKD3D_MODE=off` restores Proton's files, and so does the RDNA3 workaround from `mlfg.conf`, which upstream builds don't support. | A Proton prefix; curl, tar with zstd, Python 3. Delete any hand-placed `d3d12*.dll` in the game folder, which wins over the prefix. |
| `luma.conf` | Installs a [Luma Framework](https://github.com/Filoppi/Luma-Framework) HDR/rendering mod (ReShade addon) next to the game exe, picked per game with `LUMA_MOD=<name>` or guessed from the Steam folder name. Updates from the rolling `latest-N` release. | Python 3. With OptiScaler on, Luma's ReShade is loaded through OptiScaler (`Plugins.LoadReshade`) instead of as `dxgi.dll`. Don't combine with `opennr.conf`. |

Each conf has a header comment listing its settings (for example `FSR4_MODE`, `FSR4_DLL_TARGET`, `OPENNR_MODE`, `MFGUNLOCKER_TAG`). Those headers are the reference for the options.

Don't combine `fsr-multi.conf` with `cyboman.conf` in the same game.

## `lib/`

The confs are thin. Each one sources a script of the same name in `lib/`, and the script does the work.

| File | Role |
|---|---|
| `common.sh` | Shared helpers: `$SCB_DLLS`, the OptiScaler nightly swap (`scb_opti_nightly`), the anti-cheat warning, `scb_guard_begin/end` (ScopeBuddy runs confs under `set -e`, so failures are guarded so they can't stop a launch), logging. |
| `optiscaler-reset.sh` | Removes the plugins and DLLs our confs installed, at the start of each launch. Skip it with `SCB_NO_RESET=1`. |
| `optipatcher.sh` | Updates OptiPatcher every 6 hours and installs it in the prefix. Skip it with `SCB_NO_OPTIPATCHER=1`. |
| `optiscaler-ini.py` | Keeps your OptiScaler menu changes between runs (also carries an old `FGType` over to `FGInput`/`FGOutput`). |
| `fsr4-amd-dll.py`, `fsr4-gpu.py` | Used by `fsrsdk.conf`'s FSR4 Injector mode: fetch AMD's `amdxcffx64.dll` from AMD's installer, and read the GPU family from the amdgpu driver. |
| `cyboman.sh`, `cyboman-release.sh` | Logic and release lookup for `cyboman.conf` and `fsr-multi.conf`. |
| `noexcuse-shaders.sh` | Run by hand once: builds NoExcuse-FG's INT8 shader packs under wine from AMD's DLL, into `$SCB_DLLS/noexcuse/shaders`. |
| `asi-plugin.sh` | Shared helpers of `opensr.sh`, `openrr.sh` and `openfg.sh` (release download, prefix install, Plugins.* config). |
| `anr.sh`, `xefg.sh`, `noexcuse.sh`, `opensr.sh`, `openrr.sh`, `openfg.sh`, `fsr-multi.sh`, `fsrsdk.sh`, `mako.sh`, `mfgunlocker.sh`, `opennr.sh`, `venom.sh`, `luma.sh`, `vkd3d.sh` | Logic for the conf of the same name. |

## Files and logs

- Downloads: `~/.local/share/scopebuddy-dlls/<component>/` (`$SCB_DLLS`).
- Downloads show a small progress window (zenity or yad: a bar with the size when known; kdialog or notify-send: a pop-up) once one runs longer than 2 seconds, so a slow first launch isn't a silent wait. `SCB_DL_POPUP=0` turns it off, `SCB_DL_POPUP_DELAY=<seconds>` changes the delay. It needs one of those tools on the host and a display.
- `LOW_LATENCY_LAYER=0` is the default (OptiScaler converts Reflex to Anti-Lag itself, and radv has Anti-Lag 2 built in). Set `LOW_LATENCY_LAYER=1` yourself (launch options, `common.conf`, or the game conf above the `source` lines) to turn the layer on, e.g. for Reflex-to-Anti-Lag conversion in games without OptiScaler.
- When the game folder has an anti-cheat (Easy Anti-Cheat, BattlEye) and Proton's OptiScaler is on, a warning window shows once per game (log: `~/.config/scopebuddy/anticheat.log`). `SCB_ANTICHEAT_WARN=0` turns it off; delete `~/.config/scopebuddy/anticheat-warned/<appid>` to see it again.
- Changes you save in OptiScaler's own menu (Save INI) are kept between runs, per game. Proton puts a stock `OptiScaler.ini` back whenever it reinstalls OptiScaler (every launch with Venom, OpenNR or fsrsdk), which used to throw them away. `lib/optiscaler-ini.py` and a background watcher (`scb_opti_ini_watch`) save what you changed to `~/.config/scopebuddy/optiscaler-saved/<appid>.cfg` (`Section.Key=value`, edit or delete lines freely) and put it back on the next launch. A key one of our confs changed since keeps the conf's value. `SCB_KEEP_OPTI_INI=0` turns it off; log: `optiscaler-ini.log`.
- Logs: `~/.config/scopebuddy/<conf>.log` (`anr`, `xefg`, `noexcuse`, `opensr`, `openrr`, `openfg`, `cyboman`, `fsr-multi`, `fsrsdk`, `opennr`, `venom`, `luma`, `mako`, `vkd3d`), plus `optiscaler-ini.log` and `anticheat.log`.
- Per-game switches go in launch options before `scb`: `SCB_NO_RESET=1`, `SCB_NO_OPTIPATCHER=1`.
