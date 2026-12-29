# OptiScaler settings our confs set (`opti_config` / `PROTON_OPTISCALER_CONFIG`)

Proton-CachyOS reads the environment variable `PROTON_OPTISCALER_CONFIG` and writes each entry into
`OptiScaler.ini` when it installs OptiScaler. We never edit `OptiScaler.ini` ourselves (Proton rewrites it
on every nightly), so every OptiScaler setting goes through this variable. This applies to Venom and OpenNR
too, because they replace OptiScaler's DLL but read the same ini.

## How `opti_config` works

Defined in [scb.conf](scb.conf):

```sh
opti_config Section.Key=value [Section.Key=value ...]
```

- Each argument is added to `PROTON_OPTISCALER_CONFIG`; entries are joined with `;`, and the variable is exported.
- `Section.Key` is the `[Section]` and key name in `OptiScaler.ini`. Example: `FSR.UpscalerIndex=0` is
  `UpscalerIndex=0` under `[FSR]`.
- The value can't contain `;` or `=`. A malformed argument is skipped with a warning on stderr.
- You can call it as often as you like. For the same key, the later entry wins, so a conf sourced later
  overrides an earlier one (this is why `mako.conf` goes last).
- It only has an effect with Proton's OptiScaler on (`PROTON_USE_OPTISCALER=1` or `nightly`).
- Some confs append to the variable directly instead of calling `opti_config` (they run in shells where the
  function may not exist yet). The result is identical.
- The `.ini` isn't ours to keep: a value stays only while it's in `PROTON_OPTISCALER_CONFIG`. Take the
  `source` line out and the setting is gone from the next launch.

Your own settings for one game go in `~/.config/scopebuddy/AppID/<appid>.conf` after the `source` lines:

```sh
opti_config Log.LogToFile=true Log.LogLevel=1
```

## Everything our confs set

| Setting | Value | Set by | What it does |
|---|---|---|---|
| `FSR.UpscalerIndex` | `0` | `fsr4.conf`, `lib/fsrsdk.sh` | Picks the FSR backend inside OptiScaler's FFX upscaler: `0` = FSR 4, `1` = FSR 3.1.5, `2` = FSR 2.3.4. Without it, non-RDNA4 GPUs fall back to FSR 3. |
| `FSR.Fsr4GpuSupport` | `2` | `fsr4.conf`, `lib/fsrsdk.sh` | Overrides which FSR 4 model OptiScaler thinks the GPU supports: `0` auto, `1` FP8, `2` INT8, `3` INT8-2 (RDNA2 model), `4` INT8 Lite (APUs). We use `2` so RDNA3 gets the INT8 model instead of the FSR 3.1 fallback. |
| `FSR.FGIndex` | `0` | `mlfg.conf` (only with `PROTON_USE_OPTISCALER=nightly`) | Picks the FFX frame generation backend: `0` = FSR 4 FG, `1` = FSR 3.1.6 FG. Without it non-RDNA4 GPUs use FSR 3 FG. |
| `Libraries.FfxDx12SRPath` | Windows path to a DLL, or `auto` | `lib/cyboman.sh` (`cyboman.conf`) | Tells OptiScaler which `amd_fidelityfx_upscaler_dx12.dll` to load for FSR. Cyboman points it at its downloaded build; leaving cyboman mode writes `auto`. |
| `Plugins.LoadAsiPlugins` | `true` | `lib/optipatcher.sh`, `lib/mfgunlocker.sh` | Lets OptiScaler load the `.asi` plugins from its plugin folder (OptiPatcher, MFG Unlocker). |
| `Plugins.Path` | `c:\windows\system32\umu\plugins` | `lib/optipatcher.sh`, `lib/mfgunlocker.sh` | Where OptiScaler looks for those `.asi` files. Spelled out because OptiScaler otherwise derives it from where its DLL is, and stable and nightly layouts differ. |
| `Plugins.LoadReshade` | `true` | `lib/luma.sh` (`luma.conf`) | Loads `ReShade64.dll` through OptiScaler, which Luma needs. |
| `Hotfix.CreateD3D12DeviceForLuma` | `true` | `lib/luma.sh`, only with `LUMA_D3D12_DEVICE=1` | Delays ReShade and creates the D3D12 device first. Avoids warnings and crashes with Luma and some other ReShade mods. |
| `FrameGen.FGInput` | `nvngxfg` | `lib/anr.sh` (`anr.conf`) | Selects the frame generation source: the game's DLSS FG hook, answered by a custom provider. |
| `FrameGen.FGNvngxReplacement` | `Apex Neural Rendering FG` | `lib/anr.sh` (`anr.conf`) | Names the custom FG provider (the folder in `OptiScaler/custom/`) that replaces NVIDIA's FG. Needs an OptiScaler with this option. Skipped if already set. |
| `FrameGen.FGInput`, `FrameGen.FGNvngxReplacement` | `nvngxfg`, `NoExcuse-FG` | `lib/noexcuse.sh` (`noexcuse.conf`) | Same as ANR's, for NoExcuse-FG (`NOEXCUSE_INPUT=dlssg`, the default). `NoExcuse-FG INT8` with `NOEXCUSE_MODE=balanced` or `speed`. |
| `FrameGen.Enabled`, `FrameGen.FGInput`, `FrameGen.FGOutput`, `FSRFG.Provider` | `true`, `fsrfg`, `fsrfg`, `NoExcuse-FG` | `lib/noexcuse.sh`, only with `NOEXCUSE_INPUT=fsrfg` | Takes the game's FSR 3.1+ frame generation and has NoExcuse-FG generate the frames. |
| `FrameGen.FGOutput` | `XeFG` or `DLSSG` | `lib/mfgunlocker.sh` (`mfgunlocker.conf`) | Only when `MFGUNLOCKER_FGOUTPUT` is set. MFG Unlocker extends both outputs to more multipliers. |
| `FrameGen.Enabled` | `false` | `lib/mako.sh` (`mako.conf`) | Turns OptiScaler/Venom frame generation off so MAKO's FG doesn't run on top of it. `MAKO_DISABLE_OPTI_FG=0` skips it. |
| `FrameGen.FGInput` | `nofg` | `lib/mako.sh` (`mako.conf`) | Same purpose: no FG input. Written after other confs, so it overrides ANR's `nvngxfg`. |
| `FrameGen.FGOutput` | `nofg` | `lib/mako.sh` (`mako.conf`) | Same purpose: no FG output. It also overrides MFG Unlocker's `FGOutput`, so don't combine those two. |

## Changes made in OptiScaler's own menu

You don't need `opti_config` for settings you change in the menu: with Save INI they are remembered per game in
`~/.config/scopebuddy/optiscaler-saved/<appid>.cfg` and put back on the next launch (Proton replaces
`OptiScaler.ini` with a stock one whenever it reinstalls OptiScaler). If a conf's `opti_config` value for a key
changed since you saved it, the conf wins. Turn it off with `SCB_KEEP_OPTI_INI=0`.

## Not through `PROTON_OPTISCALER_CONFIG`

- `PROTON_OPTISCALER_NAME` (set by `venom.conf` and `opennr.conf` when their `*_PROXY` isn't `dxgi.dll`) is a
  Proton variable, not an ini key. It names the proxy DLL OptiScaler is installed as.
- `PROTON_USE_OPTISCALER` (`1` or `nightly`) switches Proton's OptiScaler on; most confs set `1` themselves if unset.

## Related keys you may want (we don't set them)

Handy with the names from `fsr-multi.conf`. The folder name under `OptiScaler/custom/` is the name you use:

```sh
opti_config Upscalers.Dx12Upscaler="HLX DLSS K"     # the upscaler used at startup, instead of picking in the menu
opti_config Upscalers.VulkanUpscaler="DittoSR"      # same, for Vulkan games
```

Custom upscalers get their own section named after the folder, with `UpscalerIndex` (see the `[FSR]` note in
`OptiScaler.ini`). Others people use:

```sh
opti_config Log.LogToFile=true Log.LogLevel=1       # write OptiScaler.log (0 trace .. 4 error)
opti_config FSR.Fsr4Preset=3                        # internal FSR 4 preset (0 native AA .. 5 ultra performance)
```

Values containing a space need the argument quoted as above; `;` and `=` still aren't allowed inside a value.
The full list with comments is the `OptiScaler.ini` that ships in each OptiScaler build.

## Ordering and conflicts

- Source order decides. The last `opti_config` for a key wins, so source `mako.conf` after the other confs.
- Guards: `fsr4.conf`, `lib/fsrsdk.sh` skip their FSR block if `FSR.Fsr4GpuSupport=` is already set, and
  `lib/anr.sh` skips if `FrameGen.FGNvngxReplacement=` is already set. `lib/noexcuse.sh` skips if any of its keys is set. Set your own value above the `source` line to keep it.
- Frame generation conflicts: `anr.conf`, `xefg.conf`, `noexcuse.conf`, `mfgunlocker.conf` and `mako.conf` all want `FrameGen.*`. Use one.
