# A machine whose disk is encrypted, as the app's settings make it: LUKS2
# on the root partition, opened in the initrd with the key the Mac gives
# (the agent's `unlock`, unlock.rs, which has the whole of it), or with the
# passphrase typed on the console when the Mac has none to give. The
# agent's `disk-prepare` writes /etc/nixos/disk.nix with the two options
# below and builds the system; on the next start the same `unlock`
# encrypts the partition in place, then opens it from then on.
#
# The root filesystem is found by its label, as on a plain disk: inside
# the volume it is the same filesystem, and /dev/mapper/root has it.
self:
{ config, lib, pkgs, ... }:

let
  cfg = config.underlay.disk;
  agent = self.packages.${pkgs.stdenv.hostPlatform.system}.underlay-agent;
  systemd = config.boot.initrd.systemd.package;
in
{
  options.underlay.disk = {
    volume = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "The UUID of the LUKS2 volume the root partition is, or is to be at the next start.";
    };
    partition = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "The PARTUUID of the root partition, for encrypting it in place.";
    };
  };

  config = lib.mkIf (cfg.volume != null) {
    boot.initrd.kernelModules = [ "dm_crypt" "vmw_vsock_virtio_transport" ];
    # What unlock.rs runs by name.
    boot.initrd.systemd.initrdBin = [ pkgs.cryptsetup pkgs.e2fsprogs ];
    boot.initrd.systemd.storePaths = [
      "${agent}/lib/underlay/underlay-agent"
      "${systemd}/lib/systemd/systemd-cryptsetup"
    ];

    boot.initrd.systemd.services.underlay-unlock = {
      description = "Open the encrypted disk";
      wantedBy = [ "initrd.target" ];
      after = [ "systemd-modules-load.service" "systemd-udevd.service" "systemd-repart.service" ];
      before = [ "sysroot.mount" "systemd-fsck-root.service" "initrd-root-device.target" ];
      unitConfig.DefaultDependencies = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        StandardOutput = "journal+console";
      };
      # The Mac's key (or a disk still to be encrypted, which is then
      # encrypted, or left as it was); otherwise the passphrase, asked for
      # on the console until it is right.
      script = ''
        ${agent}/lib/underlay/underlay-agent unlock \
          UUID=${cfg.volume}:root:allow-discards \
          ${lib.optionalString (cfg.partition != null) "PARTUUID=${cfg.partition}"} && exit 0
        exec ${systemd}/lib/systemd/systemd-cryptsetup attach root /dev/disk/by-uuid/${cfg.volume} - discard,tries=0
      '';
    };

    # The root filesystem waits for the volume however long it takes to be
    # opened, or encrypted: about a minute for each 50 GB.
    fileSystems."/".options = [ "x-systemd.device-timeout=0" ];
  };
}
