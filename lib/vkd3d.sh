# lib/vkd3d.sh: logic for vkd3d.conf (see that file for usage and settings).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/common.sh"
unset _scb_lib

# The RDNA3 WMMA workaround (mlfg.conf) needs the FP8 emulation that Proton's own vkd3d-proton is built with; upstream
# releases leave it out, which silently drops FSR 4 frame generation to FSR 3.1. So with it on, Proton's copy stays.
_vk_wmma=""
case "${DXIL_SPIRV_CONFIG:-}" in *wmma_rdna3_workaround*) _vk_wmma=1 ;; esac

# Sourced twice in one launch (a game conf and a bundle): the second run does nothing, unless the workaround was
# turned on after the first one swapped the DLLs (mlfg.conf sources this again for that): then it undoes the swap.
if [ -n "${_SCB_VKD3D_DONE:-}" ]; then
    if [ -z "$_vk_wmma" ] || [ "$_SCB_VKD3D_DONE" = off ]; then unset _vk_wmma; return 0; fi
    [ -n "${_SCB_VKD3D_PID:-}" ] && kill "$_SCB_VKD3D_PID" 2>/dev/null || true   # it would swap them again once wine is up
    unset _SCB_VKD3D_PID
fi
_SCB_VKD3D_DONE=1

# ScopeBuddy sources this with `set -eo pipefail`; don't let a failure here abort the launch.
scb_guard_begin

VKD3D_ROOT="${VKD3D_ROOT:-$SCB_DLLS/vkd3d}"
VKD3D_MODE="${VKD3D_MODE:-on}"                 # on | off (off puts Proton's own copies back)
VKD3D_TAG="${VKD3D_TAG:-}"                     # pin a release (v3.1); default: newest
VKD3D_CHECK_HOURS="${VKD3D_CHECK_HOURS:-24}"
VKD3D_KEEP="${VKD3D_KEEP:-2}"
VKD3D_OVERRIDE="${VKD3D_OVERRIDE:-1}"          # add d3d12,d3d12core=n,b to WINEDLLOVERRIDES
VKD3D_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/vkd3d.log"
_VKD3D_API="https://api.github.com/repos/HansKristian-Work/vkd3d-proton/releases"

_vk_log() { scb_log "$VKD3D_LOG" vkd3d "$*"; }

if [ -n "$_vk_wmma" ] && [ "$VKD3D_MODE" != off ]; then
    VKD3D_MODE=off
    _vk_log "wmma_rdna3_workaround is on: using Proton's own vkd3d-proton (upstream has no FP8 emulation)"
fi
[ "$VKD3D_MODE" = off ] && _SCB_VKD3D_DONE=off

# Print "<tag> <url> <sha256>" for the wanted release (the .tar.zst with the DLLs).
_vk_lookup() {
    local api="$_VKD3D_API?per_page=10"
    [ -n "$VKD3D_TAG" ] && api="$_VKD3D_API/tags/$VKD3D_TAG"
    scb_host curl -fsSL --connect-timeout 5 --max-time 15 "$api" \
        | scb_host python3 -I -c '
import json, sys
r = json.load(sys.stdin)
if isinstance(r, dict):
    r = [r]
for x in r:
    if x.get("prerelease") or x.get("draft"):
        continue
    for a in x["assets"]:
        if a["name"].endswith(".tar.zst") and a.get("digest", "").startswith("sha256:"):
            print(x["tag_name"], a["browser_download_url"], a["digest"][7:])
            sys.exit(0)
sys.exit(1)'
}

_vk_select() {   # $VKD3D_ROOT/current -> <tag>
    [ "$(readlink "$VKD3D_ROOT/current" 2>/dev/null)" = "$1" ] && return 0
    ln -sfn "$1" "$VKD3D_ROOT/.current.new" && mv -T -f "$VKD3D_ROOT/.current.new" "$VKD3D_ROOT/current"
}

_vk_prune() {   # keep the newest $VKD3D_KEEP versions and whatever current points at
    local d cur n=0
    cur=$(readlink "$VKD3D_ROOT/current" 2>/dev/null)
    for d in $(find "$VKD3D_ROOT" -mindepth 1 -maxdepth 1 -type d -name 'v*' -printf '%f\n' 2>/dev/null | sort -rV); do
        n=$((n + 1))
        if [ "$n" -le "$VKD3D_KEEP" ] || [ "$d" = "$cur" ]; then continue; fi
        rm -rf "${VKD3D_ROOT:?}/$d"
        _vk_log "removed the old version $d"
    done
}

_vk_ok() { [ -f "$VKD3D_ROOT/$1/x64/d3d12.dll" ] && [ -f "$VKD3D_ROOT/$1/x64/d3d12core.dll" ]; }

_vk_update() {
    local stamp="$VKD3D_ROOT/.last_check-${VKD3D_TAG:-latest}" info tag url sha tmp
    if [ -n "$VKD3D_TAG" ] && _vk_ok "$VKD3D_TAG"; then _vk_select "$VKD3D_TAG"; return 0; fi
    if scb_fresh "$stamp" "$VKD3D_CHECK_HOURS" && _vk_ok current; then return 0; fi
    command -v curl >/dev/null && command -v python3 >/dev/null && command -v tar >/dev/null \
        || { _vk_log "update check needs curl, python3 and tar"; return 1; }
    info=$(_vk_lookup) || { _vk_log "couldn't look up the release (tag=${VKD3D_TAG:-latest})"; return 1; }
    read -r tag url sha <<<"$info"
    if _vk_ok "$tag"; then : >"$stamp"; _vk_select "$tag"; return 0; fi

    _vk_log "downloading vkd3d-proton $tag"
    tmp=$(mktemp -d "$VKD3D_ROOT/.dl.XXXXXX") || return 1
    if ! scb_fetch "$url" "$tmp/r.tar.zst" 300; then
        _vk_log "download failed: $url"; rm -rf "$tmp"; return 1
    fi
    if [ -z "$sha" ] || [ "$(scb_sha "$tmp/r.tar.zst")" != "$sha" ]; then
        _vk_log "checksum mismatch for $url; not using it"; rm -rf "$tmp"; return 1
    fi
    mkdir "$tmp/x"
    if ! scb_host tar -xf "$tmp/r.tar.zst" -C "$tmp/x" 2>/dev/null; then
        _vk_log "couldn't extract $url (tar needs zstd support)"; rm -rf "$tmp"; return 1
    fi
    # the archive holds vkd3d-proton-<tag>/{x64,x86}/{d3d12,d3d12core}.dll
    local top
    top=$(find "$tmp/x" -mindepth 1 -maxdepth 1 -type d | head -n1)
    if [ -z "$top" ] || [ ! -f "$top/x64/d3d12.dll" ] || [ ! -f "$top/x64/d3d12core.dll" ]; then
        _vk_log "unexpected layout in $url (changed upstream?)"; rm -rf "$tmp"; return 1
    fi
    rm -rf "${VKD3D_ROOT:?}/$tag"
    mkdir "$VKD3D_ROOT/$tag" && mv "$top/x64" "$VKD3D_ROOT/$tag/x64" && { [ ! -d "$top/x86" ] || mv "$top/x86" "$VKD3D_ROOT/$tag/x86"; }
    rm -rf "$tmp"
    : >"$stamp"
    _vk_log "installed vkd3d-proton $tag into $VKD3D_ROOT/$tag"
    _vk_select "$tag"
    _vk_prune
}

# Is this file one of ours (any downloaded version)? Otherwise it is Proton's own copy, which gets backed up.
_vk_ours() {   # arch name dst
    local d
    for d in "$VKD3D_ROOT"/v*/"$1/$2.dll"; do [ -f "$d" ] && cmp -s "$d" "$3" && return 0; done
    return 1
}

# Put the downloaded DLLs into the prefix's system32 (64 bit) and syswow64 (32 bit). Each file is copied next to
# its target and renamed into place, so a running game keeps the file it has mapped. Proton's own copy is kept as
# <name>.dll.scb-orig. Proton puts its copy back when its version changes, so this runs again after wine starts.
_vk_sync() {
    local pfx="${STEAM_COMPAT_DATA_PATH:-}/pfx/drive_c/windows" src="$VKD3D_ROOT/current" a dir dst f n=0
    [ -d "$pfx/system32" ] || return 0
    for a in x64:system32 x86:syswow64; do
        dir="$pfx/${a#*:}"; [ -d "$dir" ] || continue
        for f in d3d12 d3d12core; do
            dst="$dir/$f.dll"
            [ -f "$src/${a%%:*}/$f.dll" ] || continue
            if [ "$VKD3D_MODE" = off ]; then
                if [ -f "$dst.scb-orig" ]; then mv -f "$dst.scb-orig" "$dst" && n=$((n + 1))
                elif [ -f "$dst" ] && _vk_ours "${a%%:*}" "$f" "$dst"; then _vk_log "no Proton copy kept to put back for $dst"; fi
                continue
            fi
            cmp -s "$src/${a%%:*}/$f.dll" "$dst" 2>/dev/null && continue
            if [ -f "$dst" ] && ! _vk_ours "${a%%:*}" "$f" "$dst"; then cp -p "$dst" "$dst.scb-orig" 2>/dev/null; fi
            if cp -f "$src/${a%%:*}/$f.dll" "$dst.scb-new" 2>/dev/null && mv -f "$dst.scb-new" "$dst"; then n=$((n + 1))
            else rm -f "$dst.scb-new"; fi
        done
    done
    [ "$n" -gt 0 ] && _vk_log "$([ "$VKD3D_MODE" = off ] && echo restored || echo updated) $n file(s) in $pfx ($(readlink "$src" 2>/dev/null))"
    return 0
}

if [ -z "${STEAM_COMPAT_DATA_PATH:-}" ] || [ ! -d "$STEAM_COMPAT_DATA_PATH/pfx/drive_c/windows/system32" ]; then
    _vk_log "no Proton prefix (STEAM_COMPAT_DATA_PATH unset or no pfx yet); nothing done"
else
    mkdir -p "$VKD3D_ROOT" 2>/dev/null || true
    if command -v flock >/dev/null && exec {_vk_lockfd}>"$VKD3D_ROOT/.lock"; then
        flock -w 300 "$_vk_lockfd"
    fi
    if [ "$VKD3D_MODE" = off ]; then _vk_ok current && _vk_sync
    else _vk_update || true; fi
    [ -n "${_vk_lockfd:-}" ] && exec {_vk_lockfd}>&-
    if [ "$VKD3D_MODE" != off ] && _vk_ok current; then
        _vk_sync
        if [ "$VKD3D_OVERRIDE" = 1 ]; then
            case ";${WINEDLLOVERRIDES:-};" in *d3d12core*) ;; *) export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}d3d12,d3d12core=n,b" ;; esac
        fi
        # Proton may put its own copies back after this ran (first launch after a Proton update): check once more when wine is up
        (
            scb_close_fds
            w=0; while ! scb_wineserver_up && [ "$w" -lt 300 ]; do w=$((w + 1)); sleep 0.2; done
            scb_wineserver_up && _vk_sync
        ) </dev/null >/dev/null 2>&1 &
        _SCB_VKD3D_PID=$!
        disown 2>/dev/null || true
    fi
fi

unset -f _vk_log _vk_lookup _vk_select _vk_prune _vk_ok _vk_update _vk_ours _vk_sync
unset _vk_lockfd _vk_wmma
scb_guard_end
