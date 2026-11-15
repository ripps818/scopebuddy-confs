# lib/mako.sh: logic for mako.conf (see that file for usage and settings).
_scb_lib="${BASH_SOURCE[0]%/*}"
source "$_scb_lib/common.sh"
unset _scb_lib

# ScopeBuddy sources this with `set -eo pipefail`; don't let a failure here abort the launch.
scb_guard_begin

MAKO_LAUNCH="${MAKO_LAUNCH:-$HOME/.local/bin/mako-launch}"
MAKO_DISABLE_OPTI_FG="${MAKO_DISABLE_OPTI_FG:-1}"
MAKO_LOG="${SCB_CONFIGDIR:-$HOME/.config/scopebuddy}/mako.log"

_mk_log() { scb_log "$MAKO_LOG" mako "$*"; }

if [ ! -x "$MAKO_LAUNCH" ]; then
    _mk_log "mako-launch not found at $MAKO_LAUNCH: MAKO is not installed (mako.conf installs nothing); install the Renderer first, see mako.conf; nothing done"
else
    # OptiScaler and Venom read the same keys (Proton writes PROTON_OPTISCALER_CONFIG into OptiScaler.ini).
    # Later opti_config values win, so source mako.conf after the other confs.
    if [ "$MAKO_DISABLE_OPTI_FG" = 1 ] && declare -F opti_config >/dev/null; then
        opti_config FrameGen.Enabled=false FrameGen.FGInput=nofg FrameGen.FGOutput=nofg
        _mk_log "OptiScaler/Venom frame generation turned off (MAKO does it)"
    fi
    # wrap the game command once (mako-launch passes the rest through)
    case "${command:-}" in
        "$MAKO_LAUNCH "*|mako-launch\ *) ;;
        "") _mk_log "no \$command to wrap (not run through scb?)" ;;
        *) command="$MAKO_LAUNCH -- $command"; _mk_log "wrapped the game command in mako-launch" ;;
    esac
fi

unset -f _mk_log
scb_guard_end
