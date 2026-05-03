#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Fetch and build the Linux kernel for this profile.
# Outputs:
#   $DBOS_PROFILE_BUILD/kernel/build/arch/x86/boot/bzImage
#   modules installed under $DBOS_PROFILE_BUILD/sysroot/lib/modules/<ver>/
set -eu
. "$DBOS_ROOT/scripts/lib.sh"
. "$DBOS_ROOT/config/kernel.version"

toolchain_env

KSRC="$DBOS_PROFILE_BUILD/kernel/src"
KBUILD="$DBOS_PROFILE_BUILD/kernel/build"
mkdir -p "$KSRC" "$KBUILD" "$SYSROOT"

# Derive the download URL from the version. kernel.org's CDN groups stable
# tarballs by major: 5.x -> v5.x/, 6.x -> v6.x/, 7.x -> v7.x/, etc.
KERNEL_URL="https://cdn.kernel.org/pub/linux/kernel/v${KERNEL_VER%%.*}.x/linux-${KERNEL_VER}.tar.xz"
TARBALL=$(fetch "$KERNEL_URL" "$KERNEL_SHA256")
extract "$TARBALL" "$KSRC"

# Use BFD ld-equivalent from cross toolchain. Kernel build uses HOSTCC for
# config tools and ${TARGET}-gcc as CC.
KMAKE="make -C $KSRC O=$KBUILD ARCH=$ARCH CROSS_COMPILE=${TARGET}- -j$JOBS"

# Start from allnoconfig and merge fragments in:
#   base + (parent profile's kernel.config if INHERITS=...) + this profile's
$KMAKE allnoconfig
set --
set -- "$DBOS_ROOT/kernel/base.config"
while IFS= read -r f; do set -- "$@" "$f"; done <<EOF
$(kernel_config_fragments)
EOF
"$KSRC/scripts/kconfig/merge_config.sh" -m -O "$KBUILD" "$KBUILD/.config" "$@"
$KMAKE olddefconfig

$KMAKE bzImage modules

# Install modules into the staged sysroot (rootfs assembly later copies them).
$KMAKE INSTALL_MOD_PATH="$SYSROOT" INSTALL_MOD_STRIP=1 modules_install

# Stash the kernel version for later stages.
KVER=$(make -s -C "$KSRC" O="$KBUILD" kernelrelease)
echo "$KVER" > "$DBOS_PROFILE_BUILD/kernel/.kver"
log "kernel built: $KVER"
