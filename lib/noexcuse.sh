# lib/noexcuse.sh: logic for noexcuse.conf (see that file for usage, the license note and NOEXCUSE_CLEANUP).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/common.sh"
unset _scb_lib

# low latency layer off by default, like the other FG confs; LOW_LATENCY_LAYER=1 turns it on
export LOW_LATENCY_LAYER="${LOW_LATENCY_LAYER:-0}"

NOEXCUSE_ROOT="${NOEXCUSE_ROOT:-$SCB_DLLS/noexcuse}"
NOEXCUSE_TAG="${NOEXCUSE_TAG:-v1.7.1}"
NOEXCUSE_CHECK_HOURS="${NOEXCUSE_CHECK_HOURS:-24}"
NOEXCUSE_INPUT="${NOEXCUSE_INPUT:-dlssg}"
NOEXCUSE_MODE="${NOEXCUSE_MODE:-quality}"
NOEXCUSE_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/noexcuse.log"
_NX_NAME="NoExcuse-FG"
_NX_NAME8="NoExcuse-FG INT8"   # the same plugin with ForceRDNA2=1 in its ini: a second entry in OptiScaler's menu
_NX_PICK="$_NX_NAME"
_NX_CUSTOM="${STEAM_COMPAT_DATA_PATH:-}/pfx/drive_c/windows/system32/umu/OptiScaler/custom"
_NX_REPO="versodv/noexcuse-fg"
_NX_V171_SHA=63ff1c6a89addb397599fbd86eb4eba76049745ea4baec5d6a07fb697cf94ce7   # the default release's plugin zip
# AMD's FSR 4.0.2 frame generation DLL: FidelityFX SDK v2.4.0 (by commit), and the SHA-256 the plugin itself checks for
_NX_CORE_URL="https://raw.githubusercontent.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/7539ae8b6568ad29ed78a753404351daf3b5cca7/Kits/FidelityFX/signedbin/amd_fidelityfx_framegeneration_dx12.dll"
_NX_CORE_SHA=e6843252f58b0341a0d80f6a20bc0d840643ee95bc48c22cac08745344577bb6

_nx_log() { scb_log "$NOEXCUSE_LOG" noexcuse "$*"; }

# Download the release's OptiScaler plugin zip into $NOEXCUSE_ROOT/pkg (SHA-256 from GitHub's digest).
_nx_update() {
    local stamp="$NOEXCUSE_ROOT/.last_check" have api url want file tmp
    have=$(cat "$NOEXCUSE_ROOT/VERSION" 2>/dev/null)
    [ -d "$NOEXCUSE_ROOT/pkg/$_NX_NAME" ] && [ -d "$NOEXCUSE_ROOT/pkg/tools_bin" ] || have=""
    if [ "$NOEXCUSE_TAG" = latest ]; then
        [ -n "$have" ] && scb_fresh "$stamp" "$NOEXCUSE_CHECK_HOURS" && return 0
        api="https://api.github.com/repos/$_NX_REPO/releases/latest"
    else
        [ "$have" = "optiscaler-plugin-noexcuse-fg-$NOEXCUSE_TAG.zip" ] && return 0
        api="https://api.github.com/repos/$_NX_REPO/releases/tags/$NOEXCUSE_TAG"
    fi
    read -r url want < <(scb_gh_asset "$api" '^optiscaler-plugin-noexcuse-fg-.*\.zip$')
    if [ -z "$url" ] || [ -z "$want" ]; then
        _nx_log "couldn't find a plugin zip with a checksum ($NOEXCUSE_TAG); using the cached package if any (${have:-none})"; return 1
    fi
    file=${url##*/}
    [ "$NOEXCUSE_TAG" = v1.7.1 ] && want=$_NX_V171_SHA
    if [ "$have" = "$file" ]; then : >"$stamp"; return 0; fi
    tmp=$(mktemp -d "$NOEXCUSE_ROOT/.dl.XXXXXX") || return 1
    _nx_log "downloading $file"
    if ! scb_fetch "$url" "$tmp/$file" 900 || [ "$(scb_sha "$tmp/$file")" != "$want" ]; then
        _nx_log "download or checksum failed for $file; keeping the cached package (${have:-none})"; rm -rf "${tmp:?}"; return 1
    fi
    # used: the plugin folder, the license, and tools_bin (only by lib/noexcuse-shaders.sh); not the .bat and .ps1 scripts
    if ! { mkdir -p "$tmp/x" && scb_unzip_all "$tmp/$file" "$tmp/x" && [ -d "$tmp/x/OptiScaler/custom/$_NX_NAME" ] && [ -d "$tmp/x/tools_bin" ] \
           && cp -f "$tmp/x/LICENSE" "$tmp/x/OptiScaler/custom/$_NX_NAME/LICENSE"; }; then
        _nx_log "couldn't unpack $file, or its layout changed; keeping the cached package (${have:-none})"; rm -rf "${tmp:?}"; return 1
    fi
    rm -rf "${NOEXCUSE_ROOT:?}/pkg"
    if mkdir -p "$NOEXCUSE_ROOT/pkg" && mv "$tmp/x/OptiScaler/custom/$_NX_NAME" "$NOEXCUSE_ROOT/pkg/$_NX_NAME" \
            && mv "$tmp/x/tools_bin" "$NOEXCUSE_ROOT/pkg/tools_bin"; then
        printf '%s\n' "$file" >"$NOEXCUSE_ROOT/VERSION"; : >"$stamp"
        _nx_log "installed $file (by versodv, https://github.com/$_NX_REPO, license in $NOEXCUSE_ROOT/pkg/$_NX_NAME/LICENSE)"
    fi
    rm -rf "${tmp:?}"
}

# AMD's FSR 4.0.2 frame generation DLL, fetched once.
_nx_core() {
    local dll="$NOEXCUSE_ROOT/fsr402_core.dll"
    [ -s "$dll" ] && return 0
    _nx_log "downloading AMD's FSR 4.0.2 frame generation DLL (FidelityFX SDK v2.4.0)"
    if scb_fetch "$_NX_CORE_URL" "$dll.part" 900 && [ "$(scb_sha "$dll.part")" = "$_NX_CORE_SHA" ]; then
        mv -f "$dll.part" "$dll"
    else
        _nx_log "download or checksum failed for AMD's DLL"; rm -f "$dll.part"; return 1
    fi
}

# Copy the plugin into OptiScaler's custom folder in the prefix, as folder $1. An existing rdna3_mlfg.ini is kept.
_nx_install() {   # name force-int8(0|1)
    local src="$NOEXCUSE_ROOT/pkg/$_NX_NAME" dst="$_NX_CUSTOM/$1" ver d
    ver=$(cat "$NOEXCUSE_ROOT/VERSION" 2>/dev/null)
    [ "$(cat "$dst/.scb-version" 2>/dev/null)" = "$ver" ] && return 0
    for d in dlssg ffx_fg; do
        mkdir -p "$dst/$d" \
            && cp -f --remove-destination --reflink=auto "$src/$d/amd_fidelityfx_framegeneration_dx12.dll" "$dst/$d/" \
            && cp -f --remove-destination --reflink=auto "$NOEXCUSE_ROOT/fsr402_core.dll" "$dst/$d/fsr402_core.dll" || return 1
        # the zip has the ini in ffx_fg only, but each DLL reads the one in its own folder
        if [ ! -e "$dst/$d/rdna3_mlfg.ini" ]; then
            sed "s/^ForceRDNA2=.*/ForceRDNA2=$2\r/" "$src/ffx_fg/rdna3_mlfg.ini" >"$dst/$d/rdna3_mlfg.ini" || return 1
        fi
    done
    cp -f "$src/LICENSE" "$dst/LICENSE" || return 1
    printf '%s\n' "$ver" >"$dst/.scb-version"
    _nx_log "copied $ver into $dst"
}

# NoExcuse-FG picked and saved in OptiScaler's menu for this game (scb_opti_ini_watch puts that back at launch)?
_nx_saved() {
    local cfg="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/optiscaler-saved"
    grep -qixE "(FrameGen\.FGNvngxReplacement|FSRFG\.Provider)=$_NX_NAME" \
        "$cfg/${SteamAppId:-${SCB_APPID:-${STEAM_COMPAT_DATA_PATH##*/}}}.cfg" 2>/dev/null
}

# Point OptiScaler at it through Proton's config (OptiScaler.ini itself is never edited)
_nx_select() {
    local add
    case "$NOEXCUSE_INPUT" in
        dlssg) add="FrameGen.FGInput=nvngxfg;FrameGen.FGNvngxReplacement=$_NX_PICK" ;;
        fsrfg) add="FrameGen.Enabled=true;FrameGen.FGInput=fsrfg;FrameGen.FGOutput=fsrfg;FSRFG.Provider=$_NX_PICK" ;;
        none) return 0 ;;
        *) _nx_log "NOEXCUSE_INPUT=$NOEXCUSE_INPUT is not one of dlssg, fsrfg, none; installed but not selected"; return 0 ;;
    esac
    case "${PROTON_OPTISCALER_CONFIG:-}" in
        *FrameGen.FGInput=*|*FrameGen.FGOutput=*|*FrameGen.FGNvngxReplacement=*|*FSRFG.Provider=*)
            _nx_log "another conf or setting already picked the frame generation; installed but not selected"; return 0 ;;
    esac
    export PROTON_OPTISCALER_CONFIG="${PROTON_OPTISCALER_CONFIG:+$PROTON_OPTISCALER_CONFIG;}$add"
}

# INT8 shader packs (built once by lib/noexcuse-shaders.sh) -> where the DLL looks for them in the prefix
_nx_packs() {
    local user="$STEAM_COMPAT_DATA_PATH/pfx/drive_c/users/steamuser" dst f
    [ -s "$NOEXCUSE_ROOT/shaders/rdna2_int8_static_shaders.bin" ] || return 1
    [ -d "$user" ] || { _nx_log "the prefix isn't set up yet; INT8 works from the next launch on"; return 1; }
    dst="$user/AppData/Local/RDNA3-MLFG"
    mkdir -p "$dst" && : >"$dst/.scb-version" || return 1
    for f in "$NOEXCUSE_ROOT"/shaders/*.bin; do
        cmp -s "$f" "$dst/${f##*/}" 2>/dev/null || cp -f --reflink=auto "$f" "$dst/" || return 1
    done
}

# NOEXCUSE_MODE: quality = FP8 (needs DXIL_SPIRV_CONFIG on RDNA3), balanced / speed = INT8, which NoExcuse calls its RDNA2
# path. FP8 or INT8 is fixed when the DLL loads. With OptiScaler each has its own entry; standalone, MLFG_FORCE_RDNA2 picks.
_nx_mode() {   # int8-ready(0|1)
    local int8=""
    case "$NOEXCUSE_MODE" in
        quality) ;;
        balanced) int8=2 ;;
        speed) int8=3 ;;
        *) _nx_log "NOEXCUSE_MODE=$NOEXCUSE_MODE is not one of quality, balanced, speed; using quality" ;;
    esac
    if [ -n "$int8" ] && [ "$1" = 1 ]; then
        export MLFG_RDNA2_INT8="$int8"
        _NX_PICK="$_NX_NAME8"
        _nx_log "mode $NOEXCUSE_MODE (INT8)"
        if [ "${NOEXCUSE_STANDALONE:-0}" = 1 ]; then
            # no FP8 entry to switch to here, so no FP8 emulation either: it would affect the FSR 4 upscaler too
            export MLFG_FORCE_RDNA2=1; return 0
        fi
    elif [ -n "$int8" ]; then
        _nx_log "NOEXCUSE_MODE=$NOEXCUSE_MODE: INT8 isn't ready (run lib/noexcuse-shaders.sh once); using quality"
    fi
    # "saved" is what lib/fsr-multi.sh passes when another provider is the output
    if [ "${NOEXCUSE_WMMA:-1}" = 1 ] || { [ "${NOEXCUSE_WMMA:-1}" = saved ] && _nx_saved; }; then
        if [ -z "${DXIL_SPIRV_CONFIG:-}" ]; then export DXIL_SPIRV_CONFIG=wmma_rdna3_workaround
        elif [ "$DXIL_SPIRV_CONFIG" != wmma_rdna3_workaround ]; then
            _nx_log "DXIL_SPIRV_CONFIG=$DXIL_SPIRV_CONFIG kept; RDNA3 needs exactly wmma_rdna3_workaround for FP8"
        fi
        # the workaround needs Proton's own vkd3d-proton: if vkd3d.conf already swapped it in this launch, undo that
        if [ -n "${_SCB_VKD3D_DONE:-}" ]; then source "$SCB_CONFIGDIR/lib/vkd3d.sh" || true; fi
    fi
}

scb_guard_begin
if [ "${NOEXCUSE_FETCH_ONLY:-0}" = 1 ]; then   # lib/noexcuse-shaders.sh: downloads only
    mkdir -p "$NOEXCUSE_ROOT" && { _nx_update; _nx_core; }
elif [ "${NOEXCUSE_STANDALONE:-0}" = 1 ]; then   # the DLL is loaded by something else (UpscaleBuddy): only set the mode
    if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ]; then
        _nx_int8=0; _nx_packs && _nx_int8=1
        _nx_mode "$_nx_int8"
    fi
elif [ "${NOEXCUSE_CLEANUP:-0}" = 1 ]; then
    if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ]; then
        rm -rf "${_NX_CUSTOM:?}/$_NX_NAME" "${_NX_CUSTOM:?}/$_NX_NAME8" && _nx_log "removed the NoExcuse-FG folders from $_NX_CUSTOM"
    fi
else
    # custom FG providers with a menu tab are an OptiScaler 10 (nightly) feature
    [ -n "${PROTON_USE_OPTISCALER:-}" ] || export PROTON_USE_OPTISCALER=nightly
    if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && scb_opti_on && mkdir -p "$NOEXCUSE_ROOT"; then
        case "$PROTON_USE_OPTISCALER" in
            nightly*) ;;
            *) [ -n "${_SCB_UMU_LOADER:-}" ] || _nx_log "PROTON_USE_OPTISCALER=$PROTON_USE_OPTISCALER may be too old for this plugin; use nightly" ;;
        esac
        if command -v flock >/dev/null && exec {_nx_lockfd}>"$NOEXCUSE_ROOT/.lock"; then flock -w 300 "$_nx_lockfd"; fi
        _nx_update
        if _nx_core && [ -d "$NOEXCUSE_ROOT/pkg/$_NX_NAME" ] && _nx_install "$_NX_NAME" 0; then
            _nx_int8=0; _nx_packs && _nx_install "$_NX_NAME8" 1 && _nx_int8=1
            _nx_mode "$_nx_int8"
            _nx_select
        else
            _nx_log "not installed (offline on first use, or see above); frame generation stays as is"
        fi
        [ -n "${_nx_lockfd:-}" ] && exec {_nx_lockfd}>&-
    fi
    scb_optipatcher
    scb_opti_ini_watch   # keep the changes saved in OptiScaler's menu (lib/common.sh)
fi
unset -f _nx_log _nx_update _nx_core _nx_install _nx_saved _nx_select _nx_packs _nx_mode
unset _nx_lockfd _nx_int8 _NX_NAME _NX_NAME8 _NX_PICK _NX_CUSTOM _NX_REPO _NX_V171_SHA _NX_CORE_URL _NX_CORE_SHA
scb_guard_end
