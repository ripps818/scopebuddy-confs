# lib/openfg.sh: logic for openfg.conf (see that file for usage and OPENFG_CLEANUP).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/asi-plugin.sh"
unset _scb_lib

_ASI_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/openfg.log"; _ASI_TAG=openfg
OPENFG_ROOT="${OPENFG_ROOT:-$SCB_DLLS/openfg}"

if [ "${OPENFG_CLEANUP:-0}" = 1 ]; then
    scb_asi_remove openfg-amd.asi openfg-amd
    unset _ASI_LOG _ASI_TAG
    return 0 2>/dev/null || true
fi

scb_opti_on || export PROTON_USE_OPTISCALER=nightly   # the plugin API is an OptiScaler 10 (nightly) feature

if [ -n "${STEAM_COMPAT_DATA_PATH:-}" ] && scb_opti_on; then
    scb_guard_begin
    mkdir -p "$OPENFG_ROOT" 2>/dev/null
    if command -v flock >/dev/null && exec {_ofg_lockfd}>"$OPENFG_ROOT/.lock"; then flock -w 300 "$_ofg_lockfd"; fi
    scb_asi_update "$OPENFG_ROOT" OpenNeuralRendering/OpenFG '^OpenFG-asi-.*\.zip$' "${OPENFG_TAG:-}" "${OPENFG_CHECK_HOURS:-24}"
    if [ -d "$OPENFG_ROOT/x" ] && scb_asi_install "$OPENFG_ROOT" openfg-amd.asi openfg-amd; then
        scb_asi_config   # nothing selected: pick OpenFG in OptiScaler's frame generation menu
    else
        _asi_log "no plugin installed (offline on first use, or the package layout differs); nothing changed"
    fi
    [ -n "${_ofg_lockfd:-}" ] && exec {_ofg_lockfd}>&-
    scb_guard_end
fi
unset _ofg_lockfd _ASI_LOG _ASI_TAG
scb_optipatcher
scb_opti_ini_watch   # keep the changes saved in OptiScaler's menu (lib/common.sh)
