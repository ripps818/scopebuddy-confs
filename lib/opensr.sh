# lib/opensr.sh: logic for opensr.conf (see that file for usage and OPENSR_CLEANUP).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/asi-plugin.sh"
unset _scb_lib

_ASI_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/opensr.log"; _ASI_TAG=opensr
OPENSR_ROOT="${OPENSR_ROOT:-$SCB_DLLS/opensr}"

if [ "${OPENSR_CLEANUP:-0}" = 1 ]; then
    scb_asi_remove opensr-amd.asi opensr-amd
    unset _ASI_LOG _ASI_TAG
    return 0 2>/dev/null || true
fi

scb_opti_on || export PROTON_USE_OPTISCALER=nightly   # the plugin API is an OptiScaler 10 (nightly) feature

if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && scb_opti_on; then
    scb_guard_begin
    mkdir -p "$OPENSR_ROOT" 2>/dev/null
    if command -v flock >/dev/null && exec {_osr_lockfd}>"$OPENSR_ROOT/.lock"; then flock -w 300 "$_osr_lockfd"; fi
    scb_asi_update "$OPENSR_ROOT" OpenNeuralRendering/OpenSR '^OpenSR-asi-.*\.zip$' "${OPENSR_TAG:-}" "${OPENSR_CHECK_HOURS:-24}"
    if [ -d "$OPENSR_ROOT/x" ] && scb_asi_install "$OPENSR_ROOT" opensr-amd.asi opensr-amd; then
        [ -n "${OPENSR_NVNGX_DLSS:-}" ] && scb_asi_dll "$OPENSR_NVNGX_DLSS" nvngx_dlss.dll opensr-amd
        scb_asi_config
        if [ "${OPENSR_SELECT:-1}" = 1 ]; then
            case "$PROTON_OPTISCALER_CONFIG" in *Upscalers.Dx12Upscaler=*) ;; *) export PROTON_OPTISCALER_CONFIG="$PROTON_OPTISCALER_CONFIG;Upscalers.Dx12Upscaler=OpenSR" ;; esac
        fi
    else
        _asi_log "no plugin installed (offline on first use, or the package layout differs); nothing changed"
    fi
    [ -n "${_osr_lockfd:-}" ] && exec {_osr_lockfd}>&-
    scb_guard_end
fi
unset _osr_lockfd _ASI_LOG _ASI_TAG
scb_optipatcher
scb_opti_ini_watch   # keep the changes saved in OptiScaler's menu (lib/common.sh)
