# shellcheck shell=sh
# SPDX-License-Identifier: GPL-2.0-only
# Shared helpers sourced by ./dbos and every stage script.
# Assumes DBOS_ROOT is exported by the caller.

: "${DBOS_ROOT:?DBOS_ROOT must be set}"

DBOS_CACHE="$DBOS_ROOT/build/cache"

log() { printf '[dbos] %s\n' "$*" >&2; }
die() { printf '[dbos] error: %s\n' "$*" >&2; exit 1; }

# SOURCE_DATE_EPOCH drives reproducible builds: kernel, binutils, gcc,
# e2fsprogs (≥1.45) and many recipes honor it directly. Derived once here
# and exported so every stage script + every recipe build inherits it.
#
# Preference order:
#   1. Already set in the environment (CI may pin it explicitly).
#   2. The git commit timestamp of HEAD (stable across rebuilds of a SHA).
#   3. mtime of config/version (last-resort fallback for tarball checkouts).
if [ -z "${SOURCE_DATE_EPOCH:-}" ]; then
    SOURCE_DATE_EPOCH=$(git -C "$DBOS_ROOT" log -1 --format=%ct 2>/dev/null \
        || stat -c %Y "$DBOS_ROOT/config/version" 2>/dev/null \
        || echo 0)
fi
export SOURCE_DATE_EPOCH

# Release date is the calendar form of SOURCE_DATE_EPOCH. Replaces the
# hand-edited DBOS_RELEASE_DATE that used to live in config/version (which
# rotted between releases). UTC so two contributors in different timezones
# building the same SHA produce the same string.
DBOS_RELEASE_DATE=$(date -u -d "@$SOURCE_DATE_EPOCH" +%Y-%m-%d 2>/dev/null \
    || echo unknown)
export DBOS_RELEASE_DATE

# Hash a list of files and directories into a single sha256. For directories,
# every file path AND its content contributes — so adding/renaming/removing a
# file in an overlay tree invalidates the stamp. Missing inputs are silently
# skipped (so rootfs-overlay/ can be absent without breaking).
hash_inputs() {
    {
        for p in "$@"; do
            if [ -d "$p" ]; then
                ( cd "$p" && find . -type f -print0 | LC_ALL=C sort -z \
                    | xargs -0 sha256sum 2>/dev/null )
            elif [ -f "$p" ]; then
                sha256sum "$p"
            fi
        done
    } | sha256sum | awk '{print $1}'
}

# stamp_write <stage-name> <input...>     - record current input hash
# stamp_valid <stage-name> <input...>     - true if stamp matches inputs now
# Stamps live at $DBOS_PROFILE_BUILD/.stamps/<stage>; their contents are the
# sha256 of all declared inputs concatenated.
stamp_write() {
    s=$1; shift
    mkdir -p "$DBOS_PROFILE_BUILD/.stamps"
    hash_inputs "$@" > "$DBOS_PROFILE_BUILD/.stamps/$s"
}
stamp_valid() {
    s=$1; shift
    f="$DBOS_PROFILE_BUILD/.stamps/$s"
    [ -f "$f" ] || return 1
    want=$(hash_inputs "$@")
    have=$(cat "$f")
    [ "$want" = "$have" ]
}

# load_profile <name>
# Sources profiles/<name>/profile.sh. If the profile sets INHERITS=<other>,
# the parent is sourced first and the child re-sourced afterwards so child
# values override. Single-level only (no transitive INHERITS chains) — keep
# the rules in your head.
#
# Profiles whose name begins with "_" are intended as parents-only and are
# hidden from `./dbos list`.
load_profile() {
    DBOS_PROFILE=$1
    DBOS_PROFILE_DIR="$DBOS_ROOT/profiles/$1"
    DBOS_PROFILE_BUILD="$DBOS_ROOT/build/$1"
    [ -f "$DBOS_PROFILE_DIR/profile.sh" ] || die "no such profile: $1"

    INHERITS=
    # shellcheck disable=SC1091
    . "$DBOS_PROFILE_DIR/profile.sh"
    if [ -n "$INHERITS" ]; then
        parent=$INHERITS
        INHERITS=
        parent_file="$DBOS_ROOT/profiles/$parent/profile.sh"
        [ -f "$parent_file" ] || die "profile '$1' INHERITS missing parent '$parent'"
        # shellcheck disable=SC1090
        . "$parent_file"
        # Re-source child so its overrides win.
        # shellcheck disable=SC1091
        . "$DBOS_PROFILE_DIR/profile.sh"
    fi

    : "${TARGET:?profile must set TARGET}"
    : "${MARCH:?profile must set MARCH}"
    : "${ARCH:?profile must set ARCH}"
    : "${APPS:?profile must set APPS=... (declared in _common or per-profile)}"
    # HOSTNAME is set by profile.sh; export it so child scripts see the
    # profile value rather than inheriting the BUILD HOST's bash $HOSTNAME.
    # APPS drives the userland recipe set; export so stage scripts see it.
    export DBOS_PROFILE DBOS_PROFILE_DIR DBOS_PROFILE_BUILD \
           TARGET MARCH ARCH HOSTNAME APPS
    mkdir -p "$DBOS_PROFILE_BUILD" "$DBOS_CACHE"

    # Derived key file containing only the profile values the toolchain stage
    # actually depends on. stage_inputs("toolchain") hashes this instead of the
    # full profile.sh so APPS= edits don't trigger a ~25 min toolchain rebuild.
    # Written atomically — concurrent profile loads are not supported anyway.
    key="$DBOS_PROFILE_BUILD/.toolchain-key"
    printf 'TARGET=%s\nMARCH=%s\n' "$TARGET" "$MARCH" > "$key.tmp"
    mv "$key.tmp" "$key"

    # Derived key tracking the reproducibility epoch. Every stage hashes this
    # so a new commit (SOURCE_DATE_EPOCH bumps) invalidates output that bakes
    # in the value — /etc/dbos-release, kernel build timestamps, ext4 UUID,
    # ISO modification date, initramfs mtimes.
    rkey="$DBOS_PROFILE_BUILD/.repro-key"
    printf 'SOURCE_DATE_EPOCH=%s\n' "$SOURCE_DATE_EPOCH" > "$rkey.tmp"
    mv "$rkey.tmp" "$rkey"
}

# profile_parent
# Emits the INHERITS value of the current profile, or empty.
profile_parent() {
    : "${DBOS_PROFILE_DIR:?call load_profile first}"
    sed -n 's/^INHERITS=//p' "$DBOS_PROFILE_DIR/profile.sh" 2>/dev/null | head -n1
}

# profile_files <basename>
# Emits absolute paths to <basename> in parent (if any) and current profile,
# in inheritance order. Used both by stage_inputs (so parent files contribute
# to the stamp hash) and by stage-kernel.sh (to merge fragments correctly).
profile_files() {
    parent=$(profile_parent)
    [ -n "$parent" ] && printf '%s\n' "$DBOS_ROOT/profiles/$parent/$1"
    printf '%s\n' "$DBOS_PROFILE_DIR/$1"
}

kernel_config_fragments() { profile_files kernel.config; }

# fetch <url> <sha256>
# Downloads to build/cache/, verifies, prints absolute path on stdout.
fetch() {
    url=$1; want=$2
    name=$(basename "$url")
    out="$DBOS_CACHE/$name"
    if [ -f "$out" ]; then
        got=$(sha256sum "$out" | awk '{print $1}')
        [ "$got" = "$want" ] && { printf '%s\n' "$out"; return 0; }
        log "checksum mismatch on cached $name, refetching"
        rm -f "$out"
    fi
    log "fetching $url"
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 3 -o "$out.part" "$url"
    else
        wget -O "$out.part" "$url"
    fi
    got=$(sha256sum "$out.part" | awk '{print $1}')
    [ "$got" = "$want" ] || { rm -f "$out.part"; die "sha256 mismatch on $name (got $got, want $want)"; }
    mv "$out.part" "$out"
    printf '%s\n' "$out"
}

# extract <tarball> <destdir>
# Idempotent: if destdir exists and is non-empty, no-op.
extract() {
    tarball=$1; dest=$2
    if [ -d "$dest" ] && [ -n "$(ls -A "$dest" 2>/dev/null)" ]; then
        return 0
    fi
    mkdir -p "$dest"
    log "extracting $(basename "$tarball")"
    tar -xf "$tarball" -C "$dest" --strip-components=1
}

# apply_patches
# Apply every $RECIPE_DIR/patches/*.patch (sorted) to the current dir, once.
# Marks completion with .dbos.patches_applied so re-runs are no-ops. Inline
# sed in build scripts is tempting for a single fix but rots; convert to a
# real patch as soon as you have one.
apply_patches() {
    pdir="$RECIPE_DIR/patches"
    [ -d "$pdir" ] || return 0
    [ -f .dbos.patches_applied ] && return 0
    for p in "$pdir"/*.patch; do
        [ -f "$p" ] || continue
        log "applying $(basename "$p")"
        patch -p1 < "$p"
    done
    : > .dbos.patches_applied
}

# load_recipe_meta <recipe-name>
# Sources $DBOS_ROOT/recipes/<name>/meta in the *current* shell. Sets:
#   META_NAME META_VERSION META_DESCRIPTION META_BUILD_DEPS META_RUNTIME_DEPS
# Caller is responsible for unsetting these between calls if iterating.
load_recipe_meta() {
    file="$DBOS_ROOT/recipes/$1/meta"
    [ -f "$file" ] || die "recipe '$1' has no meta file ($file)"
    NAME=
    VERSION=
    DESCRIPTION=
    BUILD_DEPS=
    RUNTIME_DEPS=
    # shellcheck disable=SC1090
    . "$file"
    # META_* are read by callers that source lib.sh (stage-userland.sh,
    # stage-rootfs.sh); shellcheck can't see those uses across files.
    # shellcheck disable=SC2034
    META_NAME=${NAME:-$1}
    # shellcheck disable=SC2034
    META_VERSION=${VERSION:-?}
    # shellcheck disable=SC2034
    META_DESCRIPTION=${DESCRIPTION:-}
    META_BUILD_DEPS=${BUILD_DEPS:-}
    META_RUNTIME_DEPS=${RUNTIME_DEPS:-}
}

# topo_sort <name...>
# Emits the input names plus their transitive BUILD_DEPS in dependency
# order on stdout (each on its own line). Cycle => die. Algorithm: DFS
# post-order. Recursive helpers use subshell function bodies (parens, not
# braces) because POSIX sh has no `local` — without subshells, recursion
# would clobber the parent's variables.
topo_sort() {
    : "${DBOS_PROFILE_BUILD:?topo_sort: load_profile first}"
    _ts_work="$DBOS_PROFILE_BUILD/.topo"
    rm -rf "$_ts_work"; mkdir -p "$_ts_work"
    : > "$_ts_work/visited"
    : > "$_ts_work/onstack"
    : > "$_ts_work/order"
    for _ts_n in "$@"; do _topo_visit "$_ts_n" "$_ts_work"; done
    cat "$_ts_work/order"
}

_topo_visit() (
    n=$1; work=$2
    grep -qxF "$n" "$work/visited" 2>/dev/null && exit 0
    grep -qxF "$n" "$work/onstack" 2>/dev/null && die "topo_sort: dep cycle involving '$n'"
    printf '%s\n' "$n" >> "$work/onstack"
    load_recipe_meta "$n"
    deps=$META_BUILD_DEPS
    for d in $deps; do _topo_visit "$d" "$work"; done
    printf '%s\n' "$n" >> "$work/visited"
    printf '%s\n' "$n" >> "$work/order"
)

# closure_runtime <name...>
# Emits the input names plus their transitive RUNTIME_DEPS, one per line,
# unsorted (caller may sort -u). Used to compute what actually ships in
# the rootfs; build-only deps that aren't also runtime deps are excluded.
closure_runtime() {
    : "${DBOS_PROFILE_BUILD:?closure_runtime: load_profile first}"
    _rc_work="$DBOS_PROFILE_BUILD/.runtime-closure"
    : > "$_rc_work"
    for _rc_n in "$@"; do _runtime_collect "$_rc_n" "$_rc_work"; done
    cat "$_rc_work"
    rm -f "$_rc_work"
}

_runtime_collect() (
    n=$1; work=$2
    grep -qxF "$n" "$work" 2>/dev/null && exit 0
    printf '%s\n' "$n" >> "$work"
    load_recipe_meta "$n"
    deps=$META_RUNTIME_DEPS
    for d in $deps; do _runtime_collect "$d" "$work"; done
)

# nproc, with fallback
nproc_count() {
    if command -v nproc >/dev/null 2>&1; then nproc
    else getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2
    fi
}
JOBS=$(nproc_count)
export JOBS

# Cross-compilation environment for a recipe build. Caller must have run
# load_profile and the toolchain stage must be complete.
toolchain_env() {
    TC="$DBOS_PROFILE_BUILD/toolchain"
    [ -x "$TC/bin/${TARGET}-gcc" ] || die "toolchain not built: run ./dbos build $DBOS_PROFILE toolchain"
    PATH="$TC/bin:$PATH"
    SYSROOT="$DBOS_PROFILE_BUILD/sysroot"
    CC="${TARGET}-gcc"
    CXX="${TARGET}-g++"
    AR="${TARGET}-ar"
    LD="${TARGET}-ld"
    RANLIB="${TARGET}-ranlib"
    STRIP="${TARGET}-strip"
    CFLAGS="-march=$MARCH -Os -pipe"
    CXXFLAGS="$CFLAGS"
    LDFLAGS=""
    export PATH SYSROOT CC CXX AR LD RANLIB STRIP CFLAGS CXXFLAGS LDFLAGS
    mkdir -p "$SYSROOT"
}
