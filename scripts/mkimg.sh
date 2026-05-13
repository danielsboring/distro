#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Build a raw, MBR-partitioned disk image with a single ext4 partition,
# kernel + initramfs + rootfs copied in, and SYSLINUX (extlinux) installed.
# This step needs root for loop-mount + extlinux install; we use sudo.
#
# Output: build/<profile>/out/dbos-<profile>-<date>.img
set -eu
. "$DBOS_ROOT/scripts/lib.sh"

ROOT="$DBOS_PROFILE_BUILD/rootfs"
KBUILD="$DBOS_PROFILE_BUILD/kernel/build"
INITRAMFS="$DBOS_PROFILE_BUILD/initramfs.cpio.gz"
OUT="$DBOS_PROFILE_BUILD/out"
: "${DBOS_VERSION:?config/version not loaded}"
IMG="$OUT/dbos-$DBOS_PROFILE-$DBOS_VERSION.img"

# Derive a deterministic ext4 UUID from SOURCE_DATE_EPOCH + version + profile.
# Without this, mkfs.ext4 picks a random UUID and identical inputs produce
# byte-different images. mkfs.ext4 (e2fsprogs ≥1.45) also honors
# SOURCE_DATE_EPOCH for superblock + inode timestamps, which we inherit
# from lib.sh.
UUID_HEX=$(printf 'DBOS:%s:%s:%s' "$DBOS_VERSION" "$DBOS_PROFILE" "$SOURCE_DATE_EPOCH" \
    | sha256sum | cut -c1-32)
IMG_UUID=$(printf '%s-%s-%s-%s-%s' \
    "$(printf '%s' "$UUID_HEX" | cut -c1-8)" \
    "$(printf '%s' "$UUID_HEX" | cut -c9-12)" \
    "$(printf '%s' "$UUID_HEX" | cut -c13-16)" \
    "$(printf '%s' "$UUID_HEX" | cut -c17-20)" \
    "$(printf '%s' "$UUID_HEX" | cut -c21-32)")

# Sized to fit comfortably; raise if a profile grows. truncate creates a sparse
# file so the on-disk cost is just the data we put in.
SIZE_MB=512

rm -f "$IMG"
truncate -s "${SIZE_MB}M" "$IMG"

# Single primary ext4 partition starting at 1 MiB.
sfdisk "$IMG" <<EOF
label: dos
unit: sectors

start=2048, type=83, bootable
EOF

LOOP=$(sudo losetup --show -f -P "$IMG")
trap 'sudo umount /mnt/dbos-$$ 2>/dev/null || true; sudo losetup -d "$LOOP" 2>/dev/null || true; rmdir /mnt/dbos-$$ 2>/dev/null || true' EXIT

sudo mkfs.ext4 -q -L "$DBOS_ROOTFS_LABEL" -U "$IMG_UUID" -E hash_seed="$IMG_UUID" "${LOOP}p1"
sudo mkdir -p "/mnt/dbos-$$"
sudo mount "${LOOP}p1" "/mnt/dbos-$$"

# Copy rootfs + boot bits.
sudo cp -a "$ROOT/." "/mnt/dbos-$$/"
sudo mkdir -p "/mnt/dbos-$$/boot"
sudo cp "$KBUILD/arch/x86/boot/bzImage" "/mnt/dbos-$$/boot/bzImage"
sudo cp "$INITRAMFS"                    "/mnt/dbos-$$/boot/initramfs.cpio.gz"

# extlinux config.
sudo tee "/mnt/dbos-$$/boot/extlinux.conf" >/dev/null <<EOF
DEFAULT dbos
PROMPT 0
TIMEOUT 30

LABEL dbos
    LINUX /boot/bzImage
    INITRD /boot/initramfs.cpio.gz
    APPEND root=LABEL=$DBOS_ROOTFS_LABEL dbos.boot=disk quiet

LABEL serial
    LINUX /boot/bzImage
    INITRD /boot/initramfs.cpio.gz
    APPEND root=LABEL=$DBOS_ROOTFS_LABEL dbos.boot=disk console=ttyS0,115200
EOF

# Install extlinux into the partition.
sudo extlinux --install "/mnt/dbos-$$/boot"

sudo umount "/mnt/dbos-$$"

# Write MBR boot code so BIOS hands off to extlinux.
for mbr in /usr/lib/syslinux/bios/mbr.bin /usr/share/syslinux/mbr.bin /usr/lib/ISOLINUX/mbr.bin; do
    [ -f "$mbr" ] || continue
    sudo dd if="$mbr" of="$LOOP" bs=440 count=1 conv=notrunc status=none
    break
done

sudo losetup -d "$LOOP"
rmdir "/mnt/dbos-$$" 2>/dev/null || true
trap - EXIT

log "disk image: $IMG"
