#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Build the initramfs.
#
# DBOS uses two boot modes:
#   live  — ramdisk only. The entire rootfs is the initramfs; init runs
#           /etc/rc directly. No squashfs, no overlay, no switch_root. Simple
#           and reliable on old hardware where loop/devtmpfs ordering
#           sometimes bites you in early boot.
#   disk  — rootfs lives on an ext4 partition (LABEL set by
#           $DBOS_ROOTFS_LABEL in config/version). A small
#           initramfs finds it and switch_root's into it.
#
# This script builds a single initramfs that handles both: it bundles the
# full rootfs as the in-RAM root, and ALSO knows how to switch_root onto a
# disk partition if dbos.boot=disk is on the cmdline. The initramfs is the
# rootfs + a bit of bootstrap, so disk size is the same as the rootfs.
set -eu
. "$DBOS_ROOT/scripts/lib.sh"

ROOT="$DBOS_PROFILE_BUILD/rootfs"
[ -d "$ROOT" ] || die "rootfs not built yet"

IR="$DBOS_PROFILE_BUILD/initramfs.dir"
rm -rf "$IR"
mkdir -p "$IR"

# Start with a complete copy of the rootfs.
cp -a "$ROOT/." "$IR/"

# Make sure the runtime mountpoints exist (in case rootfs missed any).
# POSIX sh: no brace expansion — loop instead.
for d in proc sys dev run tmp mnt newroot; do
    mkdir -p "$IR/$d"
done
chmod 1777 "$IR/tmp" 2>/dev/null || true

# /init is what the kernel exec()s after unpacking the cpio. It mounts the
# pseudo-filesystems, optionally hands off to a disk root, and otherwise
# runs the regular /etc/rc via toybox oneit (which becomes PID 1).
# @LABEL@ is substituted with $DBOS_ROOTFS_LABEL at build time after the
# heredoc so we can keep the rest of the script's $vars literal.
cat > "$IR/init" <<'EOF'
#!/bin/sh
PATH=/bin:/sbin
mount -t proc  proc  /proc
mount -t sysfs sysfs /sys
mountpoint -q /dev || mount -t devtmpfs devtmpfs /dev

mode=live
for a in $(cat /proc/cmdline); do
    case "$a" in dbos.boot=*) mode=${a#dbos.boot=};; esac
done

case "$mode" in
disk)
    # Find ext4 partition labeled @LABEL@ and switch_root onto it.
    for _ in 1 2 3 4 5 6 7 8; do
        dev=$(findfs LABEL=@LABEL@ 2>/dev/null) && [ -n "$dev" ] && break
        sleep 1
    done
    if [ -z "${dev:-}" ]; then
        echo "DBOS: no @LABEL@ partition found, dropping to shell"
        exec sh
    fi
    mount -t ext4 "$dev" /newroot
    mount --move /dev  /newroot/dev  2>/dev/null || true
    mount --move /proc /newroot/proc 2>/dev/null || true
    mount --move /sys  /newroot/sys  2>/dev/null || true
    exec switch_root /newroot /bin/toybox oneit /etc/rc
    ;;
live|*)
    # The rootfs is already / (we are the rootfs). Hand off to toybox init,
    # which runs /etc/inittab (sysinit -> /etc/rc, then respawn getty).
    exec /bin/toybox init
    ;;
esac
EOF
sed -i "s|@LABEL@|${DBOS_ROOTFS_LABEL}|g" "$IR/init"
chmod 0755 "$IR/init"

out="$DBOS_PROFILE_BUILD/initramfs.cpio.gz"
# Reproducible cpio:
#   - touch every entry to SOURCE_DATE_EPOCH (-h to operate on symlinks
#     themselves, not their targets)
#   - LC_ALL=C sort the find output so entry order is locale-stable
#   - cpio --reproducible zeros uid/gid/dev/ino
#   - gzip -n omits the original filename + mtime header
( cd "$IR" \
    && find . -print0 | LC_ALL=C sort -z \
        | xargs -0 touch -h -d "@$SOURCE_DATE_EPOCH" \
    && find . -print0 | LC_ALL=C sort -z \
        | cpio --null -o -H newc --reproducible 2>/dev/null \
        | gzip -n -9 ) > "$out"
log "initramfs: $out ($(du -sh "$out" | cut -f1))"
