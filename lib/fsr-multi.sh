# lib/fsr-multi.sh: logic for fsr-multi.conf (see that file for usage and settings).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/common.sh"
source "$_scb_lib/cyboman-release.sh"
unset _scb_lib

# Already did the work in this launch (venom.conf bundles this, and a conf may source it too): don't run it, or
# queue on its own lock, a second time. Set below, only once the update actually ran.
[ -n "${_SCB_FSRMULTI_DONE:-}" ] && return 0

# low latency layer off by default (OptiScaler converts Reflex to Anti-Lag itself); LOW_LATENCY_LAYER=1 turns it on
export LOW_LATENCY_LAYER="${LOW_LATENCY_LAYER:-0}"

# ScopeBuddy sources this with `set -eo pipefail`; don't let a failure here abort the launch.
scb_guard_begin

FSRMULTI_SRC="$SCB_DLLS/fsr-multi"
FSRMULTI_DST="${STEAM_COMPAT_DATA_PATH:-}/pfx/drive_c/windows/system32/umu/OptiScaler/custom"
FSRMULTI_TARGET="${FSR4_DLL_TARGET:-rx7000}"
FSRMULTI_CYBOMAN="${FSRMULTI_CYBOMAN:-1}"
FSRMULTI_HELIXSR="${FSRMULTI_HELIXSR:-1}"
FSRMULTI_HX_BUILD="${FSRMULTI_HX_BUILD:-1}"
FSRMULTI_HX_WAIT="${FSRMULTI_HX_WAIT:-1}"   # 1: hold the game start with a window (with Cancel) while the HLX build runs
FSRMULTI_DITTOSR="${FSRMULTI_DITTOSR:-1}"
FSRMULTI_HX_K="${FSRMULTI_HX_K:-1}"
FSRMULTI_NIGHTLY="${FSRMULTI_NIGHTLY:-1}"           # 1: with a Proton whose OptiScaler is the stable one, swap in the official nightly
FSRMULTI_HX_FG="${FSRMULTI_HX_FG:-1}"             # install HelixSR frame generation (OptiScaler custom FG provider)
FSRMULTI_HX_FG_SELECT="${FSRMULTI_HX_FG_SELECT:-0}"   # 1: also make it the selected FG provider
FSRMULTI_CHECK_HOURS="${FSRMULTI_CHECK_HOURS:-24}"
FSRMULTI_HX_ROOT="${HELIXSR_ROOT:-$SCB_DLLS/helixsr}"
FSRMULTI_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/fsr-multi.log"

_fm_log() { scb_log "$FSRMULTI_LOG" fsr-multi "$1"; }

# --- cyboman: newest dll-* release -> $FSRMULTI_SRC/fsr-cyboman-<variant>.dll -------------------------
_fm_cyboman_update() {
    local stamp="$FSRMULTI_SRC/.cyboman-check" tag prefix asset tmp sums want got v member key name n=0
    scb_fresh "$stamp" "$FSRMULTI_CHECK_HOURS" && return 0
    tag=$(scb_cyboman_tag)
    [ -n "$tag" ] || { _fm_log "cyboman: couldn't look up the latest release"; return 1; }
    if [ "$(cat "$FSRMULTI_SRC/cyboman.tag" 2>/dev/null)" = "$tag $FSRMULTI_TARGET" ]; then : >"$stamp"; return 0; fi
    prefix=$(scb_cyboman_prefix "$FSRMULTI_TARGET") || { _fm_log "cyboman: unknown FSR4_DLL_TARGET='$FSRMULTI_TARGET'"; return 1; }
    tmp=$(mktemp -d "$FSRMULTI_SRC/.dl.XXXXXX") || { _fm_log "cyboman: couldn't create a temp dir"; return 1; }
    sums="$tmp/SHA256SUMS"
    if ! scb_fetch "$_CYBOMAN_GH/releases/download/$tag/SHA256SUMS" "$sums"; then
        _fm_log "cyboman: download failed ($tag/SHA256SUMS)"; rm -rf "$tmp"; return 1
    fi
    asset=$(scb_cyboman_asset "$sums" "$prefix")
    [ -n "$asset" ] && _fm_log "cyboman: downloading $asset from $tag"
    if [ -z "$asset" ] || ! scb_fetch "$_CYBOMAN_GH/releases/download/$tag/$asset" "$tmp/$asset"; then
        _fm_log "cyboman: download failed ($tag/${asset:-no matching zip})"; rm -rf "$tmp"; return 1
    fi
    want=$(awk -v f="$asset" '$2==f{print $1}' "$sums"); got=$(scb_sha "$tmp/$asset")
    if [ -z "$want" ] || [ "$want" != "$got" ]; then
        _fm_log "cyboman: checksum mismatch for $asset; not using it"; rm -rf "$tmp"; return 1
    fi
    for v in exact lossy 4.1.2l-exact 4.1.2l-lossy; do
        member="$v/amd_fidelityfx_upscaler_dx12.dll"; key="$FSRMULTI_TARGET/$member"
        want=$(awk -v f="$key" '$2==f{print $1}' "$sums")
        [ -n "$want" ] || continue                       # older releases lack some variants
        scb_unzip_one "$tmp/$asset" "$member" "$tmp/$v.dll" 2>/dev/null
        if [ -s "$tmp/$v.dll" ] && [ "$(scb_sha "$tmp/$v.dll")" = "$want" ]; then
            name="fsr-cyboman-${v//./}.dll"
            mv -f "$tmp/$v.dll" "$FSRMULTI_SRC/$name" && n=$((n + 1))
        else
            _fm_log "cyboman: couldn't extract or verify $key; skipped"
        fi
    done
    rm -rf "$tmp"
    if [ "$n" -gt 0 ]; then
        printf '%s %s\n' "$tag" "$FSRMULTI_TARGET" >"$FSRMULTI_SRC/cyboman.tag"; : >"$stamp"
        _fm_log "cyboman: installed $n builds from $tag ($FSRMULTI_TARGET, sha256 ok)"
    fi
}

# --- DittoSR (Vancete/DittoSR): newest release -> fsr-dittosr.dll (DX12), ffxvk-dittosr.dll (Vulkan) --------
# The zip has no checksum file; GitHub's own sha256 of the asset is used.
_fm_dittosr_update() {
    local stamp="$FSRMULTI_SRC/.dittosr-check" info tag url sha tmp zip="DittoSR.zip"
    scb_fresh "$stamp" "$FSRMULTI_CHECK_HOURS" && return 0
    command -v python3 >/dev/null || { _fm_log "dittosr: needs python3 to look up the latest release"; return 1; }
    info=$(scb_host curl -fsSL --connect-timeout 5 --max-time 15 \
           "https://api.github.com/repos/Vancete/DittoSR/releases/latest" \
         | scb_host python3 -I -c '
import json, sys
r = json.load(sys.stdin)
a = next(x for x in r["assets"] if x["name"] == "DittoSR.zip")
print(r["tag_name"], a["browser_download_url"], a["digest"].removeprefix("sha256:"))') \
        || { _fm_log "dittosr: couldn't look up the latest release"; return 1; }
    read -r tag url sha <<<"$info"
    if [ "$(cat "$FSRMULTI_SRC/dittosr.tag" 2>/dev/null)" = "$tag" ]; then : >"$stamp"; return 0; fi
    tmp=$(mktemp -d "$FSRMULTI_SRC/.dl.XXXXXX") || { _fm_log "dittosr: couldn't create a temp dir"; return 1; }
    _fm_log "dittosr: downloading $tag"
    if ! scb_fetch "$url" "$tmp/$zip"; then _fm_log "dittosr: download failed ($url)"; rm -rf "$tmp"; return 1; fi
    if [ -z "$sha" ] || [ "$(scb_sha "$tmp/$zip")" != "$sha" ]; then
        _fm_log "dittosr: checksum mismatch for $zip; not using it"; rm -rf "$tmp"; return 1
    fi
    scb_unzip_one "$tmp/$zip" DittoSR/build/amd_fidelityfx_dx12.dll "$tmp/dx12.dll" 2>/dev/null
    scb_unzip_one "$tmp/$zip" DittoSR/build/amd_fidelityfx_vk.dll "$tmp/vk.dll" 2>/dev/null
    scb_unzip_one "$tmp/$zip" DittoSR/dittosr.ini "$tmp/dittosr.ini" 2>/dev/null
    if [ ! -s "$tmp/dx12.dll" ] || [ ! -s "$tmp/vk.dll" ]; then
        _fm_log "dittosr: no DLLs in $zip (layout changed?)"; rm -rf "$tmp"; return 1
    fi
    mv -f "$tmp/dx12.dll" "$FSRMULTI_SRC/fsr-dittosr.dll" && mv -f "$tmp/vk.dll" "$FSRMULTI_SRC/ffxvk-dittosr.dll" || { rm -rf "$tmp"; return 1; }
    if [ -s "$tmp/dittosr.ini" ]; then
        cp -f "$tmp/dittosr.ini" "$FSRMULTI_SRC/fsr-dittosr.ini"; cp -f "$tmp/dittosr.ini" "$FSRMULTI_SRC/ffxvk-dittosr.ini"
    fi
    printf '%s\n' "$tag" >"$FSRMULTI_SRC/dittosr.tag"; : >"$stamp"; rm -rf "$tmp"
    _fm_log "dittosr: installed $tag"
}

# --- HelixSR: newest release (pre-releases too) -> $FSRMULTI_HX_ROOT/<tag>, then staged here -------------
_fm_helixsr_update() {
    local stamp="$FSRMULTI_HX_ROOT/.fsrmulti-check" info tag url sumsurl tmp src zip want got
    scb_fresh "$stamp" "$FSRMULTI_CHECK_HOURS" && return 0
    command -v python3 >/dev/null || { _fm_log "helixsr: needs python3 to look up the latest release"; return 1; }
    info=$(scb_host curl -fsSL --connect-timeout 5 --max-time 15 \
           "https://api.github.com/repos/lonewolf0622/HelixSR/releases?per_page=1" \
         | scb_host python3 -I -c '
import json, sys
r = json.load(sys.stdin)[0]
a = {x["name"]: x["browser_download_url"] for x in r["assets"]}
z = next(n for n in a if n.startswith("HelixSR-") and n.endswith(".zip"))
print(r["tag_name"], a[z], a["SHA256SUMS.txt"])') \
        || { _fm_log "helixsr: couldn't look up the latest release"; return 1; }
    read -r tag url sumsurl <<<"$info"
    mkdir -p "$FSRMULTI_HX_ROOT" || return 1
    if [ -d "$FSRMULTI_HX_ROOT/$tag" ]; then : >"$stamp"; return 0; fi
    tmp=$(mktemp -d "$FSRMULTI_HX_ROOT/.dl.XXXXXX") || { _fm_log "helixsr: couldn't create a temp dir"; return 1; }
    zip="${url##*/}"
    _fm_log "helixsr: downloading $zip"
    echo "fsr-multi: downloading HelixSR $tag (about 200 MB)..."
    if ! scb_fetch "$sumsurl" "$tmp/SHA256SUMS" || ! scb_fetch "$url" "$tmp/$zip"; then
        _fm_log "helixsr: download failed ($url)"; rm -rf "$tmp"; return 1
    fi
    want=$(awk -v f="$zip" '$2==f{print $1}' "$tmp/SHA256SUMS"); got=$(scb_sha "$tmp/$zip")
    if [ -z "$want" ] || [ "$want" != "$got" ]; then
        _fm_log "helixsr: checksum mismatch for $zip; not using it"; rm -rf "$tmp"; return 1
    fi
    mkdir "$tmp/x" && scb_unzip_all "$tmp/$zip" "$tmp/x" 2>/dev/null
    src=$(dirname "$(find "$tmp/x" -path '*/HLX-FSR4/amd_fidelityfx_upscaler_dx12.dll' -print -quit 2>/dev/null)" 2>/dev/null)
    src=${src%/HLX-FSR4}
    if [ ! -f "$src/HLX-FSR4/amd_fidelityfx_upscaler_dx12.dll" ]; then
        _fm_log "helixsr: no HLX-FSR4 DLL in $zip (layout changed?)"; rm -rf "$tmp"; return 1
    fi
    cp -f "$tmp/SHA256SUMS" "$src/.SHA256SUMS" 2>/dev/null
    if mv "$src" "$FSRMULTI_HX_ROOT/$tag"; then
        : >"$stamp"; rm -rf "$tmp"
        _fm_log "helixsr: installed $tag"
    else
        _fm_log "helixsr: couldn't move $tag into $FSRMULTI_HX_ROOT"; rm -rf "$tmp"; return 1
    fi
}

# Is a build of this HelixSR folder running (or just started)?
_fm_hx_alive() {   # dir
    pgrep -f "$1/helixsr-setup.sh" >/dev/null 2>&1 || pgrep -f "$1/setup/helixsr_setup.py" >/dev/null 2>&1 \
        || { [ -d "$1/.fsrmulti-build" ] && [ -z "$(find "$1/.fsrmulti-build" -maxdepth 0 -mmin +0.4 2>/dev/null)" ]; }
}

# Build HLX DLSS's network in the background (once per HelixSR version), from the DLSS 310.7.0 DLL that
# Proton-CachyOS already cached in ~/.cache/protonfixes/upscalers (so no NVIDIA download or prompt). Runs
# helixsr-setup.sh --no-fg with stdin closed: every other question is answered no, so it installs into no
# game. Takes several minutes, niced; the DLL shows up as the hlx-dlss entry from the next launch on.
_fm_helixsr_build() {   # dir
    local dir="$1" lock="$1/.fsrmulti-build" nv tmpdll kflag=""
    [ "$FSRMULTI_HX_K" = 1 ] && kflag=--preset-k      # also build Preset K (many more minutes)
    [ "$FSRMULTI_HX_BUILD" = 1 ] || return 0
    # HelixSR 3.3.0's setup script tests the status text "network=1 fg=0 hlx=1 k=0" with the pattern *k=1*, which also
    # matches "networ-k=1": it always believes Preset K is built and never builds it (and prints "Preset K is ready").
    # Fix the pattern in our downloaded copy; a build that was skipped because of it is allowed to run again.
    if [ -f "$dir/helixsr-setup.sh" ] && grep -q '\*k=1\*)' "$dir/helixsr-setup.sh"; then
        sed -i 's/\*k=1\*)/*" k=1"*)/g' "$dir/helixsr-setup.sh" \
            && { rm -f "$dir/.fsrmulti-build.done"; _fm_log "hlx-dlss-k: fixed the 'k=1' check in HelixSR's helixsr-setup.sh (it matched network=1, so Preset K was never built)"; }
    fi
    if _fm_hx_alive "$dir"; then
        _fm_log "hlx-dlss: the build is still running (log: $dir/fsr-multi-build.log)"; _FM_HX_WAIT="$dir"; return 0
    fi
    # a build that ended in the last 6 hours isn't started again (a build that fails would otherwise hold every launch)
    if [ -f "$dir/.fsrmulti-build.done" ] && [ -n "$(find "$dir/.fsrmulti-build.done" -mmin -360 2>/dev/null)" ]; then
        _fm_log "hlx-dlss: the last build ended with exit $(cat "$dir/.fsrmulti-build.done") less than 6 hours ago (log: $dir/fsr-multi-build.log); not retrying yet, delete $dir/.fsrmulti-build.done to retry"
        return 0
    fi
    # a lock without a running build is left over from one that died; a few seconds of grace for one just started
    if [ -d "$lock" ] && [ -n "$(find "$lock" -maxdepth 0 -mmin +0.4 2>/dev/null)" ]; then rmdir "$lock" 2>/dev/null; fi
    mkdir "$lock" 2>/dev/null || { _FM_HX_WAIT="$dir"; return 0; }
    nv=$(ls -1 "$HOME"/.cache/protonfixes/upscalers/dlss_v310.7.0.0_*.xz 2>/dev/null | head -n1)
    if [ -z "$nv" ] || ! command -v xz >/dev/null; then
        rmdir "$lock"; _fm_log "hlx-dlss: no cached DLSS 310.7.0.0 (or no xz); run $dir/helixsr-setup.sh by hand"; return 0
    fi
    tmpdll="$dir/.nvngx_dlss.dll"
    if ! xz -dc "$nv" >"$tmpdll" 2>/dev/null || [ ! -s "$tmpdll" ]; then
        rm -f "$tmpdll"; rmdir "$lock"; _fm_log "hlx-dlss: couldn't unpack $nv"; return 0
    fi
    _fm_log "hlx-dlss: building the network in the background (log: $dir/fsr-multi-build.log)"
    command -v notify-send >/dev/null 2>&1 && [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] && scb_host notify-send -a ScopeBuddy -t 8000 "Building HLX DLSS" "Running in the background for several minutes; HLX DLSS shows up on a later launch." 2>/dev/null
    # The job must outlive the game: Steam (or systemd, for the game's scope) cleans up everything the launch
    # started, even setsid'd processes, which is how an earlier build died halfway. So it goes into its own
    # transient user unit (systemd-run); without systemd it falls back to a new session. It logs how it ended.
    rm -f "$dir/.fsrmulti-build.done"; _FM_HX_WAIT="$dir"
    local job='cd "$1" || exit 1
        ./helixsr-setup.sh --no-fg ${5:+"$5"} --dlss "$2" </dev/null >"$1/fsr-multi-build.log" 2>&1; rc=$?
        rm -f "$2"; printf "%s" "$rc" >"$1/.fsrmulti-build.done"; rmdir "$3" 2>/dev/null
        printf "%s [fsr-multi] build finished, exit %s (log: %s)\n" "$(date "+%F %T")" "$rc" "$1/fsr-multi-build.log" >>"$4"
        grep -i "preset k\|was not built\|not in this package\|error\|no proton" "$1/fsr-multi-build.log" | tail -4 | while IFS= read -r l; do
            printf "%s [fsr-multi]   setup says: %s\n" "$(date "+%F %T")" "$l" >>"$4"; done'
    # (in a subshell that closes every inherited fd first, so the job can't hold the caller's lock)
    if command -v systemd-run >/dev/null 2>&1 \
       && ( scb_close_fds; scb_host systemd-run --user --quiet --collect --description="ScopeBuddy: HLX DLSS build" -p Nice=10 \
            --setenv=PATH --setenv=HOME --setenv=XDG_RUNTIME_DIR --setenv=XDG_CACHE_HOME --setenv=XDG_DATA_HOME \
            bash -c "$job" _ "$dir" "$tmpdll" "$lock" "$FSRMULTI_LOG" "$kflag" </dev/null >/dev/null 2>&1 ); then
        _fm_log "hlx-dlss: started as a systemd user unit (journalctl --user -u 'run-*' / the build log)"
    else
        ( scb_close_fds; scb_host setsid nice -n 10 bash -c "$job" _ "$dir" "$tmpdll" "$lock" "$FSRMULTI_LOG" "$kflag" ) </dev/null >/dev/null 2>&1 &
    fi
    disown 2>/dev/null || true
}

# Hold the game start while the HLX build runs, with a window that has a Cancel button: Cancel (or no window
# tool / display) lets the game start now and the build carries on in the background (it resumes from its cache).
_fm_helixsr_wait() {   # dir
    local dir="$1" done="$1/.fsrmulti-build.done" tool="" t0=$SECONDS rc el tot dn pct
    [ -n "$1" ] || return 0
    [ "$FSRMULTI_HX_WAIT" = 1 ] && [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || return 0
    for tool in zenity yad; do command -v "$tool" >/dev/null 2>&1 && break; tool=""; done
    [ -n "$tool" ] || { _fm_log "hlx-dlss: no zenity/yad to show the build window; the game starts now, the build goes on in the background"; return 0; }
    local text="Building HLX DLSS (and Preset K) for the first time. This takes several minutes.
Cancel starts the game now; the build keeps going in the background and HLX DLSS shows up on a later launch."
    local extra=(); [ "$tool" = yad ] && extra=(--button="Start the game now:1")
    local log="$dir/fsr-multi-build.log" mode=(--pulsate)
    # Preset K alone (the network is built): the setup lists every shader ("... 'translated': True") and prints
    # "<name> compiled|cached" for each, so a real percentage is possible
    [ -n "${_FM_HX_KONLY:-}" ] && mode=()
    { scb_close_fds
      while [ ! -f "$done" ] && _fm_hx_alive "$dir"; do
          el="Elapsed: $(( (SECONDS - t0) / 60 )) min $(( (SECONDS - t0) % 60 )) s"
          if [ -n "${_FM_HX_KONLY:-}" ]; then
              tot=$(grep -c "'translated'" "$log" 2>/dev/null); dn=$(grep -cE ' (compiled|cached)$' "$log" 2>/dev/null)
              if [ "${tot:-0}" -gt 0 ]; then
                  pct=$(( dn * 100 / tot )); [ "$pct" -gt 99 ] && pct=99
                  echo "$pct"; echo "# $text"$'\n'"Shaders: $dn of $tot.  $el"
              else echo "0"; echo "# $text"$'\n'"Preparing the shader compiler...  $el"; fi
          else echo "# $text"$'\n'"$el"; fi
          sleep 2
      done; echo 100; } | { scb_close_fds; scb_host "$tool" --progress "${mode[@]}" --auto-close --title="ScopeBuddy: building HLX DLSS" --width=520 \
            --text="$text" "${extra[@]}" 2>/dev/null; }
    rc=${PIPESTATUS[1]}
    if [ -f "$done" ]; then _fm_log "hlx-dlss: the build finished (exit $(cat "$done" 2>/dev/null)) after $((SECONDS - t0))s"
    elif [ "$rc" != 0 ]; then _fm_log "hlx-dlss: build window cancelled; the game starts now, the build goes on in the background"
    else _fm_log "hlx-dlss: the build stopped without finishing (see $dir/fsr-multi-build.log)"; fi
}

# Stage HelixSR's DLLs (newest unpacked version that has HLX FSR 4) into $FSRMULTI_SRC
_fm_helixsr_stage() {
    local d dir="" built k want cust st
    for d in $(find "$FSRMULTI_HX_ROOT" -mindepth 1 -maxdepth 1 -type d -name 'v*' -printf '%f\n' 2>/dev/null | sort -rV); do
        [ -f "$FSRMULTI_HX_ROOT/$d/HLX-FSR4/amd_fidelityfx_upscaler_dx12.dll" ] && { dir="$FSRMULTI_HX_ROOT/$d"; break; }
    done
    [ -n "$dir" ] || return 0
    cmp -s "$dir/HLX-FSR4/amd_fidelityfx_upscaler_dx12.dll" "$FSRMULTI_SRC/fsr-hlx-fsr4.dll" 2>/dev/null \
        || cp -f --reflink=auto "$dir/HLX-FSR4/amd_fidelityfx_upscaler_dx12.dll" "$FSRMULTI_SRC/fsr-hlx-fsr4.dll"
    # HLX FSR 4 Full (ships in the Scaler package's custom folder) and HLX FSR 4's Vulkan build
    cust="$dir/helixsr-scaler/OptiScaler/custom"
    _FM_HX_FGSRC=""; [ -f "$cust/HelixSR-FG/dlssg/nvngx_dlssg.dll" ] && _FM_HX_FGSRC="$cust/HelixSR-FG"
    if [ -f "$cust/HLX FSR 4 Full/ffx/amd_fidelityfx_upscaler_dx12.dll" ]; then
        cmp -s "$cust/HLX FSR 4 Full/ffx/amd_fidelityfx_upscaler_dx12.dll" "$FSRMULTI_SRC/fsr-hlx-fsr4-full.dll" 2>/dev/null \
            || cp -f --reflink=auto "$cust/HLX FSR 4 Full/ffx/amd_fidelityfx_upscaler_dx12.dll" "$FSRMULTI_SRC/fsr-hlx-fsr4-full.dll"
        [ -f "$cust/HLX FSR 4 Full/ffx/hlx_fsr4.ini" ] && cp -f "$cust/HLX FSR 4 Full/ffx/hlx_fsr4.ini" "$FSRMULTI_SRC/fsr-hlx-fsr4-full.ini"
    else
        rm -f "$FSRMULTI_SRC"/fsr-hlx-fsr4-full.{dll,ini}
    fi
    if [ -f "$cust/HLX FSR 4/ffx_vk/amd_fidelityfx_upscaler_vk.dll" ]; then
        cmp -s "$cust/HLX FSR 4/ffx_vk/amd_fidelityfx_upscaler_vk.dll" "$FSRMULTI_SRC/ffxvk-hlx-fsr4.dll" 2>/dev/null \
            || cp -f --reflink=auto "$cust/HLX FSR 4/ffx_vk/amd_fidelityfx_upscaler_vk.dll" "$FSRMULTI_SRC/ffxvk-hlx-fsr4.dll"
    fi
    # built? HelixSR's own setup knows ("network=1 fg=0 hlx=1 k=0"; plain python, no numpy needed). Release 3.3.0's
    # SHA256SUMS only lists the downloads, not the DLL inside the zip, so the old hash comparison never matched.
    # Fallback without python: the unbuilt DLL in the zip is about 13 MB, a built one about 44 MB.
    built=0; st=""
    if [ -f "$dir/HelixSR/helixsr.dll" ]; then
        st=$(scb_host python3 -I "$dir/setup/helixsr_setup.py" "$dir/HelixSR" --status 2>/dev/null)
        case "$st" in
            *network=1*) built=1 ;;
            *network=0*) ;;
            *) [ "$(stat -c %s "$dir/HelixSR/helixsr.dll" 2>/dev/null || echo 0)" -gt 30000000 ] && built=1 ;;
        esac
    fi
    if [ "$built" = 1 ]; then _FM_HX_KONLY=1; else _FM_HX_KONLY=""; fi   # network built: only Preset K is left, so the build window can show a percentage
    if [ "$built" = 1 ]; then
        cmp -s "$dir/HelixSR/helixsr.dll" "$FSRMULTI_SRC/dlss-hlx-dlss.dll" 2>/dev/null \
            || cp -f --reflink=auto "$dir/HelixSR/helixsr.dll" "$FSRMULTI_SRC/dlss-hlx-dlss.dll"
        [ -f "$dir/HelixSR/helixsr.ini" ] && cp -f "$dir/HelixSR/helixsr.ini" "$FSRMULTI_SRC/dlss-hlx-dlss.ini"
        if [ -f "$SCB_CONFIGDIR/helixsr.ini" ]; then cp -f "$SCB_CONFIGDIR/helixsr.ini" "$FSRMULTI_SRC/dlss-hlx-dlss.uini"
        else rm -f "$FSRMULTI_SRC/dlss-hlx-dlss.uini"; fi
    else
        rm -f "$FSRMULTI_SRC/dlss-hlx-dlss.dll" "$FSRMULTI_SRC/dlss-hlx-dlss.ini" "$FSRMULTI_SRC/dlss-hlx-dlss.uini"
        _fm_log "hlx-dlss not built yet (a background build starts when FSRMULTI_HX_BUILD=1; by hand: $dir/helixsr-setup.sh)"
    fi
    # Preset K (HelixSR/k/): its own DLL plus a kernel pack and weights; only there once the setup built it
    k="$dir/HelixSR/k"
    # wherever the setup left Preset K (its kernel pack sits next to the other three files)
    [ -s "$k/helixsr_modelk_kernels.pak" ] || {
        k=$(find "$dir" -maxdepth 3 -name helixsr_modelk_kernels.pak -printf '%h\n' 2>/dev/null | head -n1)
        [ -n "$k" ] && _fm_log "hlx-dlss-k: Preset K found in $k (not in the usual HelixSR/k)"
        k=${k:-$dir/HelixSR/k}
    }
    if [ "$FSRMULTI_HX_K" = 1 ] && [ -s "$k/helixsr.dll" ] && [ -s "$k/helixsr_modelk_kernels.pak" ] && [ -s "$k/helixsr_modelk_weights.bin" ]; then
        cmp -s "$k/helixsr.dll" "$FSRMULTI_SRC/dlss-hlx-dlss-k.dll" 2>/dev/null \
            || cp -f --reflink=auto "$k/helixsr.dll" "$FSRMULTI_SRC/dlss-hlx-dlss-k.dll"
        cmp -s "$k/helixsr_modelk_kernels.pak" "$FSRMULTI_SRC/dlss-hlx-dlss-k.pak" 2>/dev/null \
            || cp -f --reflink=auto "$k/helixsr_modelk_kernels.pak" "$FSRMULTI_SRC/dlss-hlx-dlss-k.pak"
        cmp -s "$k/helixsr_modelk_weights.bin" "$FSRMULTI_SRC/dlss-hlx-dlss-k.bin" 2>/dev/null \
            || cp -f --reflink=auto "$k/helixsr_modelk_weights.bin" "$FSRMULTI_SRC/dlss-hlx-dlss-k.bin"
        [ -f "$k/helixsr.ini" ] && cp -f "$k/helixsr.ini" "$FSRMULTI_SRC/dlss-hlx-dlss-k.ini"
        if [ -f "$SCB_CONFIGDIR/helixsr-k.ini" ]; then cp -f "$SCB_CONFIGDIR/helixsr-k.ini" "$FSRMULTI_SRC/dlss-hlx-dlss-k.uini"
        else rm -f "$FSRMULTI_SRC/dlss-hlx-dlss-k.uini"; fi
    else
        rm -f "$FSRMULTI_SRC"/dlss-hlx-dlss-k.{dll,pak,bin,ini,uini}
        [ "$FSRMULTI_HX_K" = 1 ] && _fm_log "hlx-dlss-k (Preset K) not built yet: run $dir/helixsr-setup.sh --preset-k by hand"
    fi
    # build what is missing (needs the network, or Preset K, not yet there)
    if [ -z "${_FM_NOBUILD:-}" ] && { [ "$built" = 0 ] || { [ "$FSRMULTI_HX_K" = 1 ] && [ ! -f "$FSRMULTI_SRC/dlss-hlx-dlss-k.dll" ]; }; }; then
        _fm_helixsr_build "$dir"
    fi
}

# this conf implies Proton's OptiScaler (an explicit PROTON_USE_OPTISCALER=0 above the source line still turns it off)
[ -z "${PROTON_USE_OPTISCALER:-}" ] && export PROTON_USE_OPTISCALER=1

if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && [ -n "${PROTON_USE_OPTISCALER:-}" ] && [ "$PROTON_USE_OPTISCALER" != 0 ]; then
    _SCB_FSRMULTI_DONE=1
    mkdir -p "$FSRMULTI_SRC" 2>/dev/null || true
    if command -v flock >/dev/null && exec {_fm_lockfd}>"$FSRMULTI_SRC/.lock"; then
        flock -w 900 "$_fm_lockfd"
    fi
    [ "$FSRMULTI_CYBOMAN" = 1 ] && _fm_cyboman_update
    [ "$FSRMULTI_DITTOSR" = 1 ] && _fm_dittosr_update
    if [ "$FSRMULTI_HELIXSR" = 1 ]; then _fm_helixsr_update; _fm_helixsr_stage; fi
    [ -n "${_fm_lockfd:-}" ] && exec {_fm_lockfd}>&-
    # a build is running (started now or earlier): hold the game with a window that can be cancelled, then pick up the result
    if [ -n "${_FM_HX_WAIT:-}" ]; then
        _fm_helixsr_wait "$_FM_HX_WAIT"
        [ -f "$_FM_HX_WAIT/.fsrmulti-build.done" ] && _FM_NOBUILD=1 _fm_helixsr_stage
    fi
    # your own dittosr.ini in the config dir always wins over the default one
    for f in "$FSRMULTI_SRC"/fsr-dittosr.dll "$FSRMULTI_SRC"/ffxvk-dittosr.dll; do
        if [ -f "$SCB_CONFIGDIR/dittosr.ini" ]; then cp -f "$SCB_CONFIGDIR/dittosr.ini" "${f%.dll}.uini"; else rm -f "${f%.dll}.uini"; fi
    done

    # fsr-<name>.dll -> custom/<name>/ffx/, dlss-<name>.dll -> custom/<name>/dlss/ (+ dlss-<name>.ini beside it)
    _fm_n=""
    for f in "$FSRMULTI_SRC"/fsr-*.dll "$FSRMULTI_SRC"/ffxvk-*.dll "$FSRMULTI_SRC"/dlss-*.dll; do
        [ -f "$f" ] || continue
        n=${f##*/}
        ini=helixsr.ini
        case "$n" in
            fsr-dittosr.dll) api=ffx; dll=amd_fidelityfx_dx12.dll; ini=dittosr.ini ;;
            ffxvk-dittosr.dll) api=ffx_vk; dll=amd_fidelityfx_vk.dll; ini=dittosr.ini ;;
            ffxvk-hlx-fsr4.dll) api=ffx_vk; dll=amd_fidelityfx_upscaler_vk.dll ;;
            fsr-hlx-fsr4-full.dll) api=ffx; dll=amd_fidelityfx_upscaler_dx12.dll; ini=hlx_fsr4.ini ;;
            fsr-*) api=ffx; dll=amd_fidelityfx_upscaler_dx12.dll ;;
            *) api=dlss; dll=helixsr.dll ;;
        esac
        n=$(scb_fm_name "$n")      # the folder name is the name OptiScaler shows
        d="$FSRMULTI_DST/$n/$api"
        mkdir -p "$d" 2>/dev/null || continue
        cmp -s "$f" "$d/$dll" 2>/dev/null || cp -f --reflink=auto "$f" "$d/$dll" 2>/dev/null || true
        # ini: yours in the config dir always wins; the build's default is only written when the prefix has none
        # (the reset keeps *.ini, so edits made in the prefix survive)
        if [ -f "${f%.dll}.uini" ]; then cp -f "${f%.dll}.uini" "$d/$ini" 2>/dev/null
        elif [ -f "${f%.dll}.ini" ] && [ ! -f "$d/$ini" ]; then cp -f "${f%.dll}.ini" "$d/$ini" 2>/dev/null; fi
        [ -f "${f%.dll}.pak" ] && { cmp -s "${f%.dll}.pak" "$d/helixsr_modelk_kernels.pak" 2>/dev/null || cp -f --reflink=auto "${f%.dll}.pak" "$d/helixsr_modelk_kernels.pak" 2>/dev/null; }
        [ -f "${f%.dll}.bin" ] && { cmp -s "${f%.dll}.bin" "$d/helixsr_modelk_weights.bin" 2>/dev/null || cp -f --reflink=auto "${f%.dll}.bin" "$d/helixsr_modelk_weights.bin" 2>/dev/null; }
        case " $_fm_n " in *" $n "*) ;; *) _fm_n+="${_fm_n:+ }$n" ;; esac
    done
    _fm_log "custom upscalers: ${_fm_n:-none}"
    # HelixSR frame generation (3.4.0+): custom/HelixSR-FG/dlssg/; your edits to its helixsr.ini survive updates
    if [ "$FSRMULTI_HX_FG" = 1 ] && [ -n "${_FM_HX_FGSRC:-}" ]; then
        d="$FSRMULTI_DST/HelixSR-FG/dlssg"
        mkdir -p "$d" 2>/dev/null && {
            cmp -s "$_FM_HX_FGSRC/dlssg/nvngx_dlssg.dll" "$d/nvngx_dlssg.dll" 2>/dev/null \
                || cp -f --reflink=auto "$_FM_HX_FGSRC/dlssg/nvngx_dlssg.dll" "$d/nvngx_dlssg.dll" 2>/dev/null
            [ -f "$d/helixsr.ini" ] || cp -f "$_FM_HX_FGSRC/dlssg/helixsr.ini" "$d/helixsr.ini" 2>/dev/null
            _fm_log "HelixSR frame generation installed (provider HelixSR-FG)"
        }
    fi
    # custom/ upscalers and HelixSR need OptiScaler nightly: when Proton's own OptiScaler is the stable one and no
    # other conf swaps its OptiScaler (Venom/OpenNR set _SCB_UMU_LOADER), put the official nightly over it
    if [ "$FSRMULTI_NIGHTLY" = 1 ] && [ "$PROTON_USE_OPTISCALER" != nightly ] && [ -z "${_SCB_UMU_LOADER:-}" ]; then
        scb_opti_nightly _fm_log
    fi
    # the other bundled add-ons. They are separate confs (xefg.conf, anr.conf, noexcuse.conf, openfg.conf, opensr.conf, openrr.conf) that
    # this bundle and venom.conf also install. Every FG provider is installed; only the one FSRMULTI_FG names is the output
    # (a provider you saved in OptiScaler's menu is put back over it). OpenSR/OpenRR need your own NVIDIA dlls
    # (OPENSR_NVNGX_DLSS, OPENRR_NVNGX_DLSSD), so they are off unless asked for.
    _fm_dir="${BASH_SOURCE[0]%/*}"
    [ "${FSRMULTI_XEFG:-1}" = 1 ] && { XEFG_SELECT=0 source "$_fm_dir/xefg.sh" || _fm_log "the dlssg-to-xefg add-on failed (see xefg.log)"; }
    [ "${FSRMULTI_OPENFG:-1}" = 1 ] && { source "$_fm_dir/openfg.sh" || _fm_log "the OpenFG add-on failed (see openfg.log)"; }
    # venom.conf (and any loader that sets _SCB_UMU_LOADER) installs ANR itself
    [ "${FSRMULTI_ANR:-1}" = 1 ] && [ -z "${_SCB_UMU_LOADER:-}" ] && { ANR_SELECT=0 source "$_fm_dir/anr.sh" || _fm_log "the ANR add-on failed (see anr.log)"; }
    [ "${FSRMULTI_OPENSR:-0}" = 1 ] && { OPENSR_SELECT="${OPENSR_SELECT:-0}" source "$_fm_dir/opensr.sh" || _fm_log "the OpenSR add-on failed (see opensr.log)"; }
    [ "${FSRMULTI_OPENRR:-0}" = 1 ] && { source "$_fm_dir/openrr.sh" || _fm_log "the OpenRR add-on failed (see openrr.log)"; }
    # the FG output; the older switches still work when FSRMULTI_FG is unset
    _fm_fg="${FSRMULTI_FG:-}"
    if [ -z "$_fm_fg" ]; then
        if [ "${ANR_SELECT:-0}" = 1 ]; then _fm_fg=anr
        elif [ "$FSRMULTI_HX_FG_SELECT" = 1 ]; then _fm_fg=helix
        elif [ "${XEFG_SELECT:-1}" = 0 ]; then _fm_fg=none
        else _fm_fg=xefg; fi
    fi
    case "$_fm_fg" in
        xefg) _fm_fgname=dlssg-to-xefg ;;
        helix) _fm_fgname=HelixSR-FG ;;
        anr) _fm_fgname="Apex Neural Rendering FG" ;;
        openfg) _fm_fgname=OpenFG ;;
        noexcuse) _fm_fgname= ;;   # lib/noexcuse.sh (below) sets the FG options itself, for NOEXCUSE_INPUT
        none) _fm_fgname= ;;
        *) _fm_log "FSRMULTI_FG=$_fm_fg is not one of xefg, helix, anr, openfg, noexcuse, none; no FG output set"; _fm_fgname= ;;
    esac
    # NoExcuse-FG (noexcuse.conf's provider). Unless it is the output, DXIL_SPIRV_CONFIG is only set when it was picked and
    # saved in OptiScaler's menu for this game: the variable affects all of the game's shaders.
    if [ "$_fm_fg" = noexcuse ]; then
        source "$_fm_dir/noexcuse.sh" || _fm_log "the NoExcuse-FG add-on failed (see noexcuse.log)"
    elif [ "${FSRMULTI_NOEXCUSE:-1}" = 1 ]; then
        NOEXCUSE_INPUT=none NOEXCUSE_WMMA="${NOEXCUSE_WMMA:-saved}" source "$_fm_dir/noexcuse.sh" \
            || _fm_log "the NoExcuse-FG add-on failed (see noexcuse.log)"
    fi
    if [ -n "$_fm_fgname" ]; then
        case "${PROTON_OPTISCALER_CONFIG:-}" in
            *FrameGen.FGNvngxReplacement=*) ;;
            *) export PROTON_OPTISCALER_CONFIG="${PROTON_OPTISCALER_CONFIG:+$PROTON_OPTISCALER_CONFIG;}FrameGen.FGInput=nvngxfg;FrameGen.FGNvngxReplacement=$_fm_fgname"
               _fm_log "FG output: $_fm_fgname (turn on DLSS frame generation in the game)" ;;
        esac
    fi
fi

unset -f _fm_log _fm_cyboman_update _fm_dittosr_update _fm_helixsr_update _fm_helixsr_build _fm_helixsr_wait _fm_hx_alive _fm_helixsr_stage
unset _fm_dir _fm_fg _fm_fgname _FM_HX_FGSRC _FM_HX_WAIT _FM_NOBUILD _FM_HX_KONLY _fm_n _fm_lockfd f n d api dll ini want k cust

scb_optipatcher
scb_opti_ini_watch   # keep the changes saved in OptiScaler's menu (lib/common.sh)
scb_guard_end
