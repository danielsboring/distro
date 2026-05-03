#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Build all userland recipes in dep-resolved order. Each recipe writes
# into $SYSROOT (build/<profile>/sysroot) which mkrootfs.sh then assembles
# into the final rootfs.
#
# Build order: profile.sh declares APPS (user-facing programs); we walk
# each recipe's meta file to compute the transitive closure of BUILD_DEPS
# and topo-sort that closure. Per-recipe file lists are captured into
# .manifests/<name>.files (sysroot diff) and consumed by stage-rootfs.sh
# to produce /var/lib/dbos/installed.db.
set -eu
. "$DBOS_ROOT/scripts/lib.sh"

toolchain_env

# Wipe the sysroot before building, preserving only the kernel modules
# tree (planted there by stage-kernel.sh). The per-recipe file capture
# below relies on the "before" snapshot being empty for files this
# recipe owns — leftovers from prior builds would mask them and produce
# empty manifest entries.
if [ -d "$SYSROOT" ]; then
    if [ -d "$SYSROOT/lib/modules" ]; then
        mv "$SYSROOT/lib/modules" "$DBOS_PROFILE_BUILD/.kernel-modules.tmp"
    fi
    rm -rf "$SYSROOT"
    mkdir -p "$SYSROOT"
    if [ -d "$DBOS_PROFILE_BUILD/.kernel-modules.tmp" ]; then
        mkdir -p "$SYSROOT/lib"
        mv "$DBOS_PROFILE_BUILD/.kernel-modules.tmp" "$SYSROOT/lib/modules"
    fi
fi

: "${APPS:?profile must declare APPS=...}"
# What ships in the rootfs = runtime closure of APPS. Includes data-only
# packages (e.g. ca-certificates) that no other recipe build-depends on
# but must still be assembled into the sysroot.
RUNTIME_SET=$(closure_runtime $APPS | sort -u | tr '\n' ' ')
mkdir -p "$DBOS_PROFILE_BUILD/.manifests"
printf '%s\n' $RUNTIME_SET > "$DBOS_PROFILE_BUILD/.manifests/.runtime-set"

# Build order = topo of the runtime set, walking BUILD_DEPS edges. This
# guarantees every shipped package gets its recipe run and that build-
# deps are built before consumers.
RECIPES=$(topo_sort $RUNTIME_SET | tr '\n' ' ')

log "build order: $RECIPES"

for r in $RECIPES; do
    script="$DBOS_ROOT/recipes/$r/build.sh"
    [ -f "$script" ] || die "recipe missing: $r"
    log "building recipe: $r"
    RECIPE_DIR="$DBOS_ROOT/recipes/$r"
    RECIPE_WORK="$DBOS_PROFILE_BUILD/recipes/$r"
    mkdir -p "$RECIPE_WORK"
    export RECIPE_DIR RECIPE_WORK

    # Snapshot sysroot before, so we can capture this recipe's file diff.
    before="$DBOS_PROFILE_BUILD/.manifests/.before"
    after="$DBOS_PROFILE_BUILD/.manifests/.after"
    ( cd "$SYSROOT" 2>/dev/null && find . -mindepth 1 \( -type f -o -type l \) \
        | sed 's|^\./||' | sort -u > "$before" ) || : > "$before"

    ( cd "$RECIPE_WORK" && . "$script" )

    ( cd "$SYSROOT" 2>/dev/null && find . -mindepth 1 \( -type f -o -type l \) \
        | sed 's|^\./||' | sort -u > "$after" ) || : > "$after"
    comm -13 "$before" "$after" > "$DBOS_PROFILE_BUILD/.manifests/$r.files"
done
rm -f "$DBOS_PROFILE_BUILD/.manifests/.before" \
      "$DBOS_PROFILE_BUILD/.manifests/.after"
