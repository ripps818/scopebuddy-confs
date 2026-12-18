# lib/asi-plugin.sh: shared helpers for the OptiScaler ASI plugin confs (opensr.conf, openrr.conf).
# Sourced by lib/opensr.sh and lib/openrr.sh. Everything goes in the prefix (umu/plugins, umu/<data folder>),
# nothing in the game folder. The caller sets _ASI_LOG (log file) and _ASI_TAG (log tag) first.
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/common.sh"
unset _scb_lib

ASI_UMU="${STEAM_COMPAT_DATA_PATH:-}/pfx/drive_c/windows/system32/umu"
ASI_PLUGINS="$ASI_UMU/plugins"

_asi_log() { scb_log "${_ASI_LOG:?}" "${_ASI_TAG:-asi}" "$*"; }

# root repo asset-regex tag hours: download the release zip into <root>/x (SHA-256 from GitHub's digest)
scb_asi_update() {
    local root=$1 repo=$2 re=$3 tag=$4 hours=$5 api url want file tmp stamp="$1/.last_check"
    if scb_fresh "$stamp" "$hours" && [ -d "$root/x" ] && [ -z "$tag" ]; then return 0; fi
    mkdir -p "$root" || return 1
    if [ -n "$tag" ]; then api="https://api.github.com/repos/$repo/releases/tags/$tag"
    else api="https://api.github.com/repos/$repo/releases/latest"; fi
    read -r url want < <(scb_gh_asset "$api" "$re")
    if [ -z "$url" ] || [ -z "$want" ]; then
        _asi_log "couldn't find a release asset with a checksum (${tag:-latest}); using the cached package if any"; return 1
    fi
    file=${url##*/}
    if [ "$(cat "$root/VERSION" 2>/dev/null)" = "$file" ] && [ -d "$root/x" ]; then : >"$stamp"; return 0; fi
    tmp=$(mktemp -d "$root/.dl.XXXXXX") || return 1
    _asi_log "downloading $file"
    if ! scb_fetch "$url" "$tmp/$file" 900 || [ "$(scb_sha "$tmp/$file")" != "$want" ]; then
        _asi_log "download or checksum failed for $file; keeping the cached package"; rm -rf "${tmp:?}"; return 1
    fi
    mkdir -p "$tmp/x" && scb_unzip_all "$tmp/$file" "$tmp/x" || {
        _asi_log "couldn't unpack $file; keeping the cached package"; rm -rf "${tmp:?}"; return 1; }
    rm -rf "${root:?}/x"; mv "$tmp/x" "$root/x"
    printf '%s\n' "$file" >"$root/VERSION"; : >"$stamp"; rm -rf "${tmp:?}"
    _asi_log "installed $file"
}

# root asi-name data-folder: copy the plugin into umu/plugins, its data folder next to OptiScaler's dll
# (umu/ and umu/OptiScaler/: the READMEs say "next to OptiScaler"; which one is read is untested), its ini if absent.
scb_asi_install() {
    local root=$1 asi=$2 data=$3 ver f d dst
    ver=$(cat "$root/VERSION" 2>/dev/null)
    f=$(find "$root/x" -type f -iname "$asi" -print -quit 2>/dev/null)
    [ -n "$f" ] || { _asi_log "$asi not found in the package"; return 1; }
    mkdir -p "$ASI_PLUGINS" || return 1
    cmp -s "$f" "$ASI_PLUGINS/$asi" 2>/dev/null || cp -f "$f" "$ASI_PLUGINS/$asi" || return 1
    d=$(find "$root/x" -type d -name "$data" -print -quit 2>/dev/null)
    if [ -z "$d" ]; then
        _asi_log "no $data/ folder in the package"
    elif [ "$(cat "$ASI_UMU/$data/.scb-version" 2>/dev/null)" != "$ver" ]; then
        for dst in "$ASI_UMU" "$ASI_UMU/OptiScaler"; do
            [ "$dst" = "$ASI_UMU" ] || [ -d "$dst" ] || continue
            mkdir -p "$dst/$data" && cp -R --remove-destination --reflink=auto "$d/." "$dst/$data/" &&
                printf '%s\n' "$ver" >"$dst/$data/.scb-version"
        done
        _asi_log "copied $asi and $data/ ($ver)"
    fi
    f=$(find "$root/x" -type f -iname "${asi%.asi}.ini" -print -quit 2>/dev/null)
    if [ -n "$f" ] && [ ! -e "$ASI_UMU/${f##*/}" ]; then cp -f "$f" "$ASI_UMU/${f##*/}"; fi
    return 0
}

# src name data-folder [also]: a user-supplied NVIDIA dll, next to the plugin's data (and, with a 4th arg, next to
# OptiScaler's dll)
scb_asi_dll() {
    local src=$1 name=$2 data=$3 dst
    [ -f "$src" ] || { _asi_log "$name: $src is not a file"; return 0; }
    for dst in "$ASI_UMU/$data" "$ASI_UMU/OptiScaler/$data"; do
        [ -d "${dst%/*}" ] || continue
        mkdir -p "$dst" && { cmp -s "$src" "$dst/$name" 2>/dev/null || cp -f "$src" "$dst/$name"; }
    done
    if [ -n "${4:-}" ]; then cmp -s "$src" "$ASI_UMU/$name" 2>/dev/null || cp -f "$src" "$ASI_UMU/$name"; fi
    return 0
}

# asi-name data-folder [extra files...]: take a plugin out of the prefix
scb_asi_remove() {
    local asi=$1 data=$2 b
    shift 2
    [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] || return 0
    rm -f "${ASI_PLUGINS:?}/${asi:?}" "$@"
    for b in "$ASI_UMU" "$ASI_UMU/OptiScaler"; do
        [ -f "$b/$data/.scb-version" ] && rm -rf "${b:?}/${data:?}"
    done
    _asi_log "removed $asi"
    return 0
}

# Plugins.LoadAsiPlugins / Plugins.Path through Proton's config (once; OptiScaler.ini itself is never edited)
scb_asi_config() {
    case "${PROTON_OPTISCALER_CONFIG:-}" in
        *Plugins.Path=*) ;;
        *) PROTON_OPTISCALER_CONFIG="${PROTON_OPTISCALER_CONFIG:+$PROTON_OPTISCALER_CONFIG;}Plugins.LoadAsiPlugins=true;Plugins.Path=c:\\windows\\system32\\umu\\plugins" ;;
    esac
    export PROTON_OPTISCALER_CONFIG
}
