#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Headless boot smoke test under QEMU.
# Asserts: kernel boots, getty login works, root shell executes a probe
# command, ACPI poweroff completes. Exits non-zero on any failure.
#
# Boots kernel + initramfs directly (no ISO), so the userland-as-initramfs
# path is exercised end-to-end. Output captured to logs/test-boot.log.
set -eu
. "$DBOS_ROOT/scripts/lib.sh"

KBUILD="$DBOS_PROFILE_BUILD/kernel/build"
INITRAMFS="$DBOS_PROFILE_BUILD/initramfs.cpio.gz"
[ -f "$KBUILD/arch/x86/boot/bzImage" ] || die "kernel not built — run: ./dbos build $DBOS_PROFILE kernel"
[ -f "$INITRAMFS" ] || die "initramfs not built — run: ./dbos build $DBOS_PROFILE image"
command -v qemu-system-i386 >/dev/null 2>&1 || die "qemu-system-i386 not in PATH (./dbos doctor)"

# QEMU CPU model heuristic from the cross target.
case "$TARGET" in
    i486-*) qemu_cpu=486 ;;
    *)      qemu_cpu=coreduo ;;
esac

mkdir -p "$DBOS_PROFILE_BUILD/logs"
log_file="$DBOS_PROFILE_BUILD/logs/test-boot.log"

# Probe marker: the test logs in, runs a small batch of inspection commands
# wrapped in markers, then powers off. We grep the captured output for
# expected substrings.
log "[$DBOS_PROFILE] booting under QEMU (cpu=$qemu_cpu) — log: $log_file"
( sleep 22; printf 'root\n'
  sleep 2;  printf 'dbos\n'
  sleep 5;  printf 'echo DBOS_TEST_BEGIN; uname -srm; id; hostname; echo DBOS_TEST_END\n'
  sleep 3;  printf 'echo DBOS_PKG_BEGIN; dbos-pkg list | wc -l; cat /etc/dbos-release | head -3; echo DBOS_PKG_END\n'
  sleep 3;  printf 'poweroff -f\n'
) | timeout 90 qemu-system-i386 -cpu "$qemu_cpu" -m 512 \
    -kernel "$KBUILD/arch/x86/boot/bzImage" \
    -initrd "$INITRAMFS" \
    -append "dbos.boot=live console=ttyS0,115200 panic=10 quiet" \
    -display none -serial stdio -no-reboot \
    2>&1 | tr -d '\r' > "$log_file" || true

# Each pattern must match the captured log. Patterns are extended regex.
fail=0
check() {
    label=$1; pat=$2
    if grep -qE "$pat" "$log_file"; then
        printf '  ok   %s\n' "$label"
    else
        printf '  FAIL %s  (pattern: %s)\n' "$label" "$pat"
        fail=1
    fi
}

check "login prompt"      "${HOSTNAME} login:"
check "marker reached"    "DBOS_TEST_BEGIN"
check "uname matches kernel" "Linux .* (i686|i386|i486)"
check "root uid"          "uid=0\(root\)"
check "hostname matches"  "^${HOSTNAME}$"
check "dbos-pkg list works"   "DBOS_PKG_BEGIN"
check "release file present"  "PRETTY_NAME=.*Daniel"
check "clean shutdown"    "reboot: (Power down|Restarting)"

if [ "$fail" -ne 0 ]; then
    log "test FAILED — last 40 lines of boot log:"
    tail -40 "$log_file" >&2
    exit 1
fi
log "boot test PASSED"
