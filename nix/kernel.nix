# The guest kernel: the same source, patches and configuration as the Arch
# Linux ARM package (guest/kernel/PKGBUILD), built by Nix. When upstream
# moves the PKGBUILD to a new kernel, move version and the two hashes here
# with it; the patches and the configuration are read from guest/kernel.
# NixOS overrides a kernel with features of its own (boot.kernel.features),
# which pass through; its other arguments are not this kernel's.
{ lib, stdenv, buildPackages, fetchurl, linuxManualConfig, flex, bison, perl, bc
, features ? { }, ... }:

let
  version = "7.3.8";
  series = lib.versions.majorMinor version;
  major = lib.versions.major version;

  src = fetchurl {
    url = "https://www.kernel.org/pub/linux/kernel/v${major}.x/linux-${series}.tar.xz";
    sha256 = "87363c24f10e06321eb362765521094e94471f6bff8bce2d6b3e40f39f004953";
  };

  dir = ../guest/kernel;

  # In the PKGBUILD's order: the stable update, ALARM's, then Underlay's.
  patches = [
    (fetchurl {
      url = "https://www.kernel.org/pub/linux/kernel/v${major}.x/patch-${version}.xz";
      sha256 = "3ae93412aa342bc40fe1bc372308c435505c01b2e266b73c01f55d2ef801523c";
    })
  ] ++ map (name: dir + "/${name}") (lib.sort lib.lessThan
    (lib.filter (lib.hasSuffix ".patch") (lib.attrNames (builtins.readDir dir))));

  # ALARM's configuration with underlay.config merged over it, as the
  # PKGBUILD's prepare() makes it, then what NixOS needs on top.
  configfile = stdenv.mkDerivation {
    pname = "linux-underlay-config";
    inherit version src patches;
    depsBuildBuild = [ buildPackages.stdenv.cc ];
    nativeBuildInputs = [ flex bison perl bc ];
    dontConfigure = true;
    buildPhase = ''
      runHook preBuild
      export ARCH=arm64
      cp ${dir}/config .config
      chmod u+w .config
      cat ${dir}/underlay.config ${./kernel/nixos.config} > fragments.config
      scripts/kconfig/merge_config.sh -m .config fragments.config
      make olddefconfig
      # Fail if a requested option did not stick, as the PKGBUILD does.
      while IFS= read -r line; do
        [[ $line == CONFIG_* ]] || continue
        grep -qx -- "$line" .config || { echo "not applied: $line"; exit 1; }
      done < fragments.config
      runHook postBuild
    '';
    installPhase = ''
      cp .config $out
    '';
  };
in
linuxManualConfig {
  inherit version src configfile;
  # The configuration builds the EFI stub (CONFIG_EFI_STUB), which
  # systemd-boot needs; NixOS asks the kernel's features, not its config.
  features = { efiBootStub = true; } // features;
  modDirVersion = "${version}-underlay";
  kernelPatches = map (p: { name = baseNameOf (toString p); patch = p; }) patches;
  # NixOS reads the configuration to check the options it requires.
  allowImportFromDerivation = true;
}
