# lib/openrr.sh: logic for openrr.conf (see that file for usage and OPENRR_CLEANUP).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/asi-plugin.sh"
unset _scb_lib

_ASI_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/openrr.log"; _ASI_TAG=openrr
OPENRR_ROOT="${OPENRR_ROOT:-$SCB_DLLS/openrr}"

if [ "${OPENRR_CLEANUP:-0}" = 1 ]; then
    scb_asi_remove openrr-amd.asi openrr-amd "$ASI_UMU/openrr-amd.ini" "$ASI_UMU/nvngx_dlssd.dll"
    unset _ASI_LOG _ASI_TAG
    return 0 2>/dev/null || true
fi

scb_opti_on || export PROTON_USE_OPTISCALER=nightly   # the plugin API is an OptiScaler 10 (nightly) feature

if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && scb_opti_on; then
    scb_guard_begin
    mkdir -p "$OPENRR_ROOT" 2>/dev/null
    if command -v flock >/dev/null && exec {_orr_lockfd}>"$OPENRR_ROOT/.lock"; then flock -w 300 "$_orr_lockfd"; fi
    scb_asi_update "$OPENRR_ROOT" OpenNeuralRendering/OpenRR '^openrr-amd-asi-.*\.zip$' "${OPENRR_TAG:-}" "${OPENRR_CHECK_HOURS:-24}"
    if [ -d "$OPENRR_ROOT/x" ] && scb_asi_install "$OPENRR_ROOT" openrr-amd.asi openrr-amd; then
        [ -n "${OPENRR_NVNGX_DLSSD:-}" ] && scb_asi_dll "$OPENRR_NVNGX_DLSSD" nvngx_dlssd.dll openrr-amd also-next-to-dll
        scb_asi_config   # nothing to select: OptiScaler hands Ray Reconstruction to OpenRR whenever the game asks for it
    else
        _asi_log "no plugin installed (offline on first use, or the package layout differs); nothing changed"
    fi
    [ -n "${_orr_lockfd:-}" ] && exec {_orr_lockfd}>&-
    scb_guard_end
fi
unset _orr_lockfd _ASI_LOG _ASI_TAG
scb_optipatcher
scb_opti_ini_watch   # keep the changes saved in OptiScaler's menu (lib/common.sh)
