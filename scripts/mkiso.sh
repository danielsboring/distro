#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Build a hybrid bootable ISO using ISOLINUX + a squashfs of the rootfs.
# Output: build/<profile>/out/dbos-<profile>-<date>.iso
set -eu
. "$DBOS_ROOT/scripts/lib.sh"

ROOT="$DBOS_PROFILE_BUILD/rootfs"
KBUILD="$DBOS_PROFILE_BUILD/kernel/build"
INITRAMFS="$DBOS_PROFILE_BUILD/initramfs.cpio.gz"
ISODIR="$DBOS_PROFILE_BUILD/iso"
OUT="$DBOS_PROFILE_BUILD/out"
: "${DBOS_VERSION:?config/version not loaded}"
ISO="$OUT/dbos-$DBOS_PROFILE-$DBOS_VERSION.iso"

[ -d "$ROOT" ] || die "rootfs missing"
[ -f "$KBUILD/arch/x86/boot/bzImage" ] || die "bzImage missing"
[ -f "$INITRAMFS" ] || die "initramfs missing"

# 1. Stage kernel + initramfs. The initramfs IS the rootfs (live mode runs
#    in RAM), so there's no separate squashfs payload on the ISO.
mkdir -p "$ISODIR/boot" "$ISODIR/isolinux"
cp "$KBUILD/arch/x86/boot/bzImage" "$ISODIR/boot/bzImage"
cp "$INITRAMFS"                    "$ISODIR/boot/initramfs.cpio.gz"

# 3. ISOLINUX bootloader. The host system must have syslinux installed; we
#    pull the .bin/.c32 modules from there.
SYSLINUX_DIR=""
for cand in /usr/lib/syslinux/bios /usr/share/syslinux /usr/lib/ISOLINUX; do
    [ -d "$cand" ] || continue
    [ -f "$cand/isolinux.bin" ] || [ -f "$cand/../bios/isolinux.bin" ] || continue
    SYSLINUX_DIR=$cand
    break
done
[ -n "$SYSLINUX_DIR" ] || die "syslinux/isolinux files not found on host"

cp "$SYSLINUX_DIR"/isolinux.bin   "$ISODIR/isolinux/" 2>/dev/null || \
    cp /usr/lib/ISOLINUX/isolinux.bin "$ISODIR/isolinux/"
for m in ldlinux.c32 libcom32.c32 libutil.c32 menu.c32; do
    cp "$SYSLINUX_DIR/$m" "$ISODIR/isolinux/" 2>/dev/null || \
        cp "/usr/lib/syslinux/modules/bios/$m" "$ISODIR/isolinux/" 2>/dev/null || true
done

cat > "$ISODIR/isolinux/isolinux.cfg" <<EOF
DEFAULT dbos
PROMPT 0
TIMEOUT 30
UI menu.c32
MENU TITLE DBOS $DBOS_VERSION ($DBOS_PROFILE)

LABEL dbos
    MENU LABEL Boot DBOS - live (in RAM)
    KERNEL /boot/bzImage
    APPEND initrd=/boot/initramfs.cpio.gz dbos.boot=live quiet

LABEL serial
    MENU LABEL Boot DBOS - serial console
    KERNEL /boot/bzImage
    APPEND initrd=/boot/initramfs.cpio.gz dbos.boot=live console=ttyS0,115200
EOF

# 4. Build the ISO with xorriso (hybrid: bootable from CD and USB).
# Reproducibility: stamp every staged file at SOURCE_DATE_EPOCH and pass
# --modification-date to xorriso so the ISO volume header itself is also
# pinned. Format is YYYYMMDDhhmmsscc (cc = centiseconds, fixed at 00).
find "$ISODIR" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
MODDATE=$(date -u -d "@$SOURCE_DATE_EPOCH" +%Y%m%d%H%M%S)00
xorriso -as mkisofs \
    -o "$ISO" \
    -V "DBOS_${DBOS_VERSION}" \
    --modification-date="$MODDATE" \
    -b isolinux/isolinux.bin \
    -c isolinux/boot.cat \
    -no-emul-boot -boot-load-size 4 -boot-info-table \
    -isohybrid-mbr "$SYSLINUX_DIR/isohdpfx.bin" \
    "$ISODIR"

log "ISO: $ISO"
