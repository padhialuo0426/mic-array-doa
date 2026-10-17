#!/usr/bin/env bash
# Open-source bitstream build: yosys, nextpnr (openXC7 himbaechel-xilinx,
# called through its nextpnr-xilinx shim) and prjxray, all from the Nix
# toolchain pinned by flake.nix/flake.lock. Output: build/oss/top.bit
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
# Outside the devshell, re-run inside it: same tools on Linux and macOS.
if [ -z "${OSS_CHIPDB:-}" ]; then
  exec nix develop "$root" --command "$0" "$@"
fi
out=$root/build/oss; mkdir -p "$out"; cd "$out"
part=xc7z020clg400-2

yosys -l synth.log -p "read_verilog -sv $root/hw/rtl/*.v $root/hw/oss/*.v; synth_xilinx -flatten -abc9 -arch xc7 -top top; write_json top.json" > /dev/null
# Data in block-RAM parity bits read back as 0 with the earlier toolchain (seen
# on the board); keep refusing any RAMB whose DIP inputs carry data.
python3 -c 'import json,sys; m=json.load(open("top.json"))["modules"]["top"]["cells"]; bad=[n for n,c in m.items() if c["type"].startswith("RAMB") and any(isinstance(b,int) for p in ("DIPADIP","DIPBDIP") for b in c["connections"].get(p,[]))]; sys.exit("BRAM parity bits used: "+" ".join(bad)) if bad else None'

nextpnr-xilinx --chipdb "$OSS_CHIPDB" --xdc "$root/hw/oss/oss.xdc" --json top.json --write top_routed.json \
  --fasm top.fasm --freq 100 --seed "${SEED:-1}" > pnr.log 2>&1 || { tail -40 pnr.log; exit 1; }
grep 'Max frequency for clock' pnr.log | tail -2
# nextpnr reports a timing failure but still writes the FASM.
if grep 'Max frequency for clock' pnr.log | tail -2 | grep -q FAIL; then echo 'timing failed: try another SEED' >&2; exit 1; fi
# The video MMCM must use its internal CLKFBOUT->CLKFBIN loop. An earlier
# toolchain tied CLKFBIN to VCC instead and the MMCM never locked on the board.
grep -q 'MMCM_CLKFBIN\.CMT_LR_[A-Z_]*_CLKFBOUT2IN' top.fasm || { echo 'MMCM has no internal feedback path' >&2; exit 1; }

if [ "$(uname)" = Darwin ]; then
  # On macOS, nixpkgs' Python aborts in libffi when ctypes creates a callback,
  # which fasm's antlr parser does. Make that import fail so fasm falls back to
  # its pure-Python textX parser (same result, about 17 s instead of 4 s).
  python3 - "$(command -v fasm2frames)" --part $part --db-root "$PRJXRAY_DB_DIR/zynq7" top.fasm > top.frames <<'EOF'
import runpy, sys
class NoAntlr:
    def find_spec(self, name, path, target=None):
        if name == "fasm.parser.antlr":
            raise ImportError("fasm antlr parser disabled on macOS: libffi closures abort")
sys.meta_path.insert(0, NoAntlr())
script = sys.argv[1]; sys.argv = sys.argv[1:]
runpy.run_path(script, run_name="__main__")
EOF
else
  fasm2frames --part $part --db-root "$PRJXRAY_DB_DIR/zynq7" top.fasm > top.frames
fi
xc7frames2bit --part_file "$PRJXRAY_DB_DIR/zynq7/$part/part.yaml" --part_name $part \
  --frm_file top.frames --output_file top.bit
ls -la "$out/top.bit"
