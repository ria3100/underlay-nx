# What every NixOS guest of Underlay NX has: the kernel, the boot, the disk
# and the settings the Arch Linux ARM guest gets from underlay-guest.
self:
{ config, lib, pkgs, modulesPath, ... }:

let
  # This flake's own build, whatever nixpkgs the guest's configuration has,
  # so it is the one the binary cache holds and is never built in a guest.
  ours = self.packages.${pkgs.stdenv.hostPlatform.system};
  kernel = ours.linux-underlay;
  agent = ours.underlay-agent;
  toplevel = config.system.build.toplevel;
  guest = ../../guest/underlay-guest;

  # GL through Zink on Venus, and Venus presenting on the calling thread
  # (guest/underlay-guest/50-underlay-mesa.conf says why).
  mesa = {
    MESA_LOADER_DRIVER_OVERRIDE = "zink";
    MESA_GL_VERSION_OVERRIDE = "4.6";
    MESA_GLES_VERSION_OVERRIDE = "3.2";
    MESA_GLSL_VERSION_OVERRIDE = "460";
    VN_PERF = "no_async_present";
  };

  # Touch ID on the Mac for a password prompt (touch.rs in the agent): tried
  # before the password, and passed over unless the Mac says yes.
  touchRule = service: {
    order = config.security.pam.services.${service}.rules.auth.unix.order - 10;
    control = "sufficient";
    modulePath = "${pkgs.pam}/lib/security/pam_exec.so";
    args = [ "quiet" "${agent}/lib/underlay/underlay-agent" "touch" ];
  };
in
{
  boot.kernelPackages = pkgs.linuxPackagesFor kernel;

  # TERM=dumb for PID 1: otherwise systemd asks the serial console, a log
  # file on the Mac, for its size and waits a second for each answer. The
  # virtio_gpu options are on the command line rather than in modprobe.d so
  # they hold however early the module loads.
  #
  # SYSTEMD_DEFAULT_MOUNT_RATE_LIMIT_BURST goes to PID 1's environment, in
  # the initrd and after it. systemd starts no mount while the mount table
  # has changed more than 5 times in a second (the default), and the
  # credentials each early service mounts and unmounts are more than that:
  # /sysroot and then /boot each waited out the rest of the second, 1.7 s
  # of a 3.7 s boot.
  boot.kernelParams = [
    "console=hvc0"
    "quiet"
    "TERM=dumb"
    "virtio_gpu.host_vblank=1"
    "virtio_gpu.cursor_hotspot=0"
    "SYSTEMD_DEFAULT_MOUNT_RATE_LIMIT_BURST=32"
  ];
  # virtio_balloon reports the guest's free pages, which underlayd gives
  # back to macOS (free page reporting).
  boot.kernelModules = [ "underlay_power" "virtiofs" "virtio_balloon" ];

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
    # Deleted files give their space back to the Mac at once: the disk is a
    # sparse file there. A build's temporary files can be several times the
    # image it makes, which the weekly fstrim would return only days later.
    options = [ "discard" ];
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

  # The first user account, and the desktop the app's first run chose
  # (firstboot.sh). Not stopped or restarted by the switch it starts.
  systemd.services.underlay-firstboot = {
    description = "Make the first user account";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-vconsole-setup.service" "systemd-user-sessions.service" "systemd-growfs-root.service" ];
    before = [ "getty@tty1.service" ];
    unitConfig.ConditionPathExists = "!/var/lib/underlay/user-created";
    restartIfChanged = false;
    stopIfChanged = false;
    path = [
      pkgs.bash pkgs.coreutils pkgs.gawk pkgs.shadow pkgs.getent pkgs.hostname pkgs.git
      config.nix.package config.system.build.nixos-rebuild config.systemd.package
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.bash}/bin/bash ${./firstboot.sh}";
      StandardInput = "tty";
      StandardOutput = "tty";
      StandardError = "inherit";
      TTYPath = "/dev/tty1";
      TTYReset = true;
      TTYVHangup = true;
    };
  };
  users.mutableUsers = true;

  # The sources /etc/nixos/flake.lock names, so the guest evaluates its
  # configuration without downloading them, at the revision its system was
  # built from.
  system.extraDependencies = [ self.outPath self.inputs.nixpkgs.outPath ];

  # The agent: power, the clock, the battery, the clipboard, ports and
  # commands for the Mac, mac-open (guest/underlay-agent).
  systemd.services.underlay-agent = {
    description = "Underlay guest agent";
    wantedBy = [ "multi-user.target" ];
    # What it runs by name: systemd-run and systemctl, modprobe, timeout,
    # findmnt and cryptsetup, update-desktop-database.
    path = with pkgs; [ systemd kmod coreutils util-linux cryptsetup desktop-file-utils ];
    serviceConfig = {
      ExecStart = "${agent}/lib/underlay/underlay-agent";
      Restart = "always";
      RestartSec = 1;
      NoNewPrivileges = true;
      # Read-only, not hidden: the clipboard helpers connect to the Wayland
      # sockets in /run/user.
      ProtectHome = "read-only";
      PrivateTmp = true;
    };
  };
  services.dbus.packages = [ agent ];
  environment.systemPackages = [ agent ];

  security.pam.services.sudo.rules.auth.underlay = touchRule "sudo";
  security.pam.services.polkit-1 = lib.mkIf config.security.polkit.enable {
    rules.auth.underlay = touchRule "polkit-1";
  };

  # The Mac's applications in the desktops' launchers (macapps.rs).
  systemd.tmpfiles.rules = [
    "d /var/lib/underlay/share/applications 0755 root root -"
    "d /var/lib/underlay/share/underlay/mac-apps 0755 root root -"
  ];

  # The Mac's shared folders: every virtio-fs tag mac-NAME at /mnt/mac/NAME.
  systemd.services.underlay-shares = {
    description = "Mount the folders the Mac shares";
    after = [ "local-fs.target" "systemd-modules-load.service" ];
    before = [ "multi-user.target" ];
    wantedBy = [ "multi-user.target" ];
    path = with pkgs; [ util-linux coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.runtimeShell} ${guest}/mount-shares";
    };
  };

  # Suspend as logind runs it, with the Mac's sleep in place of the
  # guest's own (suspend.rs in the agent).
  systemd.services.systemd-suspend.serviceConfig.ExecStart = [
    ""
    "${agent}/lib/underlay/underlay-agent suspend"
  ];
  systemd.sleep.settings.Sleep = {
    AllowHibernation = "no";
    AllowSuspendThenHibernate = "no";
    AllowHybridSleep = "no";
  };
  # The power key is how the Mac asks the guest to shut down.
  services.logind.settings.Login = {
    HandlePowerKey = "poweroff";
    PowerKeyIgnoreInhibited = "yes";
  };

  # Nothing answers on the serial console, a log file on the Mac.
  systemd.services."serial-getty@hvc0".environment.TERM = "vt220";
  # machinectl's image store, which waits out the mount rate limit at boot.
  systemd.suppressedSystemUnits = [ "var-lib-machines.mount" ];

  hardware.graphics.enable = true;
  environment.sessionVariables = mesa // {
    # Where the agent writes the Mac's applications' launcher entries.
    XDG_DATA_DIRS = [ "/var/lib/underlay/share" ];
  };
  environment.etc."environment.d/50-underlay-mesa.conf".text =
    lib.concatStrings (lib.mapAttrsToList (k: v: "${k}=${v}\n") mesa);
  # /etc/libinput reads this one file only.
  environment.etc."libinput/local-overrides.quirks".source = "${guest}/50-underlay.quirks";

  # The console's 8x16 font is unreadably small on a Retina panel.
  console.font = "ter-v32n";
  console.packages = [ pkgs.terminus_font ];
  i18n.defaultLocale = lib.mkDefault "en_US.UTF-8";

  networking.networkmanager.enable = true;
  # The guest's network is gvproxy's user-mode NAT: nothing outside the Mac
  # reaches it, and the Mac reaches the ports the agent reports, on its own
  # localhost, which a firewall in the guest would refuse (ports.rs). Arch
  # Linux ARM has none either.
  networking.firewall.enable = lib.mkDefault false;
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  # The agent sets the Mac's time zone through timedated.
  time.timeZone = lib.mkDefault null;
  services.fstrim.enable = true;

  # The page cache would grow to the whole of the guest's memory and keep
  # it, from the Mac. Every 30 seconds, the file pages above a share of the
  # memory (25%, LIMIT_PERCENT) are reclaimed, the least recently used
  # first; freed, they go back to the Mac (virtio_balloon, free page
  # reporting). Anonymous memory is left alone: there is no swap.
  systemd.services.underlay-file-cache = {
    description = "Keep the page cache within a share of the memory";
    environment.LIMIT_PERCENT = "25";
    path = [ pkgs.gawk ];
    serviceConfig.Type = "oneshot";
    script = ''
      total=$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo)
      file=$(awk '/^(Active|Inactive)\(file\):/ { s += $2 } END { print s }' /proc/meminfo)
      excess=$(( file - total * LIMIT_PERCENT / 100 ))
      # Less than 64 MiB over is not worth a pass.
      [ "$excess" -gt 65536 ] || exit 0
      # memory.reclaim says EAGAIN when it got less than asked: not a failure.
      echo "''${excess}K swappiness=0" > /sys/fs/cgroup/memory.reclaim 2>/dev/null || true
    '';
  };
  systemd.timers.underlay-file-cache = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "30s";
      AccuracySec = "5s";
    };
  };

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
