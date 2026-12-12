# The Mac's side of development: what vendor/build.sh, dist/dev-build.sh
# and dist/bundle.sh need, in place of Homebrew. Compilers stay Xcode's
# (Swift, and clang for the C parts), so the shell adds no compiler
# wrapper; the libraries come in through pkg-config and LIBRARY_PATH.
{ lib, mkShellNoCC, pkgs }:

let
  llvm = pkgs.llvmPackages_21;
  python = pkgs.python3.withPackages (p: [ p.mako p.pyyaml p.packaging ]);
  libs = with pkgs; [
    libepoxy
    vulkan-loader
    vulkan-headers
    spirv-tools
    spirv-headers
    spirv-llvm-translator
    glslang
    zstd
    llvm.llvm
    llvm.libclang
  ];
  # Mesa looks for libclang-cpp beside LLVM's libraries, in llvm-config
  # --libdir; Nix keeps them apart (nixpkgs patches in -Dclang-libdir).
  llvmLibs = pkgs.symlinkJoin {
    name = "llvm-clang-libs";
    paths = [ llvm.llvm.lib llvm.libclang.lib ];
  };
  llvmConfig = pkgs.writeShellScriptBin "llvm-config" ''
    if [ "$*" = --libdir ]; then echo ${llvmLibs}/lib; exit; fi
    exec ${llvm.llvm.dev}/bin/llvm-config "$@"
  '';
in
mkShellNoCC {
  packages = with pkgs; [
    llvmConfig
    git
    meson
    ninja
    pkg-config
    python
    llvm.llvm
    llvm.lld
    lua
    go
    rustc
    cargo
    rustfmt
    clippy
  ] ++ libs;

  shellHook = ''
    export PKG_CONFIG_PATH=${lib.makeSearchPathOutput "dev" "lib/pkgconfig" libs}:${lib.makeSearchPathOutput "dev" "share/pkgconfig" libs}
    export LIBRARY_PATH=${lib.makeLibraryPath libs}
    # Mesa's OpenCL C compiler includes clang's headers as LLVM's neighbours.
    export CPLUS_INCLUDE_PATH=${llvm.libclang.dev}/include
    # Xcode's clang and linker, not a Nix wrapper's.
    export CC=/usr/bin/clang CXX=/usr/bin/clang++
  '';
}
