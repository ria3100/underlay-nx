# What every NixOS guest of Underlay NX has: the kernel, the boot, the disk
# and the settings the Arch Linux ARM guest gets from underlay-guest.
self:
{ config, lib, pkgs, modulesPath, ... }:

let
  # This flake's own build, whatever nixpkgs the guest's configuration has,
  # so it is the one the binary cache holds and is never built in a guest.
  kernel = self.packages.${pkgs.stdenv.hostPlatform.system}.linux-underlay;
  toplevel = config.system.build.toplevel;
in
{
  boot.kernelPackages = pkgs.linuxPackagesFor kernel;

  # TERM=dumb for PID 1: otherwise systemd asks the serial console, a log
  # file on the Mac, for its size and waits a second for each answer. The
  # virtio_gpu options are on the command line rather than in modprobe.d so
  # they hold however early the module loads.
  boot.kernelParams = [
    "console=hvc0"
    "quiet"
    "TERM=dumb"
    "virtio_gpu.host_vblank=1"
    "virtio_gpu.cursor_hotspot=0"
  ];
  boot.kernelModules = [ "underlay_power" "virtiofs" ];

  # virtio-blk, ext4 and vfat are built into the kernel; a VM has no other
  # hardware for the initrd to know.
  boot.initrd.includeDefaultModules = false;

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.timeout = 0;

  # By label, so a system built once boots from any disk made for it.
  fileSystems."/" = {
    device = "/dev/disk/by-label/root";
    fsType = "ext4";
    autoResize = true;
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-label/ESP";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" ];
  };

  # A disk the Mac has made larger: the root partition grows into it before
  # it is mounted, and the filesystem with it (autoResize).
  boot.initrd.systemd.repart = {
    enable = true;
    device = "/dev/vda";
  };
  systemd.repart.partitions."50-root".Type = "root";

  # A disk made from an image holds the store but not Nix's database of it;
  # the image leaves the list at /nix-path-registration.
  boot.postBootCommands = ''
    if [ -f /nix-path-registration ]; then
      ${config.nix.package.out}/bin/nix-store --load-db < /nix-path-registration &&
        ${config.nix.package.out}/bin/nix-env -p /nix/var/nix/profiles/system --set /run/current-system &&
        rm -f /nix-path-registration
    fi
  '';

  networking.networkmanager.enable = true;
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  # The agent sets the Mac's time zone through timedated.
  time.timeZone = lib.mkDefault null;
  services.fstrim.enable = true;

  documentation.enable = lib.mkDefault false;
  programs.command-not-found.enable = lib.mkDefault false;

  # For `underlayd --kernel --initrd` (no firmware): the kernel, the initrd
  # and the command line that boots this system from its disk.
  system.build.underlayDirectBoot = pkgs.runCommand "underlay-direct-boot" { } ''
    mkdir -p $out
    ln -s ${config.boot.kernelPackages.kernel}/${config.system.boot.loader.kernelFile} $out/Image
    ln -s ${config.system.build.initialRamdisk}/${config.system.boot.loader.initrdFile} $out/initrd
    echo "init=${toplevel}/init ${toString config.boot.kernelParams}" > $out/cmdline
  '';

  system.stateVersion = "26.11";
}
