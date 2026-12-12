# The NixOS image builder the app runs on a new machine's empty disk
# (host/Sources/Underlay/ImageBuild.swift), and the system it installs:
#
#   Image           the guest's kernel
#   builder.img     an initramfs: busybox, Nix and the disk tools, which
#                   runs build-image.sh and powers off
#   build-image.sh  what it runs (the app's copy wins over the builder's)
#   manifest.tar    the system: its store path, Underlay NX's source,
#                   /etc/nixos/flake.lock for it, and its binary caches
{ lib, pkgs, kernel, system, source, flakeLock, nixConf }:

let
  # The kernel's modules are an output of their own.
  modules = pkgs.makeModulesClosure {
    kernel = kernel.modules;
    firmware = pkgs.runCommand "no-firmware" { } "mkdir -p $out/lib/firmware";
    rootModules = [ "virtio_net" "virtiofs" "vfat" "nls_cp437" "nls_iso8859-1" ];
    allowMissing = true;
  };

  # util-linux and kmod before busybox: their mount, blkid, sfdisk and
  # modprobe -d.
  tools = with pkgs; [ util-linux kmod busybox e2fsprogs dosfstools curl nix ];

  udhcpc = pkgs.writeScript "udhcpc.script" (builtins.readFile ../../guest/image/udhcpc.script);

  init = pkgs.writeScript "init" ''
    #!${pkgs.busybox}/bin/sh
    export PATH=${lib.makeBinPath tools}
    mkdir -p /proc /sys /dev /tmp /run /mnt /etc/ssl/certs
    mount -t proc proc /proc
    mount -t sysfs sys /sys
    mount -t devtmpfs dev /dev
    ln -sf ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt /etc/ssl/certs/ca-certificates.crt
    ln -sf ${udhcpc} /etc/udhcpc.script
    ln -sf ${pkgs.busybox}/bin/sh /bin/sh 2>/dev/null || { mkdir -p /bin; ln -sf ${pkgs.busybox}/bin/sh /bin/sh; }
    for m in virtio_net virtiofs vfat nls_cp437 nls_iso8859-1; do
      modprobe -d ${modules} "$m"
    done
    sh ${./build-image.sh} || echo "underlay-image: FAILED: the builder stopped" > /dev/console
    sync
    poweroff -f
  '';

  initrd = pkgs.makeInitrd {
    contents = [{ object = init; symlink = "/init"; }];
    compressor = "zstd";
  };

  manifest = pkgs.runCommand "nixos-manifest.tar" { nativeBuildInputs = [ pkgs.gnutar ]; } ''
    mkdir m
    echo ${system} > m/system
    echo ${source} > m/source
    cp ${flakeLock} m/flake.lock
    cp ${nixConf} m/nix.conf
    tar -C m -cf $out system source flake.lock nix.conf
  '';
in
pkgs.runCommand "underlay-nx-builder" { } ''
  mkdir -p $out
  cp ${kernel}/Image $out/Image
  cp ${initrd}/initrd $out/builder.img
  cp ${./build-image.sh} $out/build-image.sh
  cp ${manifest} $out/manifest.tar
''
