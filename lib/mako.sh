# lib/mako.sh: logic for mako.conf (see that file for usage and settings).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/common.sh"
unset _scb_lib

# ScopeBuddy sources this with `set -eo pipefail`; don't let a failure here abort the launch.
scb_guard_begin

MAKO_ROOT="${MAKO_ROOT:-$SCB_DLLS/mako}"
MAKO_TAG="${MAKO_TAG:-}"                       # pin a release (render-vX.Y.Z); default: newest render-v* release
MAKO_CHECK_HOURS="${MAKO_CHECK_HOURS:-24}"
MAKO_KEEP="${MAKO_KEEP:-2}"                    # how many downloaded versions to keep
MAKO_SYSTEM_LAUNCH="${MAKO_SYSTEM_LAUNCH:-$HOME/.local/bin/mako-launch}"   # a MAKO you installed yourself
MAKO_DISABLE_OPTI_FG="${MAKO_DISABLE_OPTI_FG:-1}"
MAKO_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/mako.log"
_MAKO_API="https://api.github.com/repos/eugeniosegala/MAKO/releases"

_mk_log() { scb_log "$MAKO_LOG" mako "$*"; }

# Print "<tag> <url> <sha256>" for the wanted Renderer release (the standalone linux archive).
_mk_lookup() {
    local api="$_MAKO_API?per_page=30"
    [ -n "$MAKO_TAG" ] && api="$_MAKO_API/tags/$MAKO_TAG"
    scb_host curl -fsSL --connect-timeout 5 --max-time 15 "$api" \
        | scb_host python3 -I -c '
import json, sys
r = json.load(sys.stdin)
if isinstance(r, dict):
    r = [r]
for x in r:                      # newest first; the repo also publishes plugin-v* (Decky) releases
    if not x["tag_name"].startswith("render-v") or x.get("prerelease") or x.get("draft"):
        continue
    for a in x["assets"]:
        if a["name"].endswith("-linux.tar.xz") and a.get("digest", "").startswith("sha256:"):
            print(x["tag_name"], a["browser_download_url"], a["digest"][7:])
            sys.exit(0)
sys.exit(1)'
}

# $MAKO_ROOT/current -> <tag> (replaced atomically; a running game keeps the files it already loaded)
_mk_select() {
    [ "$(readlink "$MAKO_ROOT/current" 2>/dev/null)" = "$1" ] && return 0
    ln -sfn "$1" "$MAKO_ROOT/.current.new" && mv -T -f "$MAKO_ROOT/.current.new" "$MAKO_ROOT/current"
}

# keep the newest $MAKO_KEEP versions (and whatever current points at); an older one may still be in use by a running game
_mk_prune() {
    local d cur n=0
    cur=$(readlink "$MAKO_ROOT/current" 2>/dev/null)
    for d in $(find "$MAKO_ROOT" -mindepth 1 -maxdepth 1 -type d -name 'render-v*' -printf '%f\n' 2>/dev/null | sort -rV); do
        n=$((n + 1))
        if [ "$n" -le "$MAKO_KEEP" ] || [ "$d" = "$cur" ]; then continue; fi
        rm -rf "${MAKO_ROOT:?}/$d"
        _mk_log "removed the old version $d"
    done
}

# Download the wanted release into $MAKO_ROOT/<tag> if it isn't there yet and point $MAKO_ROOT/current at it.
_mk_update() {
    local stamp="$MAKO_ROOT/.last_check-${MAKO_TAG:-latest}" info tag url sha tmp
    if [ -n "$MAKO_TAG" ] && [ -x "$MAKO_ROOT/$MAKO_TAG/bin/mako-launch" ]; then _mk_select "$MAKO_TAG"; return 0; fi
    if scb_fresh "$stamp" "$MAKO_CHECK_HOURS" && [ -x "$MAKO_ROOT/current/bin/mako-launch" ]; then return 0; fi
    command -v curl >/dev/null && command -v python3 >/dev/null && command -v tar >/dev/null \
        || { _mk_log "update check needs curl, python3 and tar"; return 1; }
    info=$(_mk_lookup) || { _mk_log "couldn't look up the release (tag=${MAKO_TAG:-latest})"; return 1; }
    read -r tag url sha <<<"$info"
    if [ -x "$MAKO_ROOT/$tag/bin/mako-launch" ]; then : >"$stamp"; _mk_select "$tag"; return 0; fi

    _mk_log "downloading $tag"
    tmp=$(mktemp -d "$MAKO_ROOT/.dl.XXXXXX") || return 1
    if ! scb_fetch "$url" "$tmp/r.tar.xz" 600; then
        _mk_log "download failed: $url"; rm -rf "$tmp"; return 1
    fi
    if [ -z "$sha" ] || [ "$(scb_sha "$tmp/r.tar.xz")" != "$sha" ]; then
        _mk_log "checksum mismatch for $url; not using it"; rm -rf "$tmp"; return 1
    fi
    mkdir "$tmp/x"
    if ! scb_host tar -xf "$tmp/r.tar.xz" -C "$tmp/x" 2>/dev/null; then
        _mk_log "couldn't extract $url (tar needs xz support)"; rm -rf "$tmp"; return 1
    fi
    # the archive is a ready prefix: bin/, lib/, lib32/, share/mako-render/vulkan/... (mako-launch finds the rest relative to itself)
    if [ ! -x "$tmp/x/bin/mako-launch" ] || [ ! -f "$tmp/x/lib/libmako-render.so" ] \
        || [ ! -f "$tmp/x/share/mako-render/vulkan/implicit_layer.d/VkLayer_MAKO_render.json" ]; then
        _mk_log "unexpected layout in $url (changed upstream?)"; rm -rf "$tmp"; return 1
    fi
    rm -rf "${MAKO_ROOT:?}/$tag"
    mv "$tmp/x" "$MAKO_ROOT/$tag" && rm -rf "$tmp"
    : >"$stamp"
    _mk_log "installed $tag into $MAKO_ROOT/$tag (nothing outside it was touched)"
    _mk_select "$tag"
    _mk_prune
}

# Which mako-launch to use: MAKO_LAUNCH if you set it, else our managed copy, else one you installed yourself
if [ -z "${MAKO_LAUNCH:-}" ]; then
    mkdir -p "$MAKO_ROOT" 2>/dev/null || true
    if command -v flock >/dev/null && exec {_mk_lockfd}>"$MAKO_ROOT/.lock"; then
        flock -w 300 "$_mk_lockfd"
    fi
    _mk_update || true
    [ -n "${_mk_lockfd:-}" ] && exec {_mk_lockfd}>&-
    if [ -x "$MAKO_ROOT/current/bin/mako-launch" ]; then
        MAKO_LAUNCH="$MAKO_ROOT/current/bin/mako-launch"
    elif [ -x "$MAKO_SYSTEM_LAUNCH" ]; then
        MAKO_LAUNCH="$MAKO_SYSTEM_LAUNCH"; _mk_log "no managed copy yet; using your own install at $MAKO_SYSTEM_LAUNCH"
    fi
fi

if [ -z "${MAKO_LAUNCH:-}" ] || [ ! -x "$MAKO_LAUNCH" ]; then
    _mk_log "no mako-launch (the download failed and none is installed at $MAKO_SYSTEM_LAUNCH); nothing done"
else
    # OptiScaler and Venom read the same keys (Proton writes PROTON_OPTISCALER_CONFIG into OptiScaler.ini).
    # Later opti_config values win, so source mako.conf after the other confs.
    if [ "$MAKO_DISABLE_OPTI_FG" = 1 ] && declare -F opti_config >/dev/null; then
        opti_config FrameGen.Enabled=false FrameGen.FGInput=nofg FrameGen.FGOutput=nofg
        _mk_log "OptiScaler/Venom frame generation turned off (MAKO does it)"
    fi
    # wrap the game command once (mako-launch passes the rest through)
    case "${command:-}" in
        "$MAKO_ROOT/"*"/mako-launch "*|"$MAKO_SYSTEM_LAUNCH "*|mako-launch\ *) ;;
        "") _mk_log "no \$command to wrap (not run through scb?)" ;;
        *) command="$MAKO_LAUNCH -- $command"; _mk_log "wrapped the game command in $MAKO_LAUNCH" ;;
    esac
fi

unset -f _mk_log _mk_lookup _mk_update _mk_select _mk_prune
unset _mk_lockfd
scb_guard_end
