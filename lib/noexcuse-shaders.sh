#!/usr/bin/env bash
# lib/noexcuse-shaders.sh: build NoExcuse-FG's INT8 shader packs, for NOEXCUSE_MODE=balanced and speed (see noexcuse.conf).
# Run it once by hand, with an internet connection (under a minute on a fast CPU):
#   bash ~/.config/scopebuddy/lib/noexcuse-shaders.sh
#
# The same steps as the release's setup_shaders.ps1 (v1.7.1), which needs Windows: NoExcuse-FG's own unmodified tools
# (tools_bin in the release zip) turn the shaders in AMD's FSR 4.0.2 DLL into HLSL, Microsoft's DXC compiles them. Both run
# under wine in a throw-away prefix. The packs are made from AMD's DLL on this machine, for your own use: don't share them.
# Result: $SCB_DLLS/noexcuse/shaders/*.bin; noexcuse.conf copies them into the game's prefix.
#
#   NOEXCUSE_WINE=/path/to/wine   wine to use (default: the newest Proton with a files/bin/wine, else wine from PATH)
#   NOEXCUSE_JOBS=N               shaders compiled at once (default: number of CPU threads)
#   NOEXCUSE_REBUILD=1            build again even if the packs are there
set -uo pipefail
lib=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
say() { printf '%s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# downloads (plugin zip with tools_bin, AMD's DLL), without touching any prefix
unset STEAM_COMPAT_DATA_PATH WINEPREFIX
NOEXCUSE_FETCH_ONLY=1
export SCB_DL_POPUP="${SCB_DL_POPUP:-0}"
source "$lib/noexcuse.sh"
root=$NOEXCUSE_ROOT; tools="$root/pkg/tools_bin"; core="$root/fsr402_core.dll"; out="$root/shaders"
[ -d "$tools" ] && [ -s "$core" ] || die "the NoExcuse-FG package or AMD's DLL is missing (see $NOEXCUSE_LOG)"
if [ -s "$out/rdna2_int8_static_shaders.bin" ] && [ "${NOEXCUSE_REBUILD:-0}" != 1 ]; then
    say "The shader packs are already built in $out (NOEXCUSE_REBUILD=1 builds them again)."; exit 0
fi

# Microsoft's DXC, the version the release's setup script uses
DXC_SHA=70b1913a1bfce4a3e1a5311d16246f4ecdf3a3e613abec8aa529e57668426f85   # as downloaded 2026-12-29; GitHub lists none
DXC_URL=https://github.com/microsoft/DirectXShaderCompiler/releases/download/v1.8.2502/dxc_2025_02_20.zip
dxc="$root/dxc/bin/x64/dxc.exe"
if [ ! -s "$dxc" ]; then
    say "Downloading Microsoft's DirectX Shader Compiler 1.8.2502..."
    tmp=$(mktemp -d "$root/.dxc.XXXXXX") || die "can't write to $root"
    scb_fetch "$DXC_URL" "$tmp/dxc.zip" 600 || { rm -rf "${tmp:?}"; die "DXC download failed"; }
    [ "$(scb_sha "$tmp/dxc.zip")" = "$DXC_SHA" ] || { rm -rf "${tmp:?}"; die "DXC checksum mismatch"; }
    mkdir "$tmp/x" && scb_unzip_all "$tmp/dxc.zip" "$tmp/x" && [ -s "$tmp/x/bin/x64/dxc.exe" ] || { rm -rf "${tmp:?}"; die "couldn't unpack DXC"; }
    rm -rf "${root:?}/dxc"; mv "$tmp/x" "$root/dxc"; rm -rf "${tmp:?}"
fi

wine="${NOEXCUSE_WINE:-}"
if [ -z "$wine" ]; then
    for d in "${XDG_DATA_HOME:-$HOME/.local/share}/Steam" "$HOME/.steam/steam"; do
        wine=$(find -L "$d/compatibilitytools.d" -maxdepth 4 -path '*/files/bin/wine' -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -n1 | cut -d' ' -f2-)
        [ -n "$wine" ] && break
    done
    [ -n "$wine" ] || wine=$(command -v wine) || die "no wine found; set NOEXCUSE_WINE=/path/to/wine"
fi
[ -x "$wine" ] || die "$wine is not executable"
say "Using $wine"

work=$(mktemp -d "$root/.build.XXXXXX") || die "can't write to $root"
export WINEPREFIX="$work/prefix" WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml,winemenubuilder.exe=" WINEARCH=win64
unset LD_PRELOAD LD_LIBRARY_PATH DISPLAY WAYLAND_DISPLAY
server="${wine%/*}/wineserver"
cleanup() { [ -x "$server" ] && "$server" -k 2>/dev/null; cd /; rm -rf "${work:?}"; }
trap cleanup EXIT
trap 'exit 130' INT TERM

mkdir -p "$work/w" "$WINEPREFIX" && cd "$work/w" || die "can't use $work"
mkdir all_4k all_4k_ll island rdna2_raw rdna2 rdna2_int8 rdna2_int8_static out
cp "$core" core.dll && cp "$tools"/*.exe . && cp "$root/dxc/bin/x64/"*.{exe,dll} . || die "couldn't copy the tools"
say "Preparing a temporary wine prefix..."
"$wine" wineboot -i >"$work/log" 2>&1 || { tail -n5 "$work/log" >&2; die "wine couldn't start"; }

run() { "$wine" "$@" >"$work/log" 2>&1 </dev/null || { tail -n15 "$work/log" >&2; die "failed: $*"; }; }
jobs_max="${NOEXCUSE_JOBS:-$(nproc 2>/dev/null || echo 4)}"
# passes on stdin, "folder suffix [dxc options]": compile <folder>/mlfi_4k_pass<N>_<suffix>.hlsl to <outdir>/...dxbc
export wine
compile() {   # hlsl-dir out-dir suffix options passes...
    local src=$1 dst=$2 sfx=$3 opt=$4; shift 4
    printf '%s\n' "$@" | xargs -P "$jobs_max" -I{} sh -c '
        "$wine" dxc.exe -T cs_6_6 -E "mlfi_4k_pass$1" $5 -O3 -Fo "$3/mlfi_4k_pass$1_$4.dxbc" "$2/mlfi_4k_pass$1_$4.hlsl" \
            </dev/null >"err.$1" 2>&1 && rm -f "err.$1" || { echo "pass $1:"; tail -n5 "err.$1"; exit 1; } >&2' \
        sh {} "$src" "$dst" "$sfx" "$opt" || die "shader compile failed ($src)"
}

# pass lists from setup_shaders.ps1
wmma="2 4 6 8 10 12 14 16 20 22 24 26 29 32 35 38 41 44 47 50 52 57 59 61 63 65 67 69 71 73 75 77 79 81 86 88 90 92 94 96 98
 100 102 104 106 108 110 115 117 119 121 124 127 130 133 136 139 142 145 147 154 156 158 160 162 164 166 168 170 172 174 176
 178 180 182 184 186 188"
int8="4 6 12 14 22 24 26 29 32 35 38 41 44 47 50 57 59 61 63 65 67 69 71 73 75 77 79 86 88 90 92 94 96 98 100 102 104 106 108
 115 117 119 121 124 127 130 133 136 139 142 145 154 156 158 160 162 164 166 168 170 172 174 176 178 180 182 184 186"
island=$(seq 156 186)

say "[1/4] Extracting and disassembling the shaders in AMD's DLL..."
run extract_4k_shaders.exe core.dll all_4k
n=$(find all_4k -name 'mlfi_4k_pass*.dxbc' | wc -l)
[ "$n" -ge 180 ] || die "expected 191 shaders in AMD's DLL, found $n"
printf '%s\n' $wmma $island | sort -un | xargs -P "$jobs_max" -I{} sh -c \
    '"$wine" dxc.exe -dumpbin "all_4k/mlfi_4k_pass$1.dxbc" >"all_4k_ll/mlfi_4k_pass$1.ll" 2>/dev/null </dev/null && [ -s "all_4k_ll/mlfi_4k_pass$1.ll" ]' \
    sh {} || die "disassembling failed"

say "[2/4] Building the FP16 passes..."
run transpile_fp8_island.exe all_4k_ll island
run gen_rdna3_fasternet.exe island 1 4
compile island island fp16 -enable-16bit-types $island

say "[3/4] Building the SM 6.6 passes..."
run transpile_rdna2_swm.exe all_4k_ll rdna2_raw
run patch_rdna2_fast_swm.exe rdna2_raw rdna2
run gen_rdna2_conv.exe rdna2
run gen_rdna2_fasternet.exe rdna2
compile rdna2 rdna2 rdna2 -enable-16bit-types $wmma
run pack_rdna2.exe rdna2 island out/rdna2_shaders.bin

say "[4/4] Building the INT8 passes..."
cp rdna2/*.dxbc rdna2_int8/ && cp rdna2/*.dxbc rdna2_int8_static/ && mkdir rdna2_int8_static/odd \
    && cp island/mlfi_4k_pass*_fp16.dxbc rdna2_int8_static/odd/ || die "copy failed"
run gen_rdna2_conv.exe rdna2_int8 --int8
run gen_rdna2_fasternet.exe rdna2_int8 --int8
compile rdna2_int8 rdna2_int8 rdna2 -enable-16bit-types $int8
run pack_rdna2.exe rdna2_int8 island out/rdna2_int8_shaders.bin --int8
run gen_rdna2_conv.exe rdna2_int8_static --int8-static
run gen_rdna2_fasternet.exe rdna2_int8_static --int8-static
compile rdna2_int8_static rdna2_int8_static rdna2 -enable-16bit-types $int8
compile rdna2_int8_static rdna2_int8_static/odd fp16 "" 179 181 183
run pack_rdna2.exe rdna2_int8_static rdna2_int8_static/odd out/rdna2_int8_static_shaders.bin --int8-static

for f in rdna2_shaders rdna2_int8_shaders rdna2_int8_static_shaders; do [ -s "out/$f.bin" ] || die "$f.bin was not written"; done
mkdir -p "$out" && cp -f out/*.bin "$out/" || die "couldn't write to $out"
say "Done: $out"
say "Set NOEXCUSE_MODE=balanced or NOEXCUSE_MODE=speed for a game (see noexcuse.conf)."
