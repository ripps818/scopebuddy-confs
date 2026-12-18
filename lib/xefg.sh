# lib/xefg.sh: logic for xefg.conf (see that file for usage and XEFG_CLEANUP).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/common.sh"
unset _scb_lib

XEFG_ROOT="${XEFG_ROOT:-$SCB_DLLS/xefg}"
XEFG_TAG="${XEFG_TAG:-}"
XEFG_CHECK_HOURS="${XEFG_CHECK_HOURS:-24}"
XEFG_SELECT="${XEFG_SELECT:-1}"   # 0: install only, pick the provider in OptiScaler's menu
XEFG_XESS_FG="${XEFG_XESS_FG:-}"
XEFG_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/xefg.log"
XEFG_NAME="dlssg-to-xefg"
XEFG_CUSTOM="${STEAM_COMPAT_DATA_PATH:-}/pfx/drive_c/windows/system32/umu/OptiScaler/custom"
XEFG_DST="$XEFG_CUSTOM/$XEFG_NAME"
_XEFG_REPO="FakeMichau/dlssg-to-xefg"

_xefg_log() { scb_log "$XEFG_LOG" xefg "$*"; }

# Download the newest release (or XEFG_TAG) into $XEFG_ROOT/pkg, checked against the SHA-256 GitHub lists.
_xefg_update() {
    scb_guard_begin
    local stamp="$XEFG_ROOT/.last_check" api json url file want tmp
    if scb_fresh "$stamp" "$XEFG_CHECK_HOURS" && [ -d "$XEFG_ROOT/pkg" ] && [ -z "$XEFG_TAG" ]; then scb_guard_end; return 0; fi
    mkdir -p "$XEFG_ROOT" || { scb_guard_end; return 1; }
    if [ -n "$XEFG_TAG" ]; then api="https://api.github.com/repos/$_XEFG_REPO/releases/tags/$XEFG_TAG"
    else api="https://api.github.com/repos/$_XEFG_REPO/releases/latest"; fi
    json=$(scb_get "$api" "Accept: application/vnd.github+json" 2>/dev/null | tr -d '\n')
    url=$(printf '%s' "$json" | grep -o 'https://[^"]*/download/[^"/]*/dlssg-to-xefg-[^"/]*\.zip' | head -n1)
    file=${url##*/}
    want=$(printf '%s' "$json" | grep -o '"name": *"'"$file"'"[^}]*"digest": *"sha256:[0-9a-f]*"' | grep -o 'sha256:[0-9a-f]*' | head -n1)
    want=${want#sha256:}
    if [ -z "$url" ] || [ -z "$want" ]; then
        _xefg_log "couldn't find a release with a checksum (tag ${XEFG_TAG:-latest}); using the cached package if any"
        scb_guard_end; return 1
    fi
    if [ "$(cat "$XEFG_ROOT/VERSION" 2>/dev/null)" = "$file" ] && [ -d "$XEFG_ROOT/pkg" ]; then
        : >"$stamp"; scb_guard_end; return 0
    fi
    tmp=$(mktemp -d "$XEFG_ROOT/.dl.XXXXXX") || { scb_guard_end; return 1; }
    _xefg_log "downloading $file"
    if ! scb_fetch "$url" "$tmp/$file" 900 || [ "$(scb_sha "$tmp/$file")" != "$want" ]; then
        _xefg_log "download or checksum failed for $file; keeping the cached package"; rm -rf "$tmp"; scb_guard_end; return 1
    fi
    mkdir -p "$tmp/x" && scb_unzip_all "$tmp/$file" "$tmp/x" || {
        _xefg_log "couldn't unpack $file; keeping the cached package"; rm -rf "$tmp"; scb_guard_end; return 1; }
    # the zip is extracted into the OptiScaler folder: it holds a custom/ folder (else treat it all as the plugin)
    if [ ! -d "$tmp/x/custom" ]; then mkdir -p "$tmp/y/custom/$XEFG_NAME" && cp -R "$tmp/x/." "$tmp/y/custom/$XEFG_NAME/" && rm -rf "$tmp/x" && mv "$tmp/y" "$tmp/x"; fi
    rm -rf "$XEFG_ROOT/pkg"; mkdir -p "$XEFG_ROOT/pkg" && mv "$tmp/x/custom" "$XEFG_ROOT/pkg/custom"
    printf '%s\n' "$file" >"$XEFG_ROOT/VERSION"; : >"$stamp"; rm -rf "$tmp"
    _xefg_log "installed $file"
    scb_guard_end
}

# Copy the package's custom/ folders into the prefix, then libxess_fg.dll next to the provider's dll.
_xefg_install() {
    local ver d dll
    ver=$(cat "$XEFG_ROOT/VERSION" 2>/dev/null)
    if [ "$(cat "$XEFG_DST/.scb-version" 2>/dev/null)" != "$ver" ]; then
        mkdir -p "$XEFG_CUSTOM" && cp -R --remove-destination --reflink=auto "$XEFG_ROOT/pkg/custom/." "$XEFG_CUSTOM/"
        mkdir -p "$XEFG_DST" && printf '%s\n' "$ver" >"$XEFG_DST/.scb-version"
        _xefg_log "copied $ver into $XEFG_CUSTOM"
    fi
    if [ -f "$XEFG_XESS_FG" ]; then
        dll=$(find "$XEFG_DST" -type f -iname '*xefg*.dll' -print -quit 2>/dev/null)
        d=${dll%/*}; [ -n "$dll" ] || d="$XEFG_DST"
        cmp -s "$XEFG_XESS_FG" "$d/libxess_fg.dll" 2>/dev/null || { cp -f "$XEFG_XESS_FG" "$d/libxess_fg.dll" && _xefg_log "copied libxess_fg.dll into $d"; }
    elif [ -z "$(find "$XEFG_DST" -type f -iname 'libxess_fg.dll' -print -quit 2>/dev/null)" ]; then
        _xefg_log "no libxess_fg.dll in the package: needs the game's own copy or XEFG_XESS_FG"
    fi
}

# Cleanup: set XEFG_CLEANUP=1 above the source line for one launch to remove the copied folder.
if [ "${XEFG_CLEANUP:-0}" = 1 ]; then
    [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && [ -f "$XEFG_DST/.scb-version" ] && rm -rf "$XEFG_DST"
    unset -f _xefg_update _xefg_install _xefg_log
    return 0 2>/dev/null || true
fi

# Proton's OptiScaler must be on (nothing is written to the game folder)
if [ -z "${PROTON_USE_OPTISCALER:-}" ]; then export PROTON_USE_OPTISCALER=1; fi

if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && scb_opti_on; then
    if command -v flock >/dev/null && mkdir -p "$XEFG_ROOT" && exec {_xefg_lockfd}>"$XEFG_ROOT/.lock"; then
        flock -w 300 "$_xefg_lockfd"
    fi
    _xefg_update
    [ -n "${_xefg_lockfd:-}" ] && exec {_xefg_lockfd}>&-
    if [ -d "$XEFG_ROOT/pkg/custom" ]; then
        _xefg_install
    else
        _xefg_log "no dlssg-to-xefg package available (offline on first use?); frame generation stays as is"
    fi
fi

# Point OptiScaler at it through Proton's config (OptiScaler.ini itself is never edited)
if [ "$XEFG_SELECT" = 1 ]; then
case "${PROTON_OPTISCALER_CONFIG:-}" in
    *FrameGen.FGNvngxReplacement=*) ;;
    *)
        PROTON_OPTISCALER_CONFIG="${PROTON_OPTISCALER_CONFIG:+$PROTON_OPTISCALER_CONFIG;}FrameGen.FGInput=nvngxfg;FrameGen.FGNvngxReplacement=$XEFG_NAME"
        export PROTON_OPTISCALER_CONFIG
        ;;
esac
fi
unset -f _xefg_update _xefg_install _xefg_log
unset _xefg_lockfd
scb_optipatcher
scb_opti_ini_watch   # keep the changes saved in OptiScaler's menu (lib/common.sh)
