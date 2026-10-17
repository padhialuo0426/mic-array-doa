{
  description = "MicArrayDoa open-source FPGA toolchain: openXC7 (yosys, nextpnr himbaechel-xilinx, prjxray) pinned through toolchain-nix";

  # toolchain-nix pins nextpnr, prjxray, prjxray-db and fasm to one mutually
  # consistent set; nixpkgs follows its lock so yosys comes from the same
  # package set. Update both by moving this rev and running `nix flake lock`.
  inputs.toolchain-nix.url = "github:openxc7/toolchain-nix/42323cb00c8b76486619695166498dfa72b1e3e2";
  inputs.nixpkgs.follows = "toolchain-nix/nixpkgs";

  outputs = { self, nixpkgs, toolchain-nix }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAll = nixpkgs.lib.genAttrs systems;
      part = "xc7z020clg400";
      toolsFor = system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          tc = toolchain-nix.packages.${system};
        in {
          inherit pkgs tc;
          # nextpnr is built with OpenMP. GCC ships omp.h, but the clang
          # stdenv on macOS needs libomp, which toolchain-nix 42323cb omits;
          # Linux uses its package unchanged.
          nextpnr = if pkgs.stdenv.cc.isClang
            then tc.nextpnr.overrideAttrs (old: { buildInputs = old.buildInputs ++ [ pkgs.llvmPackages.openmp ]; })
            else tc.nextpnr;
        };
    in {
      packages = forAll (system:
        let inherit (toolsFor system) pkgs tc nextpnr; in {
          # Only the die this board uses: toolchain-nix's zynq7 database builds
          # all five dies, xc7z100 among them. The file is named by part, as the
          # nextpnr-xilinx shim derives --device from the chipdb file name and
          # the part form carries the package the XDC pins refer to.
          chipdb = pkgs.runCommand "chipdb-${part}" { nativeBuildInputs = [ pkgs.python3 ]; } ''
            mkdir -p $out
            python3 ${nextpnr}/share/nextpnr/himbaechel/uarch/xilinx/gen/xilinx_gen.py \
              --xray ${tc.prjxray-db}/zynq7 --device xc7z020 --bba xc7z020.bba
            ${nextpnr}/bin/bbasm -l xc7z020.bba $out/chipdb-xc7z020.bin
            ln -s chipdb-xc7z020.bin $out/${part}.bin
          '';
        });

      devShells = forAll (system:
        let
          inherit (toolsFor system) pkgs tc nextpnr;
          python = pkgs.python312.withPackages (ps: with ps; [
            pyyaml textx simplejson intervaltree sortedcontainers numpy tc.fasm
            # fasm's parser imports pyximport; distutils comes from setuptools
            # on Python 3.12.
            cython setuptools
          ]);
        in {
          default = pkgs.mkShell {
            packages = [ pkgs.yosys nextpnr tc.prjxray python ];
            OSS_CHIPDB = "${self.packages.${system}.chipdb}/${part}.bin";
            PRJXRAY_DB_DIR = "${tc.prjxray-db}";
            # fasm2frames' shebang is a bare python3, so it finds prjxray, fasm
            # and their dependencies through PYTHONPATH.
            PYTHONPATH = "${tc.prjxray}/usr/share/python3:${python}/${python.sitePackages}";
          };
        });
    };
}
