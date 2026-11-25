# lib/fsrsdk.sh: logic for fsrsdk.conf (see that file for usage and FSR4SDK_CLEANUP).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/common.sh"
unset _scb_lib

export LOW_LATENCY_LAYER="${LOW_LATENCY_LAYER:-0}"

FSR4SDK_ROOT="${FSR4SDK_ROOT:-$SCB_DLLS/fsrsdk}"
FSR4SDK_REF="${FSR4SDK_REF:-main}"
FSR4SDK_CHECK_HOURS="${FSR4SDK_CHECK_HOURS:-24}"
FSR4SDK_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/fsrsdk.log"
FSR4SDK_DST="${STEAM_COMPAT_DATA_PATH:-}/pfx/drive_c/windows/system32/umu/OptiScaler"
FSR4SDK_FILES="amd_fidelityfx_upscaler_dx12.dll amd_fidelityfx_upscaler_vk.dll"
_FSR4SDK_REPO="GPUOpen-LibrariesAndSDKs/FidelityFX-SDK"
_FSR4SDK_PATH="Kits/FidelityFX/signedbin"

# FSR4 Injector mode (FSR4SDK_INJECTOR=1): AMD's own FSR 4.1.2 runtime + FSR4 Injector's open-source amdxc64 stand-in,
# installed in the PREFIX's system32 only (nothing in the game folder, no OptiScaler needed). Games that ship FSR 3.1+
# then get real FSR 4 (the Lite model on RDNA 3.5 / Van Gogh APUs, INT8 on RDNA2/3) instead of Wine's FSR 3 fallback.
FSR4SDK_INJECTOR="${FSR4SDK_INJECTOR:-0}"
FSR4SDK_INJ_ROOT="${FSR4SDK_INJ_ROOT:-$FSR4SDK_ROOT/injector}"
_FSR4SDK_INJ_API="https://api.github.com/repos/Rayekkk/FSR4Injector/releases/latest"
_FSR4SDK_AMD_SIZE=85684104   # amdxcffx64.dll 2.4.0.4370 (FSR 4.1.2); lib/fsr4-amd-dll.py checks its SHA-256

# the old name for the cleanup flag
[ "${FSR412_CLEANUP:-0}" = 1 ] && FSR4SDK_CLEANUP=1

_fs_log() { scb_log "$FSR4SDK_LOG" fsrsdk "$*"; }

# Download the DLLs for the newest commit that touched signedbin/ (or the pinned ref) into $FSR4SDK_ROOT.
_fs_update() {
    scb_guard_begin
    local stamp="$FSR4SDK_ROOT/.last_check" sha tmp f
    if scb_fresh "$stamp" "$FSR4SDK_CHECK_HOURS" && [ -s "$FSR4SDK_ROOT/${FSR4SDK_FILES%% *}" ]; then scb_guard_end; return 0; fi
    mkdir -p "$FSR4SDK_ROOT" || { scb_guard_end; return 1; }
    sha=$(scb_get "https://api.github.com/repos/$_FSR4SDK_REPO/commits?sha=$FSR4SDK_REF&path=$_FSR4SDK_PATH&per_page=1" "Accept: application/vnd.github+json" 2>/dev/null \
          | grep -o '"sha": *"[0-9a-f]\{40\}"' | head -n1 | grep -o '[0-9a-f]\{40\}')
    if [ -z "$sha" ]; then
        _fs_log "couldn't look up the SDK repo (ref $FSR4SDK_REF); using the cached DLLs if any"
        scb_guard_end; return 1
    fi
    if [ "$(cat "$FSR4SDK_ROOT/SHA" 2>/dev/null)" = "$sha" ] && [ -s "$FSR4SDK_ROOT/${FSR4SDK_FILES%% *}" ]; then
        : >"$stamp"; scb_guard_end; return 0
    fi
    tmp=$(mktemp -d "$FSR4SDK_ROOT/.dl.XXXXXX") || { scb_guard_end; return 1; }
    _fs_log "downloading the SDK DLLs from ${sha:0:7} (ref $FSR4SDK_REF)"
    for f in $FSR4SDK_FILES; do
        if ! scb_fetch "https://raw.githubusercontent.com/$_FSR4SDK_REPO/$sha/$_FSR4SDK_PATH/$f" "$tmp/$f" 900 \
           || [ "$(stat -c %s "$tmp/$f" 2>/dev/null || echo 0)" -lt 1000000 ]; then
            _fs_log "download failed for $f; keeping the cached DLLs"; rm -rf "$tmp"; scb_guard_end; return 1
        fi
    done
    for f in $FSR4SDK_FILES; do mv -f "$tmp/$f" "$FSR4SDK_ROOT/$f"; done
    printf '%s\n' "$sha" >"$FSR4SDK_ROOT/SHA"; : >"$stamp"; rm -rf "$tmp"
    _fs_log "installed the SDK DLLs (${sha:0:7})"
scb_guard_end
}

# --- FSR4 Injector mode ---------------------------------------------------------------------------------------
# Newest FSR4 Injector release -> its amdxc64.dll shim (LGPL-2.1+, SHA-256 from GitHub's digest) in $FSR4SDK_INJ_ROOT.
_fs_inj_shim() {
    local stamp="$FSR4SDK_INJ_ROOT/.last_check" info tag url sha tmp
    [ -s "$FSR4SDK_INJ_ROOT/amdxc64.dll" ] && scb_fresh "$stamp" "$FSR4SDK_CHECK_HOURS" && return 0
    info=$(scb_get "$_FSR4SDK_INJ_API" 2>/dev/null | scb_host python3 -I -c '
import json, sys
r = json.load(sys.stdin)
a = next(x for x in r["assets"] if x["name"].endswith(".zip"))
print(r["tag_name"], a["browser_download_url"], a.get("digest", "").removeprefix("sha256:"))' 2>/dev/null) || info=""
    read -r tag url sha <<<"$info"
    if [ -z "$tag" ] || [ -z "$sha" ]; then _fs_log "injector: couldn't look up the FSR4 Injector release"; [ -s "$FSR4SDK_INJ_ROOT/amdxc64.dll" ]; return; fi
    if [ "$(cat "$FSR4SDK_INJ_ROOT/TAG" 2>/dev/null)" = "$tag" ] && [ -s "$FSR4SDK_INJ_ROOT/amdxc64.dll" ]; then : >"$stamp"; return 0; fi
    tmp=$(mktemp -d "$FSR4SDK_INJ_ROOT/.dl.XXXXXX") || return 1
    _fs_log "injector: downloading FSR4 Injector $tag (the amdxc64 shim)"
    if ! scb_fetch "$url" "$tmp/r.zip" 120 || [ "$(scb_sha "$tmp/r.zip")" != "$sha" ]; then
        _fs_log "injector: download or checksum failed for $url"; rm -rf "$tmp"; [ -s "$FSR4SDK_INJ_ROOT/amdxc64.dll" ]; return
    fi
    if ! scb_host python3 -I -c '
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
n = next(n for n in z.namelist() if n.endswith("bin/amdxc64.dll"))
open(sys.argv[2], "wb").write(z.read(n))' "$tmp/r.zip" "$tmp/amdxc64.dll" 2>/dev/null || [ ! -s "$tmp/amdxc64.dll" ]; then
        _fs_log "injector: no bin/amdxc64.dll in $url"; rm -rf "$tmp"; [ -s "$FSR4SDK_INJ_ROOT/amdxc64.dll" ]; return
    fi
    mv -f "$tmp/amdxc64.dll" "$FSR4SDK_INJ_ROOT/amdxc64.dll" && printf '%s\n' "$tag" >"$FSR4SDK_INJ_ROOT/TAG" && : >"$stamp"
    rm -rf "$tmp"; _fs_log "injector: shim $tag ready"
}

# AMD's amdxcffx64.dll (FSR 4.1.2), fetched once from AMD's installer (lib/fsr4-amd-dll.py). FSR4SDK_INJECTOR=1 is
# the consent to AMD's Software EULA (https://www.amd.com/en/legal/eula/amd-software-eula.html) for this download.
_fs_inj_amd() {
    local rc
    local dll="$FSR4SDK_INJ_ROOT/amdxcffx64.dll" helper="${BASH_SOURCE[0]%/*}/fsr4-amd-dll.py"
    [ "$(stat -c %s "$dll" 2>/dev/null || echo 0)" = "$_FSR4SDK_AMD_SIZE" ] && return 0
    _fs_log "injector: fetching AMD's FSR 4 library (about 43 MB from drivers.amd.com; this accepts AMD's Software EULA)"
    _scb_dl_begin "https://drivers.amd.com/amdxcffx64.dll" "$dll.part"
    scb_host python3 -I "$helper" "$dll" >>"$FSR4SDK_LOG" 2>&1; rc=$?
    _scb_dl_end
    [ "$rc" = 0 ] && _fs_log "injector: AMD's FSR 4 library saved" || _fs_log "injector: couldn't fetch AMD's FSR 4 library (see above)"
    return $rc
}

# Put the three files into the prefix's system32 (renamed into place, so a running game keeps what it has mapped).
# Proton's own amdxc64.dll / amdxcffx64.dll are kept as <name>.scb-orig. Proton may put its copies back after this
# ran (first launch after an update), so the install repeats once wine is up.
_fs_inj_sync() {   # [restore]
    local d="${STEAM_COMPAT_DATA_PATH:-}/pfx/drive_c/windows/system32" f src dst n=0 gpu
    [ -d "$d" ] || return 0
    if [ "${1:-}" = restore ]; then
        for f in amdxc64.dll amdxcffx64.dll; do
            if [ -f "$d/$f.scb-orig" ]; then mv -f "$d/$f.scb-orig" "$d/$f" && n=$((n + 1))
            elif [ -f "$d/$f" ] && cmp -s "$FSR4SDK_INJ_ROOT/$f" "$d/$f"; then rm -f "$d/$f"; n=$((n + 1)); fi   # ours, nothing of Proton's to put back
        done
        rm -f "$d/fsr4injector.gpu" "$d/fsr4injector.status.json"
        [ "$n" -gt 0 ] && _fs_log "injector: restored $n original file(s) in $d"
        return 0
    fi
    for f in amdxc64.dll amdxcffx64.dll; do
        src="$FSR4SDK_INJ_ROOT/$f"; dst="$d/$f"
        [ -s "$src" ] || return 0
        cmp -s "$src" "$dst" 2>/dev/null && continue
        [ -f "$dst" ] && [ ! -f "$dst.scb-orig" ] && cp -p "$dst" "$dst.scb-orig" 2>/dev/null
        if cp -f --reflink=auto "$src" "$dst.scb-new" 2>/dev/null && mv -f "$dst.scb-new" "$dst"; then n=$((n + 1))
        else rm -f "$dst.scb-new"; fi
    done
    gpu=$(scb_host python3 -I "${BASH_SOURCE[0]%/*}/fsr4-gpu.py" 2>/dev/null) || gpu=""
    if [ -n "$gpu" ]; then
        [ "$(cat "$d/fsr4injector.gpu" 2>/dev/null)" = "$gpu" ] || { printf '%s\n' "$gpu" >"$d/fsr4injector.gpu"; n=$((n + 1)); }
    fi
    [ "$n" -gt 0 ] && _fs_log "injector: installed $n file(s) in $d (GPU: ${gpu:-unknown, the shim uses its built-in table})"
    return 0
}

# Cleanup: set FSR4SDK_CLEANUP=1 above the source line for one launch to remove the files
# this script copied (only byte-identical ones), then drop the flag. Nothing is copied or
# exported on a cleanup launch.
if [ "${FSR4SDK_CLEANUP:-0}" = 1 ]; then
    if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ]; then
        for f in $FSR4SDK_FILES; do
            if [ -f "$FSR4SDK_DST/$f" ] && cmp -s "$FSR4SDK_ROOT/$f" "$FSR4SDK_DST/$f"; then
                rm -f "$FSR4SDK_DST/$f"
            fi
        done
    fi
    _fs_inj_sync restore
    unset -f _fs_update _fs_log _fs_inj_shim _fs_inj_amd _fs_inj_sync
    return 0 2>/dev/null || true
fi

if [ "$FSR4SDK_INJECTOR" = 1 ] && [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] \
   && [ -d "$STEAM_COMPAT_DATA_PATH/pfx/drive_c/windows/system32" ]; then
    if command -v python3 >/dev/null && command -v curl >/dev/null; then
        mkdir -p "$FSR4SDK_INJ_ROOT" 2>/dev/null
        if command -v flock >/dev/null && exec {_fs_lockfd}>"$FSR4SDK_INJ_ROOT/.lock"; then flock -w 900 "$_fs_lockfd"; fi
        scb_guard_begin
        _fs_inj_shim && _fs_inj_amd && _fs_ok=1
        scb_guard_end
        [ -n "${_fs_lockfd:-}" ] && exec {_fs_lockfd}>&-
        if [ -n "${_fs_ok:-}" ]; then
            _fs_inj_sync
            # without the override Wine loads its own builtin amdxc64 and ignores ours
            case ";${WINEDLLOVERRIDES:-};" in *amdxc64*) ;; *) export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}amdxc64=n,b" ;; esac
            (
                scb_close_fds
                w=0; while ! scb_wineserver_up && [ "$w" -lt 300 ]; do w=$((w + 1)); sleep 0.2; done
                scb_wineserver_up && _fs_inj_sync
            ) </dev/null >/dev/null 2>&1 &
            disown 2>/dev/null || true
        fi
        unset _fs_ok
    else
        _fs_log "injector: needs python3 and curl"
    fi
fi

if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && scb_opti_on; then
    if command -v flock >/dev/null && mkdir -p "$FSR4SDK_ROOT" && exec {_fs_lockfd}>"$FSR4SDK_ROOT/.lock"; then
        flock -w 300 "$_fs_lockfd"
    fi
    _fs_update
    [ -n "${_fs_lockfd:-}" ] && exec {_fs_lockfd}>&-
    if [ -s "$FSR4SDK_ROOT/${FSR4SDK_FILES%% *}" ]; then
        mkdir -p "$FSR4SDK_DST"
        for f in $FSR4SDK_FILES; do
            [ -s "$FSR4SDK_ROOT/$f" ] || continue
            cmp -s "$FSR4SDK_ROOT/$f" "$FSR4SDK_DST/$f" 2>/dev/null || cp -f --reflink=auto "$FSR4SDK_ROOT/$f" "$FSR4SDK_DST/$f"
        done
    else
        _fs_log "no SDK DLLs available (offline on first use?); Proton's own FSR 4 stays"
    fi
fi

# Force OptiScaler onto the INT8 model (RDNA3).
case "${PROTON_OPTISCALER_CONFIG:-}" in
    *FSR.Fsr4GpuSupport=*) ;;
    *)
        PROTON_OPTISCALER_CONFIG="${PROTON_OPTISCALER_CONFIG:+$PROTON_OPTISCALER_CONFIG;}FSR.UpscalerIndex=0;FSR.Fsr4GpuSupport=2"
        export PROTON_OPTISCALER_CONFIG
        ;;
esac
unset -f _fs_update _fs_log _fs_inj_shim _fs_inj_amd _fs_inj_sync
unset _fs_lockfd
scb_opti_ini_watch   # keep the changes saved in OptiScaler's menu (lib/common.sh)
