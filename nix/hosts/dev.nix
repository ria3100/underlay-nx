# A machine for trying the guest out by hand (phase 1): an account with a
# known password, and a disk image made at build time instead of by the
# app's builder. Not for anyone else's use.
{ config, lib, pkgs, modulesPath, ... }:

let
  toplevel = config.system.build.toplevel;
  efi = "${pkgs.systemd}/lib/systemd/boot/efi/systemd-bootaa64.efi";
  params = toString config.boot.kernelParams;
  # Named as NixOS's own systemd-boot installer names them, so the first
  # nixos-rebuild takes them over.
  loaderConf = pkgs.writeText "loader.conf" ''
    default nixos-generation-1.conf
    timeout 0
    editor no
  '';
  entry = pkgs.writeText "nixos-generation-1.conf" ''
    title NixOS
    linux /EFI/nixos/kernel.efi
    initrd /EFI/nixos/initrd.efi
    options init=${toplevel}/init ${params}
  '';
in
{
  imports = [ "${modulesPath}/image/repart.nix" ];

  networking.hostName = "underlay-nx-dev";

  # A group of its own with GID 1000, as useradd -U makes it: the owner the
  # Mac's shared folders have in the guest (underlayd --share-owner).
  users.groups.dev.gid = 1000;
  users.users.dev = {
    isNormalUser = true;
    uid = 1000;
    group = "dev";
    extraGroups = [ "wheel" ];
    initialPassword = "dev";
  };

  # The same layout the app's builders make: an ESP and an arm64 root of
  # the discoverable type, labelled as fileSystems expects.
  image.repart = {
    enable = true;
    name = "underlay-nx-dev";
    partitions = {
      "10-esp" = {
        contents = {
          "/EFI/BOOT/BOOTAA64.EFI".source = efi;
          "/EFI/systemd/systemd-bootaa64.efi".source = efi;
          "/EFI/nixos/kernel.efi".source =
            "${config.boot.kernelPackages.kernel}/${config.system.boot.loader.kernelFile}";
          "/EFI/nixos/initrd.efi".source =
            "${config.system.build.initialRamdisk}/${config.system.boot.loader.initrdFile}";
          "/loader/loader.conf".source = loaderConf;
          "/loader/entries/nixos-generation-1.conf".source = entry;
        };
        repartConfig = {
          Type = "esp";
          Format = "vfat";
          Label = "ESP";
          SizeMinBytes = "512M";
        };
      };
      "20-root" = {
        storePaths = [ toplevel ];
        contents."/nix-path-registration".source =
          "${pkgs.closureInfo { rootPaths = [ toplevel ]; }}/registration";
        repartConfig = {
          Type = "root";
          Format = "ext4";
          Label = "root";
          Minimize = "guess";
        };
      };
    };
  };
}
