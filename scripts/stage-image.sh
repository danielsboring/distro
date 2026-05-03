#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Build initramfs, then both the hybrid ISO and the raw disk image.
set -eu
. "$DBOS_ROOT/scripts/lib.sh"

OUT="$DBOS_PROFILE_BUILD/out"
mkdir -p "$OUT"

"$DBOS_ROOT/scripts/mkinitramfs.sh"
"$DBOS_ROOT/scripts/mkiso.sh"

# Disk image needs sudo (loop-mount + mkfs.ext4 + extlinux). Skip cleanly if
# sudo isn't available non-interactively; user can opt in with DBOS_BUILD_IMG=1
# or by running with sudo passwordless.
if [ "${DBOS_BUILD_IMG:-0}" = "1" ] || sudo -n true 2>/dev/null; then
    "$DBOS_ROOT/scripts/mkimg.sh"
else
    log "skipping disk image (.img) — needs sudo. Run with DBOS_BUILD_IMG=1 after"
    log "  granting passwordless sudo, or invoke ./dbos build under sudo."
fi

ls -la "$OUT"
