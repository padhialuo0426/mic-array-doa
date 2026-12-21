#!/usr/bin/env bash
# Vivado 2025.2 on the x86-64 Ubuntu 24.04 OrbStack guest.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
vivado_dir=${XILINX_VIVADO:-/opt/Xilinx/2025.2/Vivado}
out=${1:?usage: vivado-orb.sh NEW_OUTPUT_DIR}
mkdir -p "$(dirname "$out")"
mkdir "$out"
export MIC_BUILD_DIR=$(cd "$out" && pwd)
cd "$MIC_BUILD_DIR"
set +u
source "$vivado_dir/settings64.sh"
set -u
# Keep the allocator consistent when Vivado loads libudev dynamically.
# Only this process tree is affected.
alloc="$vivado_dir/lib/lnx64.o/libtcmalloc.so.4"
udev=/lib/x86_64-linux-gnu/libudev.so.1
test -r "$alloc" && test -r "$udev" || { echo "Missing $alloc or $udev" >&2; exit 1; }
LD_PRELOAD="$alloc:$udev" "$vivado_dir/bin/vivado" -mode batch -nojournal \
    -log vivado.log -source "$root/hw/build.tcl" 2>&1 | tee console.log
grep -qx MIC_HARDWARE_BUILD_OK console.log
test -s top.bit && test -s top.xsa
if grep -Eq '^CDC-[0-9]+[[:space:]]+Critical' cdc.rpt; then
    echo 'Check critical crossings in cdc.rpt' >&2
    exit 1
fi
