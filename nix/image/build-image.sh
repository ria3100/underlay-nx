#!/bin/sh
# Builds a NixOS guest disk: partitions the VM's empty disk as the Arch
# Linux ARM builder does, fetches a system Underlay NX built (its store
# paths, from binary caches, signatures checked), and makes it bootable.
# Runs in the builder's initramfs (default.nix here), as root, with a
# virtio-fs share tagged image at /share holding:
#
#   /share/manifest.tar   the system to install, for when the latest
#                         release's cannot be fetched: system (its store
#                         path), source (Underlay NX's flake), flake.lock
#                         and nix.conf (its binary caches and their keys)
#   /share/build-image.sh optional: this script, newer than the builder's
#
# and, optionally, a share tagged cache: a binary cache with the paths no
# public cache has, signed with the key in its key.pub.
set -eu

MANIFEST_URL=https://github.com/ria3100/underlay-nx/releases/latest/download/nixos-manifest.tar
DISK=/dev/vda
ESP_MIB=512

log() { echo "underlay-image: $*" > /dev/console; }
die() { trap - EXIT; log "FAILED: $*"; sleep 2; poweroff -f; }
trap 'rc=$?; [ "$rc" = 0 ] || die "a step failed (status $rc)"' EXIT

mkdir -p /share /cache
grep -q " /share " /proc/mounts || mount -t virtiofs image /share || die "no share tagged image"
if [ -z "${UNDERLAY_IMAGE_SCRIPT:-}" ] && [ -f /share/build-image.sh ]; then
    UNDERLAY_IMAGE_SCRIPT=1 exec /bin/sh /share/build-image.sh
fi
mount -t virtiofs -o ro cache /cache 2>/dev/null || rmdir /cache

for i in /sys/class/net/*; do
    n=${i##*/}; [ "$n" = lo ] && continue
    ip link set "$n" up
    udhcpc -q -n -t 10 -i "$n" -s /etc/udhcpc.script >/dev/null && break
done

log "partitioning $DISK"
sfdisk --quiet --label gpt "$DISK" <<PARTS
size=${ESP_MIB}MiB, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name=esp
type=B921B045-1DF0-41C3-AF44-4C6F280D3FAE, name=root
PARTS
ESP=${DISK}1
ROOT=${DISK}2
sleep 1
mkfs.fat -F 32 -n ESP "$ESP" >/dev/null
mkfs.ext4 -q -L root "$ROOT"
mkdir -p /mnt
mount "$ROOT" /mnt
mkdir -p /mnt/boot
mount "$ESP" /mnt/boot

# The latest release's system, or the app's own.
mkdir -p /tmp/manifest
if curl -fsSL --retry 2 --connect-timeout 10 -o /tmp/manifest.tar "$MANIFEST_URL" 2>/dev/null &&
    tar -xf /tmp/manifest.tar -C /tmp/manifest system source flake.lock nix.conf 2>/dev/null; then
    log "manifest from the latest release"
else
    rm -rf /tmp/manifest && mkdir -p /tmp/manifest
    tar -xf /share/manifest.tar -C /tmp/manifest || die "the app has no system to install"
fi
read -r SYSTEM < /tmp/manifest/system
read -r SOURCE < /tmp/manifest/source

mkdir -p /mnt/var/tmp /tmp/home
export HOME=/tmp/home TMPDIR=/mnt/var/tmp SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
# Fetched, never built: a path no cache has fails the build (max-jobs 0).
NIX_CONFIG="$(cat /tmp/manifest/nix.conf)
experimental-features = nix-command
sandbox = false
build-users-group =
max-jobs = 0
connect-timeout = 15
download-attempts = 5"
# The app's cache is as trusted as the app that carries it, key and all.
[ -d /cache ] && NIX_CONFIG="$NIX_CONFIG
extra-substituters = file:///cache
extra-trusted-public-keys = $(cat /cache/key.pub)"
export NIX_CONFIG

log "downloading"
# How many paths there are to fetch, for the progress.
total=$(nix-store --store /mnt --realise --dry-run "$SYSTEM" 2>&1 |
    sed -n 's/^these \([0-9]*\) paths will be fetched.*/\1/p; s/^this path will be fetched.*/1/p' | head -1)
: > /tmp/fetch.log
( nix-store --store /mnt --realise "$SYSTEM" "$SOURCE" > /dev/null 2> /tmp/fetch.log; echo $? > /tmp/fetch.rc ) &
fetch=$!
while kill -0 $fetch 2>/dev/null; do
    sleep 1
    log "downloaded $(grep -c "^copying path" /tmp/fetch.log) of ${total:-0} paths"
done
wait $fetch || true
if [ "$(cat /tmp/fetch.rc)" != 0 ]; then
    tail -5 /tmp/fetch.log > /dev/console
    die "the system could not be downloaded; is the Mac online?"
fi

log "installing"
# The system's profile, as nixos-install leaves it; Nix's own link to the
# profiles as a root of its garbage collector, as the guest sees them.
mkdir -p /mnt/nix/var/nix/profiles /mnt/nix/var/nix/gcroots /mnt/etc/nixos /mnt/root
ln -sfn "$SYSTEM" /mnt/nix/var/nix/profiles/system-1-link
ln -sfn system-1-link /mnt/nix/var/nix/profiles/system
ln -sfn /nix/var/nix/profiles /mnt/nix/var/nix/gcroots/profiles
touch /mnt/etc/NIXOS
install -m 644 "/mnt$SOURCE/nix/guest/flake.nix" "/mnt$SOURCE/nix/guest/configuration.nix" \
    "/mnt$SOURCE/nix/guest/local.nix" /mnt/etc/nixos/
install -m 644 /tmp/manifest/flake.lock /mnt/etc/nixos/flake.lock

log "boot loader"
# systemd-boot, laid out as NixOS's installer lays it out, so the first
# nixos-rebuild takes it over.
efi=$(readlink "/mnt$SYSTEM/systemd")/lib/systemd/boot/efi/systemd-bootaa64.efi
for d in EFI/BOOT/BOOTAA64.EFI EFI/systemd/systemd-bootaa64.efi; do
    mkdir -p "/mnt/boot/${d%/*}"
    cp "/mnt$efi" "/mnt/boot/$d"
done
mkdir -p /mnt/boot/EFI/nixos /mnt/boot/loader/entries
cp "/mnt$(readlink "/mnt$SYSTEM/kernel")" /mnt/boot/EFI/nixos/kernel.efi
cp "/mnt$(readlink "/mnt$SYSTEM/initrd")" /mnt/boot/EFI/nixos/initrd.efi
cat > /mnt/boot/loader/loader.conf <<CONF
default nixos-generation-1.conf
timeout 0
editor no
CONF
cat > /mnt/boot/loader/entries/nixos-generation-1.conf <<CONF
title NixOS
linux /EFI/nixos/kernel.efi
initrd /EFI/nixos/initrd.efi
options init=$SYSTEM/init $(cat "/mnt$SYSTEM/kernel-params")
CONF

log "system"
rm -rf /mnt/var/tmp/* /tmp/home
fstrim /mnt/boot >/dev/null 2>&1 || true
fstrim /mnt >/dev/null 2>&1 || true
umount /mnt/boot
umount /mnt || { log "unmounting lazily"; umount -l /mnt; }
sync
log "done"
