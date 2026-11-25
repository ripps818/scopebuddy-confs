# lib/anr.sh: logic for anr.conf (see that file for usage and ANR_CLEANUP).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/common.sh"
unset _scb_lib

# low latency layer off by default (OptiScaler converts Reflex to Anti-Lag itself); LOW_LATENCY_LAYER=1 turns it on
export LOW_LATENCY_LAYER="${LOW_LATENCY_LAYER:-0}"

ANR_ROOT="${ANR_ROOT:-$SCB_DLLS/anr}"
ANR_TAG="${ANR_TAG:-}"
ANR_CHECK_HOURS="${ANR_CHECK_HOURS:-24}"
ANR_SELECT="${ANR_SELECT:-1}"   # 0: install the provider only, leave the choice to OptiScaler's menu (venom.conf bundle)
ANR_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/anr.log"
ANR_NAME="Apex Neural Rendering FG"
ANR_DST="${STEAM_COMPAT_DATA_PATH:-}/pfx/drive_c/windows/system32/umu/OptiScaler/custom/$ANR_NAME"
_ANR_REPO="apex-compute/ANR"

_anr_log() { scb_log "$ANR_LOG" anr "$*"; }

# Download the newest FG addon release (or ANR_TAG) into $ANR_ROOT/pkg, checked against the release's SHA256SUMS.txt.
_anr_update() {
    scb_guard_begin
    local stamp="$ANR_ROOT/.last_check" api url base file want tmp
    if scb_fresh "$stamp" "$ANR_CHECK_HOURS" && [ -d "$ANR_ROOT/pkg/$ANR_NAME" ] && [ -z "$ANR_TAG" ]; then scb_guard_end; return 0; fi
    mkdir -p "$ANR_ROOT" || { scb_guard_end; return 1; }
    if [ -n "$ANR_TAG" ]; then api="https://api.github.com/repos/$_ANR_REPO/releases/tags/$ANR_TAG"
    else api="https://api.github.com/repos/$_ANR_REPO/releases?per_page=30"; fi
    # the repo also carries other products (SR, RR): only FG-* releases
    url=$(scb_get "$api" "Accept: application/vnd.github+json" 2>/dev/null \
          | grep -o 'https://[^"]*/download/FG-[^"/]*/anr-fg-[^"/]*-addon\.zip' | head -n1)
    if [ -z "$url" ]; then
        _anr_log "couldn't find an FG addon release (tag ${ANR_TAG:-latest}); using the cached package if any"
        scb_guard_end; return 1
    fi
    base=${url%/*}; file=${url##*/}
    if [ "$(cat "$ANR_ROOT/VERSION" 2>/dev/null)" = "$file" ] && [ -d "$ANR_ROOT/pkg/$ANR_NAME" ]; then
        : >"$stamp"; scb_guard_end; return 0
    fi
    tmp=$(mktemp -d "$ANR_ROOT/.dl.XXXXXX") || { scb_guard_end; return 1; }
    _anr_log "downloading $file"
    want=$(scb_get "$base/SHA256SUMS.txt" 2>/dev/null | awk -v f="$file" '$2==f {print $1}')
    if ! scb_fetch "$url" "$tmp/$file" 900 || [ -z "$want" ] || [ "$(scb_sha "$tmp/$file")" != "$want" ]; then
        _anr_log "download or checksum failed for $file; keeping the cached package"; rm -rf "$tmp"; scb_guard_end; return 1
    fi
    mkdir -p "$tmp/x" && scb_unzip_all "$tmp/$file" "$tmp/x" && [ -d "$tmp/x/$ANR_NAME" ] || {
        _anr_log "couldn't unpack $file; keeping the cached package"; rm -rf "$tmp"; scb_guard_end; return 1; }
    rm -rf "$ANR_ROOT/pkg"; mkdir -p "$ANR_ROOT/pkg" && mv "$tmp/x/$ANR_NAME" "$ANR_ROOT/pkg/$ANR_NAME"
    printf '%s\n' "$file" >"$ANR_ROOT/VERSION"; : >"$stamp"; rm -rf "$tmp"
    _anr_log "installed $file"
    scb_guard_end
}

# Copy the package into OptiScaler's custom folder in the prefix, keeping the user's edited nr_fg.ini.
_anr_install() {
    local src="$ANR_ROOT/pkg/$ANR_NAME" ver cfg="$ANR_DST/dlssg/nr_fg.ini"
    ver=$(cat "$ANR_ROOT/VERSION" 2>/dev/null)
    [ "$(cat "$ANR_DST/.scb-version" 2>/dev/null)" = "$ver" ] && return 0
    [ -f "$cfg" ] && cp -f "$cfg" "$cfg.keep"
    mkdir -p "$ANR_DST" && cp -R --remove-destination --reflink=auto "$src/." "$ANR_DST/"
    [ -f "$cfg.keep" ] && mv -f "$cfg.keep" "$cfg"
    printf '%s\n' "$ver" >"$ANR_DST/.scb-version"
    _anr_log "copied $ver into $ANR_DST"
}

# Cleanup: set ANR_CLEANUP=1 above the source line for one launch to remove the copied folder.
if [ "${ANR_CLEANUP:-0}" = 1 ]; then
    [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && [ -f "$ANR_DST/.scb-version" ] && rm -rf "$ANR_DST"
    unset -f _anr_update _anr_install _anr_log
    return 0 2>/dev/null || true
fi

# Proton's OptiScaler must be on (nothing is written to the game folder)
if [ -z "${PROTON_USE_OPTISCALER:-}" ]; then export PROTON_USE_OPTISCALER=1; fi

if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && scb_opti_on; then
    if command -v flock >/dev/null && mkdir -p "$ANR_ROOT" && exec {_anr_lockfd}>"$ANR_ROOT/.lock"; then
        flock -w 300 "$_anr_lockfd"
    fi
    _anr_update
    [ -n "${_anr_lockfd:-}" ] && exec {_anr_lockfd}>&-
    if [ -d "$ANR_ROOT/pkg/$ANR_NAME" ]; then
        _anr_install
    else
        _anr_log "no ANR package available (offline on first use?); frame generation stays as is"
    fi
fi

# Point OptiScaler at ANR through Proton's config (OptiScaler.ini itself is never edited)
if [ "$ANR_SELECT" = 1 ]; then
case "${PROTON_OPTISCALER_CONFIG:-}" in
    *FrameGen.FGNvngxReplacement=*) ;;
    *)
        PROTON_OPTISCALER_CONFIG="${PROTON_OPTISCALER_CONFIG:+$PROTON_OPTISCALER_CONFIG;}FrameGen.FGInput=nvngxfg;FrameGen.FGNvngxReplacement=$ANR_NAME"
        export PROTON_OPTISCALER_CONFIG
        ;;
esac
fi
unset -f _anr_update _anr_install _anr_log
unset _anr_lockfd
scb_optipatcher
scb_opti_ini_watch   # keep the changes saved in OptiScaler's menu (lib/common.sh)
