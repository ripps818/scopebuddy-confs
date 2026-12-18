# lib/common.sh: helpers shared by the other lib/*.sh components. Safe to source more than once.
[ -n "${_SCB_COMMON_LOADED:-}" ] && return 0
_SCB_COMMON_LOADED=1

# Everything the confs download or install lives under this one folder (one subfolder per component).
SCB_DLLS="${SCB_DLLS:-${XDG_DATA_HOME:-$HOME/.local/share}/scopebuddy-dlls}"

# Non-Steam launchers (XIVLauncher, Heroic, ...) run games through umu-run, which sets WINEPREFIX but not
# STEAM_COMPAT_DATA_PATH. umu keeps a `pfx -> .` symlink inside the prefix, so the prefix folder itself is the compat
# dir; if WINEPREFIX already is a ".../pfx", its parent is. Only exported when pfx exists, so a first launch (no
# pfx yet) is skipped rather than creating a real pfx folder that umu would then trip over.
if [ -z "${STEAM_COMPAT_DATA_PATH:-}" ] && [ -n "${WINEPREFIX:-}" ]; then
    _scb_wp=${WINEPREFIX%/}
    if [ "${_scb_wp##*/}" = pfx ]; then export STEAM_COMPAT_DATA_PATH="${_scb_wp%/*}"
    elif [ -e "$_scb_wp/pfx" ]; then export STEAM_COMPAT_DATA_PATH="$_scb_wp"
    fi
    unset _scb_wp
fi

# ScopeBuddy sources configs with `set -eo pipefail`, so a failing command in a component would
# abort the launch. scb_guard_begin turns both off, scb_guard_end puts back what was on (nesting
# is fine). $- and shopt are read here, in the sourcing shell: a $( ) subshell reports errexit off.
_SCB_GUARD_DEPTH=0
scb_guard_begin() {
    if [ "$_SCB_GUARD_DEPTH" = 0 ]; then
        _SCB_ERREXIT=0; case $- in *e*) _SCB_ERREXIT=1 ;; esac
        _SCB_PIPEFAIL=0; shopt -qo pipefail && _SCB_PIPEFAIL=1
        set +e +o pipefail
    fi
    _SCB_GUARD_DEPTH=$((_SCB_GUARD_DEPTH + 1))
}

scb_guard_end() {
    _SCB_GUARD_DEPTH=$((_SCB_GUARD_DEPTH - 1))
    if [ "$_SCB_GUARD_DEPTH" = 0 ]; then
        [ "$_SCB_PIPEFAIL" = 1 ] && set -o pipefail
        [ "$_SCB_ERREXIT" = 1 ] && set -e
    fi
    true
}

# Close every inherited fd above 2 (except bash's own 255). Call first thing in a background subshell/job so
# it can never keep a caller's flock (the open file description) alive after the caller released it.
scb_close_fds() {
    local f n
    for f in /proc/self/fd/*; do
        n=${f##*/}
        case $n in ""|*[!0-9]*) continue ;; esac
        [ "$n" -gt 2 ] && [ "$n" != 255 ] && eval "exec $n>&-" 2>/dev/null
    done
    return 0
}

scb_log() {   # logfile tag message
    { printf '%s [%s] appid=%s %s\n' "$(date '+%F %T')" "$2" "${SteamAppId:-${SCB_APPID:-?}}" "$3" >>"$1"; } 2>/dev/null || true
}

# Steam's launch environment can break host tools (curl in particular)
scb_host() { env -u LD_PRELOAD -u LD_LIBRARY_PATH "$@"; }

# --- download window ---------------------------------------------------------------------------------
# A small progress window while scb_fetch downloads something that takes more than a moment
# (SCB_DL_POPUP_DELAY seconds, default 2; tiny files never show it). zenity or yad: progress bar with a
# percentage when the server tells the size, else pulsing. kdialog: a timed pop-up. Otherwise notify-send.
# SCB_DL_POPUP=0 turns it off. Needs a display; it is skipped silently without one.
_scb_dl_begin() {   # url dest
    _SCB_DL_PID=""; _SCB_DL_ZF=""
    [ "${SCB_DL_POPUP:-1}" = 1 ] && [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || return 0
    local url=$1 dest=$2 label tool=""
    label=${url##*/}; label=${label%%\?*}
    for tool in zenity yad kdialog notify-send; do command -v "$tool" >/dev/null 2>&1 && break; tool=""; done
    [ -n "$tool" ] || return 0
    _SCB_DL_ZF=$(mktemp 2>/dev/null) || _SCB_DL_ZF=""   # the window's own pid, so _scb_dl_end can close it too
    (
        scb_close_fds   # never hold a caller's flock
        zpid=""
        trap '[ -n "$zpid" ] && kill "$zpid" 2>/dev/null; kill $(jobs -p) 2>/dev/null; exit 0' TERM
        sleep "${SCB_DL_POPUP_DELAY:-2}" & wait $!
        # env (not scb_host) is run directly, so $! is the window's own pid, not a wrapper's
        hostenv=(env -u LD_PRELOAD -u LD_LIBRARY_PATH)
        case "$tool" in
            zenity|yad)
                local total size pct mb
                total=$(scb_host curl -sIL --max-time 10 "$url" 2>/dev/null | tr -d '\r' \
                        | awk 'tolower($1)=="content-length:" {n=$2} END {print n+0}')
                if [ "${total:-0}" -gt 0 ] 2>/dev/null; then
                    "${hostenv[@]}" "$tool" --progress --no-cancel --title="ScopeBuddy: downloading" --width=420 \
                        --text="$label" 2>/dev/null < <(
                        while :; do
                            size=$(stat -c %s "$dest" 2>/dev/null || echo 0)
                            pct=$((size * 100 / total)); [ "$pct" -gt 99 ] && pct=99
                            mb=$((size / 1048576)); echo "$pct"; echo "# $label  ($mb of $((total / 1048576)) MB)"
                            sleep 0.5
                        done) &
                else
                    "${hostenv[@]}" "$tool" --progress --pulsate --no-cancel --title="ScopeBuddy: downloading" --width=420 \
                        --text="$label" </dev/zero 2>/dev/null &
                fi
                zpid=$!
                [ -n "$_SCB_DL_ZF" ] && printf '%s' "$zpid" >"$_SCB_DL_ZF" 2>/dev/null
                wait "$zpid" ;;
            kdialog) scb_host kdialog --title "ScopeBuddy" --passivepopup "Downloading $label ..." 600 2>/dev/null ;;
            notify-send) scb_host notify-send -a ScopeBuddy -t 6000 "Downloading" "$label" 2>/dev/null ;;
        esac
    ) </dev/null >/dev/null 2>&1 &
    _SCB_DL_PID=$!
    disown "$_SCB_DL_PID" 2>/dev/null || true
}

_scb_dl_end() {
    local z=""
    [ -n "${_SCB_DL_PID:-}" ] && kill "$_SCB_DL_PID" 2>/dev/null
    [ -n "${_SCB_DL_ZF:-}" ] && { z=$(cat "$_SCB_DL_ZF" 2>/dev/null); rm -f "$_SCB_DL_ZF"; }
    [ -n "$z" ] && kill "$z" 2>/dev/null
    _SCB_DL_PID=""; _SCB_DL_ZF=""
    return 0
}

scb_fetch() {   # url dest [max-seconds]
    local rc=1
    _scb_dl_begin "$1" "$2"
    if command -v curl >/dev/null 2>&1; then scb_host curl -fsSL --retry 2 --connect-timeout 10 --max-time "${3:-900}" -o "$2" "$1" && rc=0
    elif command -v wget >/dev/null 2>&1; then scb_host wget -q -T "${3:-900}" -t 3 -O "$2" "$1" && rc=0
    fi
    _scb_dl_end
    return $rc
}

scb_get() {   # url [header]: body to stdout
    if command -v curl >/dev/null 2>&1; then scb_host curl -fsSL --connect-timeout 10 --max-time 30 ${2:+-H "$2"} "$1"
    elif command -v wget >/dev/null 2>&1; then scb_host wget -q -T 30 -O - ${2:+--header="$2"} "$1"
    else return 1; fi
}

scb_fresh() {   # stamp-file hours: touched within that many hours
    [ -f "$1" ] && [ -z "$(find "$1" -mmin +$(($2 * 60)) 2>/dev/null)" ]
}

scb_sha() { sha256sum "$1" | cut -d' ' -f1; }

# GitHub release asset: api-url name-regex -> "download-url sha256" (the digest GitHub lists for the asset).
# The api-url is a releases/latest or releases/tags/<tag> URL; needs python3.
scb_gh_asset() {
    scb_get "$1" "Accept: application/vnd.github+json" 2>/dev/null | scb_host python3 -I -c '
import sys, json, re
try:
    rel = json.load(sys.stdin)
except Exception:
    sys.exit(1)
for a in rel.get("assets", []):
    d = a.get("digest") or ""
    if re.search(sys.argv[1], a.get("name", "")) and d.startswith("sha256:"):
        print(a["browser_download_url"], d[7:])
        break
' "$2"
}

scb_unzip_one() {   # zip member dest
    if command -v unzip >/dev/null 2>&1; then scb_host unzip -p "$1" "$2" >"$3"
    elif command -v bsdtar >/dev/null 2>&1; then scb_host bsdtar -xOf "$1" "$2" >"$3"
    elif command -v python3 >/dev/null 2>&1; then scb_host python3 -I -c 'import sys,zipfile; sys.stdout.buffer.write(zipfile.ZipFile(sys.argv[1]).read(sys.argv[2]))' "$1" "$2" >"$3"
    else return 1; fi
}

scb_unzip_all() {   # zip destdir
    if command -v bsdtar >/dev/null 2>&1; then scb_host bsdtar -xf "$1" -C "$2"
    elif command -v unzip >/dev/null 2>&1; then scb_host unzip -q "$1" -d "$2"
    elif command -v python3 >/dev/null 2>&1; then scb_host python3 -I -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$1" "$2"
    else return 1; fi
}

# Proton's OptiScaler integration is on for any PROTON_USE_OPTISCALER value except off-ish ones
scb_opti_on() {
    case "${PROTON_USE_OPTISCALER:-}" in ""|0|false|no|off) return 1 ;; *) return 0 ;; esac
}

# Install/update OptiPatcher once per launch. Called by scb.conf and by every OptiScaler conf's lib, because the
# game conf often sets PROTON_USE_OPTISCALER only after scb.conf has run.
scb_optipatcher() {
    [ -n "${_SCB_OPTIPATCHER_DONE:-}" ] && return 0
    scb_opti_on || return 0
    _SCB_OPTIPATCHER_DONE=1
    scb_anticheat_warn
    source "${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/lib/optipatcher.sh" || true
}

# Anti-cheat warning: our confs never touch the game folder, but OptiScaler is still loaded into the game, and an
# anti-cheat that checks modules (Easy Anti-Cheat, BattlEye) can kick or ban you online. When the game folder has
# one, show a warning window once per game (zenity/yad/kdialog, else notify-send; it never holds the launch) and
# log it. SCB_ANTICHEAT_WARN=0 turns it off; delete $SCB_CONFIGDIR/anticheat-warned/<appid> to see it again.
scb_anticheat_warn() {
    [ "${SCB_ANTICHEAT_WARN:-1}" = 1 ] && scb_opti_on || return 0
    local gd="${STEAM_COMPAT_INSTALL_PATH:-}" cfg="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}" appid hit tool="" msg
    [ -d "$gd" ] || { declare -F SCB_GetGameDir >/dev/null && [ -n "${command:-}" ] && gd=$(SCB_GetGameDir "$command" 2>/dev/null); }
    [ -d "$gd" ] || return 0
    appid="${SteamAppId:-${SCB_APPID:-${STEAM_COMPAT_DATA_PATH##*/}}}"
    [ -e "$cfg/anticheat-warned/$appid" ] && return 0
    hit=$(find "$gd" -maxdepth 4 \( -iname 'EasyAntiCheat*' -o -iname 'start_protected_game.exe' -o -iname 'BEService*' \
          -o -iname 'BattlEye*' \) -printf '%f\n' 2>/dev/null | head -n1)
    [ -n "$hit" ] || return 0
    mkdir -p "$cfg/anticheat-warned" 2>/dev/null && : >"$cfg/anticheat-warned/$appid"
    scb_log "$cfg/anticheat.log" anticheat "found $hit in $gd"
    [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || return 0
    for tool in zenity yad kdialog notify-send; do command -v "$tool" >/dev/null 2>&1 && break; tool=""; done
    [ -n "$tool" ] || return 0
    msg="This game has an anti-cheat ($hit). OptiScaler is loaded into it; nothing is written to the game folder, but anti-cheat that checks loaded modules can still kick or ban you in online play. Use it in single-player only, or turn the OptiScaler conf off for this game."
    (
        scb_close_fds
        case "$tool" in
            zenity) scb_host zenity --warning --no-markup --timeout=60 --title="ScopeBuddy: anti-cheat found" --width=420 --text="$msg" ;;
            yad) scb_host yad --image=dialog-warning --timeout=60 --button=OK:0 --title="ScopeBuddy: anti-cheat found" --width=420 --text="$msg" ;;
            kdialog) scb_host kdialog --title "ScopeBuddy: anti-cheat found" --sorry "$msg" ;;
            *) scb_host notify-send -a ScopeBuddy -u critical "Anti-cheat found ($hit)" "$msg" ;;
        esac
    ) </dev/null >/dev/null 2>&1 &
    disown 2>/dev/null || true
    return 0
}

# Is the game's wine (the one for this Proton prefix) running? Not just any wineserver: HelixSR's shader build runs
# its own wine in a throw-away prefix, and the waiting loops below must not mistake it for the game's.
scb_wineserver_up() {
    local p v want="${STEAM_COMPAT_DATA_PATH:-}"
    [ -n "$want" ] || return 1
    want=$(readlink -f "$want" 2>/dev/null) || return 1
    for p in $(pgrep -x wineserver 2>/dev/null); do
        # exact prefix match after resolving symlinks and trailing slashes: Proton's pfx, umu's pfx -> . or the
        # prefix itself all land on the same folder; HelixSR's throw-away prefix does not
        v=$(tr '\0' '\n' </proc/"$p"/environ 2>/dev/null | sed -n 's/^WINEPREFIX=//p' | head -n1)
        [ -n "$v" ] || continue
        v=$(readlink -f "$v" 2>/dev/null)
        [ "$v" = "$want" ] || [ "$v" = "$want/pfx" ] && return 0
    done
    return 1
}

# --- Replace Proton's OptiScaler (in the prefix) with another OptiScaler build -----------------
# Nothing is written to the game folder. Proton puts its own OptiScaler in
# <prefix>/drive_c/windows/system32/umu on every launch, after the confs ran, and md5-checks its files
# before enabling it. So a background loop waits for wineserver (Proton is done by then) and keeps
# overwriting those files with the build in $1. OptiScaler.ini is never touched (Proton writes
# PROTON_OPTISCALER_CONFIG into it). SCB_UMU_EXTRA=("src-file:name-in-umu" ...) adds more root files.
scb_umu_sync() {   # build-dir umu-dir
    local src="$1" umu="$2" t f rel e
    for t in "$umu/OptiScaler.dll" "$umu/${PROTON_OPTISCALER_NAME:-dxgi.dll}"; do
        [ -f "$t" ] && ! cmp -s "$src/OptiScaler.dll" "$t" && cp -f "$src/OptiScaler.dll" "$t"
    done
    mkdir -p "$umu/OptiScaler" 2>/dev/null || return 0
    while IFS= read -r f; do
        rel=${f#"$src/"}
        [ -d "$umu/$rel" ] && rm -rf "$umu/$rel"   # a file name that an earlier version made into a folder
        cmp -s "$f" "$umu/$rel" 2>/dev/null && continue
        case $rel in */*) mkdir -p "$umu/${rel%/*}" 2>/dev/null ;; esac
        cp -f "$f" "$umu/$rel"
    done < <(find "$src/OptiScaler" "$src/shaders" -type f 2>/dev/null)
    # OptiScaler looks for the NVIDIA/nvapi DLLs in OptiScaler/; Proton keeps them one level up
    for f in nvngx_dlss nvngx_dlssd nvngx_dlssg fakenvapi; do
        [ -e "$umu/$f.dll" ] && [ ! -e "$umu/OptiScaler/$f.dll" ] && ln -sf "../$f.dll" "$umu/OptiScaler/$f.dll"
    done
    for e in ${SCB_UMU_EXTRA[@]+"${SCB_UMU_EXTRA[@]}"}; do
        [ -f "${e%%:*}" ] && ! cmp -s "${e%%:*}" "$umu/${e#*:}" && cp -f "${e%%:*}" "$umu/${e#*:}"
    done
    return 0
}

scb_umu_start() {   # build-dir seconds logfunc label [hook-function, run once with the umu dir after the first swap]
    local src="$1" secs="$2" log="$3" label="$4" hook="${5:-}"
    local umu="$STEAM_COMPAT_DATA_PATH/pfx/drive_c/windows/system32/umu"
    mkdir -p "$umu" || return 1
    "$log" "umu mode: syncing $label into $umu for up to ${secs}s (after wine starts; nothing goes in the game folder)"
    (
        scb_close_fds
        n=0; w=0; swaps=0
        while ! scb_wineserver_up && [ "$w" -lt 300 ]; do w=$((w + 1)); sleep 0.2; done
        while [ "$n" -lt $((secs * 5)) ]; do
            scb_umu_sync "$src" "$umu"
            if [ "$swaps" = 0 ] && [ -f "$umu/OptiScaler.dll" ] && cmp -s "$src/OptiScaler.dll" "$umu/OptiScaler.dll"; then
                swaps=1; "$log" "umu: $label in place after $((n / 5))s"
                [ -n "$hook" ] && "$hook" "$umu"
            fi
            # stop once wine exits so Steam doesn't wait on this loop after the game closes
            scb_wineserver_up || break
            n=$((n + 1)); sleep 0.2
        done
    ) </dev/null >/dev/null 2>&1 &
    disown 2>/dev/null || true
}

# Put the newest official OptiScaler nightly (optiscaler/OptiScaler-nightly) over Proton's own OptiScaler in the
# prefix, so a Proton whose built-in OptiScaler is the stable one (PROTON_USE_OPTISCALER=1) still gets the nightly
# features (custom/ upscalers, OptiScaler 10 layout) without PROTON_USE_OPTISCALER=nightly. Same "umu mode" swap as
# Venom/OpenNR (nothing goes in the game folder). logfunc: function that logs one line.
# SCB_NIGHTLY_TAG pins a build, SCB_NIGHTLY_CHECK_HOURS (24) sets how often GitHub is asked.
scb_opti_nightly() {   # logfunc
    local log="$1" root="${SCB_NIGHTLY_ROOT:-$SCB_DLLS/optiscaler-nightly}" pin="${SCB_NIGHTLY_TAG:-}"
    local stamp tag url sha tmp src info api="https://api.github.com/repos/optiscaler/OptiScaler-nightly/releases"
    [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] || return 0
    mkdir -p "$root" 2>/dev/null || return 1
    stamp="$root/.last_check-${pin:-latest}"
    if ! { [ -n "$pin" ] && [ -f "$root/$pin/OptiScaler.dll" ]; } && ! scb_fresh "$stamp" "${SCB_NIGHTLY_CHECK_HOURS:-24}"; then
        if command -v curl >/dev/null && command -v python3 >/dev/null; then
            if [ -n "$pin" ]; then api="$api/tags/$pin"; else api="$api?per_page=1"; fi
            info=$(scb_host curl -fsSL --connect-timeout 5 --max-time 15 "$api" | scb_host python3 -I -c '
import json, sys
r = json.load(sys.stdin)
if isinstance(r, list):
    r = r[0]
a = next(x for x in r["assets"] if x["name"].endswith(".7z"))
print(r["tag_name"], a["browser_download_url"], a.get("digest", "").removeprefix("sha256:"))' 2>/dev/null) || info=""
            read -r tag url sha <<<"$info"
            if [ -z "$tag" ]; then "$log" "nightly: couldn't look up the release"
            elif [ -f "$root/$tag/OptiScaler.dll" ]; then : >"$stamp"
            elif [ -z "$sha" ]; then "$log" "nightly: no checksum for $tag; not using it"
            else
                "$log" "nightly: downloading $tag"
                tmp=$(mktemp -d "$root/.dl.XXXXXX") && mkdir "$tmp/x" || return 1
                if ! scb_fetch "$url" "$tmp/r.7z" 600; then "$log" "nightly: download failed: $url"; rm -rf "$tmp"
                elif [ "$(scb_sha "$tmp/r.7z")" != "$sha" ]; then "$log" "nightly: checksum mismatch for $tag; not using it"; rm -rf "$tmp"
                else
                    if command -v bsdtar >/dev/null; then scb_host bsdtar -xf "$tmp/r.7z" -C "$tmp/x"
                    elif command -v 7z >/dev/null; then scb_host 7z x -y -o"$tmp/x" "$tmp/r.7z" >/dev/null
                    elif command -v 7za >/dev/null; then scb_host 7za x -y -o"$tmp/x" "$tmp/r.7z" >/dev/null
                    else false; fi 2>/dev/null
                    src=$(dirname "$(find "$tmp/x" -name OptiScaler.dll -print -quit 2>/dev/null)")
                    if [ -f "$src/OptiScaler.dll" ]; then
                        rm -rf "$root/$tag"; mv "$src" "$root/$tag" && : >"$stamp" && "$log" "nightly: installed $tag"
                        # keep the newest 2
                        find "$root" -mindepth 1 -maxdepth 1 -type d -name 'nightly-*' -printf '%f\n' | sort -V | head -n -2 \
                            | while IFS= read -r d; do rm -rf "${root:?}/$d"; done
                    else "$log" "nightly: couldn't unpack $tag (need bsdtar or 7z)"; fi
                    rm -rf "$tmp"
                fi
            fi
        else "$log" "nightly: update check needs curl and python3"; fi
    fi
    tag=${pin:-$(find "$root" -mindepth 1 -maxdepth 1 -type d -name 'nightly-*' -printf '%f\n' 2>/dev/null | sort -V | tail -n1)}
    if [ -n "$tag" ] && [ -f "$root/$tag/OptiScaler.dll" ]; then
        _SCB_UMU_LOADER=nightly
        scb_umu_start "$root/$tag" "${SCB_NIGHTLY_UMU_SECONDS:-180}" "$log" "OptiScaler $tag"
    else "$log" "nightly: no build downloaded yet"; fi
    return 0
}

# fsr-multi: staged file name (fsr-<key>.dll / dlss-<key>.dll) -> name shown in OptiScaler's upscaler
# list (OptiScaler uses the custom/ folder name as is).
scb_fm_name() {
    local k=${1##*/}; k=${k#fsr-}; k=${k#ffxvk-}; k=${k#dlss-}; k=${k%.dll}
    case "$k" in
        cyboman-exact) printf 'Cyboman Exact' ;;
        cyboman-lossy) printf 'Cyboman Lossy' ;;
        cyboman-412l-exact) printf 'Cyboman Lite Exact' ;;
        cyboman-412l-lossy) printf 'Cyboman Lite Lossy' ;;
        hlx-fsr4) printf 'HLX FSR 4' ;;
        hlx-fsr4-full) printf 'HLX FSR 4 Full' ;;
        hlx-dlss) printf 'HLX DLSS' ;;
        hlx-dlss-k) printf 'HLX DLSS K' ;;
        dittosr) printf 'DittoSR' ;;
        *) printf '%s' "$k" ;;
    esac
}

# --- keep OptiScaler's own menu changes -----------------------------------------------------------------
# Proton puts a stock OptiScaler.ini back whenever it reinstalls OptiScaler (every launch when a conf swapped
# its files: Venom, OpenNR, fsrsdk), so "Save INI" in the menu used to be lost. This background watcher
# (lib/optiscaler-ini.py) waits for wine, puts your saved changes back into the fresh ini, and notes every later
# change you save in the menu, per game, in $SCB_CONFIGDIR/optiscaler-saved/<appid>.cfg (edit or delete freely).
# A key a conf changed since your last save keeps the conf's value. SCB_KEEP_OPTI_INI=0 turns it off.
scb_opti_ini_watch() {
    [ "${SCB_KEEP_OPTI_INI:-1}" = 1 ] && [ -z "${_SCB_INI_WATCH:-}" ] && scb_opti_on \
        && [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && command -v python3 >/dev/null 2>&1 || return 0
    export _SCB_INI_WATCH=1
    local appid="${SteamAppId:-${SCB_APPID:-${STEAM_COMPAT_DATA_PATH##*/}}}"
    local store="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/optiscaler-saved"
    local lib="${BASH_SOURCE[0]%/*}" log="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/optiscaler-ini.log"
    mkdir -p "$store" 2>/dev/null || return 0
    (
        scb_close_fds
        umu="$STEAM_COMPAT_DATA_PATH/pfx/drive_c/windows/system32/umu"
        py() { scb_host python3 -I "$lib/optiscaler-ini.py" "$@"; }
        say() { scb_log "$log" optiscaler-ini "$*"; }
        w=0; while ! scb_wineserver_up && [ "$w" -lt 300 ]; do w=$((w + 1)); sleep 0.2; done
        scb_wineserver_up || exit 0
        ini=$(find "$umu" -maxdepth 2 -name OptiScaler.ini -printf '%d %p\n' 2>/dev/null | sort -n | head -n1 | cut -d' ' -f2-)
        [ -n "$ini" ] || { say "no OptiScaler.ini under $umu"; exit 0; }
        cfg="$store/$appid.cfg"; base="$store/$appid.base"; snap="$store/$appid.snap"
        # base = the ini as Proton and the confs made it, before any restore (a saved key is only put back while
        # the fresh ini still has this value, so a conf that changed it since keeps its value); snap = after the
        # restore, what the menu's changes are compared with
        py snapshot "$ini" "$base.new" 2>/dev/null || exit 0
        if [ -f "$cfg" ] && [ -f "$base" ]; then
            n=$(py restore "$ini" "$cfg" "$base" 2>/dev/null); [ "${n:-0}" -gt 0 ] && say "put $n saved setting(s) back into $ini"
        fi
        mv -f "$base.new" "$base"
        py snapshot "$ini" "$snap" 2>/dev/null
        last=$(stat -c %Y "$ini" 2>/dev/null)
        while scb_wineserver_up; do
            sleep 1
            now=$(stat -c %Y "$ini" 2>/dev/null)
            if [ -n "$now" ] && [ "$now" != "$last" ]; then
                n=$(py save "$ini" "$snap" "$cfg" 2>/dev/null); [ "${n:-0}" -gt 0 ] && say "saved $n changed setting(s) to $cfg"
                py snapshot "$ini" "$snap" 2>/dev/null
                last=$now
            fi
        done
    ) </dev/null >/dev/null 2>&1 &
    disown 2>/dev/null || true
}
