# lib/opensr.sh: logic for opensr.conf (see that file for usage and OPENSR_CLEANUP).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/common.sh"
unset _scb_lib

OSR_ROOT="${OSR_ROOT:-$SCB_DLLS/opensr}"
OSR_CHECK_HOURS="${OPENSR_CHECK_HOURS:-24}"
OSR_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/opensr.log"
OSR_UMU="${STEAM_COMPAT_DATA_PATH:-}/pfx/drive_c/windows/system32/umu"
OSR_PLUGINS="$OSR_UMU/plugins"

_osr_log() { scb_log "$OSR_LOG" opensr "$*"; }

# <kind> <repo> <asset regex> <tag>: download the release zip into $OSR_ROOT/<kind>/x (SHA-256 of GitHub's digest).
_osr_update() {
    local kind=$1 repo=$2 re=$3 tag=$4 dir="$OSR_ROOT/$1" api url want file tmp
    local stamp="$dir/.last_check"
    if scb_fresh "$stamp" "$OSR_CHECK_HOURS" && [ -d "$dir/x" ] && [ -z "$tag" ]; then return 0; fi
    mkdir -p "$dir" || return 1
    if [ -n "$tag" ]; then api="https://api.github.com/repos/$repo/releases/tags/$tag"
    else api="https://api.github.com/repos/$repo/releases/latest"; fi
    read -r url want < <(scb_gh_asset "$api" "$re")
    if [ -z "$url" ] || [ -z "$want" ]; then
        _osr_log "$kind: couldn't find a release asset with a checksum (${tag:-latest}); using the cached package if any"; return 1
    fi
    file=${url##*/}
    if [ "$(cat "$dir/VERSION" 2>/dev/null)" = "$file" ] && [ -d "$dir/x" ]; then : >"$stamp"; return 0; fi
    tmp=$(mktemp -d "$dir/.dl.XXXXXX") || return 1
    _osr_log "$kind: downloading $file"
    if ! scb_fetch "$url" "$tmp/$file" 900 || [ "$(scb_sha "$tmp/$file")" != "$want" ]; then
        _osr_log "$kind: download or checksum failed for $file; keeping the cached package"; rm -rf "$tmp"; return 1
    fi
    mkdir -p "$tmp/x" && scb_unzip_all "$tmp/$file" "$tmp/x" || {
        _osr_log "$kind: couldn't unpack $file; keeping the cached package"; rm -rf "$tmp"; return 1; }
    rm -rf "$dir/x"; mv "$tmp/x" "$dir/x"
    printf '%s\n' "$file" >"$dir/VERSION"; : >"$stamp"; rm -rf "$tmp"
    _osr_log "$kind: installed $file"
}

# <kind> <asi name> <data folder name>: copy the plugin into umu/plugins, its data folder next to OptiScaler's dll.
_osr_install() {
    local kind=$1 asi=$2 data=$3 dir="$OSR_ROOT/$1" ver f d dst
    ver=$(cat "$dir/VERSION" 2>/dev/null)
    f=$(find "$dir/x" -type f -iname "$asi" -print -quit 2>/dev/null)
    [ -n "$f" ] || { _osr_log "$kind: $asi not found in the package"; return 1; }
    mkdir -p "$OSR_PLUGINS" || return 1
    cmp -s "$f" "$OSR_PLUGINS/$asi" 2>/dev/null || cp -f "$f" "$OSR_PLUGINS/$asi" || return 1
    d=$(find "$dir/x" -type d -name "$data" -print -quit 2>/dev/null)
    if [ -n "$d" ] && [ "$(cat "$OSR_UMU/$data/.scb-version" 2>/dev/null)" != "$ver" ]; then
        for dst in "$OSR_UMU" "$OSR_UMU/OptiScaler"; do
            [ "$dst" = "$OSR_UMU" ] || [ -d "$dst" ] || continue
            mkdir -p "$dst/$data" && cp -R --remove-destination --reflink=auto "$d/." "$dst/$data/" &&
                printf '%s\n' "$ver" >"$dst/$data/.scb-version"
        done
        _osr_log "$kind: copied $asi and $data/ ($ver)"
    elif [ -z "$d" ]; then
        _osr_log "$kind: no $data/ folder in the package"
    fi
    # openrr-amd.ini (settings) next to OptiScaler's dll, only when there isn't one (keeps edits)
    f=$(find "$dir/x" -type f -iname "${asi%.asi}.ini" -print -quit 2>/dev/null)
    [ -n "$f" ] && [ ! -e "$OSR_UMU/${f##*/}" ] && cp -f "$f" "$OSR_UMU/${f##*/}"
    return 0
}

# <src file> <dst name> <data folder>: user-supplied NVIDIA dll, next to the plugin's data (and OptiScaler's dll)
_osr_dll() {
    local src=$1 name=$2 data=$3 dst
    [ -f "$src" ] || { _osr_log "$name: $src is not a file"; return 0; }
    for dst in "$OSR_UMU/$data" "$OSR_UMU/OptiScaler/$data"; do
        [ -d "${dst%/*}" ] || continue
        mkdir -p "$dst" && { cmp -s "$src" "$dst/$name" 2>/dev/null || cp -f "$src" "$dst/$name"; }
    done
    [ "$name" != nvngx_dlssd.dll ] || { cmp -s "$src" "$OSR_UMU/$name" 2>/dev/null || cp -f "$src" "$OSR_UMU/$name"; }
}

if [ "${OPENSR_CLEANUP:-0}" = 1 ]; then
    if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ]; then
        rm -f "$OSR_PLUGINS/opensr-amd.asi" "$OSR_PLUGINS/openrr-amd.asi" "$OSR_UMU/openrr-amd.ini" "$OSR_UMU/nvngx_dlssd.dll"
        for d in opensr-amd openrr-amd; do
            for b in "$OSR_UMU" "$OSR_UMU/OptiScaler"; do
                [ -f "$b/$d/.scb-version" ] && rm -rf "${b:?}/${d:?}"
            done
        done
        _osr_log "cleaned up"
    fi
    unset -f _osr_update _osr_install _osr_dll _osr_log
    return 0 2>/dev/null || true
fi

if [ -z "${PROTON_USE_OPTISCALER:-}" ]; then export PROTON_USE_OPTISCALER=nightly; fi

if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && scb_opti_on; then
    scb_guard_begin
    mkdir -p "$OSR_ROOT" 2>/dev/null
    if command -v flock >/dev/null && exec {_osr_lockfd}>"$OSR_ROOT/.lock"; then flock -w 300 "$_osr_lockfd"; fi
    _ok=0
    if [ "${OPENSR_SR:-1}" = 1 ]; then
        _osr_update sr TheAutomatic/OpenSR 'OptiScaler\.zip$' "${OPENSR_TAG:-}"
        if [ -d "$OSR_ROOT/sr/x" ] && _osr_install sr opensr-amd.asi opensr-amd; then
            _ok=1
            [ -n "${OPENSR_NVNGX_DLSS:-}" ] && _osr_dll "$OPENSR_NVNGX_DLSS" nvngx_dlss.dll opensr-amd
        fi
    fi
    _okrr=0
    if [ "${OPENSR_RR:-0}" = 1 ]; then
        _osr_update rr OpenNeuralRendering/OpenRR '^openrr-amd-asi-.*\.zip$' "${OPENRR_TAG:-}"
        if [ -d "$OSR_ROOT/rr/x" ] && _osr_install rr openrr-amd.asi openrr-amd; then
            _okrr=1
            [ -n "${OPENSR_NVNGX_DLSSD:-}" ] && _osr_dll "$OPENSR_NVNGX_DLSSD" nvngx_dlssd.dll openrr-amd
        fi
    fi
    [ -n "${_osr_lockfd:-}" ] && exec {_osr_lockfd}>&-
    if [ "$_ok" = 1 ] || [ "$_okrr" = 1 ]; then
        PROTON_OPTISCALER_CONFIG="${PROTON_OPTISCALER_CONFIG:+$PROTON_OPTISCALER_CONFIG;}Plugins.LoadAsiPlugins=true;Plugins.Path=c:\\windows\\system32\\umu\\plugins"
        if [ "$_ok" = 1 ] && [ "${OPENSR_SELECT:-1}" = 1 ]; then
            case "$PROTON_OPTISCALER_CONFIG" in *Upscalers.Dx12Upscaler=*) ;; *) PROTON_OPTISCALER_CONFIG="$PROTON_OPTISCALER_CONFIG;Upscalers.Dx12Upscaler=OpenSR" ;; esac
        fi
        export PROTON_OPTISCALER_CONFIG
    else
        _osr_log "no plugin installed (offline on first use, or the package layout differs); nothing changed"
    fi
    scb_guard_end
fi
unset -f _osr_update _osr_install _osr_dll _osr_log
unset _osr_lockfd _ok _okrr
scb_optipatcher
scb_opti_ini_watch   # keep the changes saved in OptiScaler's menu (lib/common.sh)
