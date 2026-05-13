# shellcheck shell=sh
# toybox — single-binary userland, symlinked for every applet.
TOYBOX_VER=0.8.13
TOYBOX_SHA256=9d4c124d7d731a2db399f6278baa2b42c2e3511f610c6ad30cc3f1a52581334b
URL="https://www.landley.net/toybox/downloads/toybox-${TOYBOX_VER}.tar.gz"

src=$(fetch "$URL" "$TOYBOX_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"

# Toybox's Makefile builds tool names as $(CROSS_COMPILE)$(CC) /-strip /-ld.
# Our shared toolchain_env sets CC/STRIP/etc. to the already-prefixed binaries,
# which would double-prefix here. Run this recipe in a subshell with those
# unset so only CROSS_COMPILE drives tool selection.
unset CC CXX AR LD RANLIB STRIP CFLAGS CXXFLAGS LDFLAGS

# Start from defconfig and merge our overrides. Toybox's config system is
# Kconfig-compatible.
make CROSS_COMPILE="${TARGET}-" defconfig

# Apply overrides: append/replace each line, keep idempotent.
overrides="$RECIPE_DIR/toybox.config"
if [ -f "$overrides" ]; then
    while IFS= read -r line; do
        case "$line" in ''|\#*) continue;; esac
        sym=${line%%=*}
        sed -i "/^# *${sym} /d;/^${sym}=/d" .config
        echo "$line" >> .config
    done < "$overrides"
    yes "" | make CROSS_COMPILE="${TARGET}-" oldconfig >/dev/null
fi

make CROSS_COMPILE="${TARGET}-" -j"$JOBS"

# Install the binary; symlinks are created at rootfs assembly time so we can
# pick exactly which applets are exposed. Place binary at /bin/toybox.
# Parallel make produces toybox-${TARGET}; serial make produces toybox.
mkdir -p "$SYSROOT/bin"
if [ -f toybox ]; then
    install -m 0755 toybox "$SYSROOT/bin/toybox"
elif [ -f "toybox-${TARGET}" ]; then
    install -m 0755 "toybox-${TARGET}" "$SYSROOT/bin/toybox"
else
    die "toybox build produced no binary"
fi

# Stash the applet list for mkrootfs.sh. Don't run ./toybox here — it's a
# 32-bit musl-dynamic binary and may not run on the host. Use toybox's
# own scripts/install.c "instlist" tool: it reads the .config + generated
# headers and prints exactly the applets that were actually compiled in.
#
# Earlier versions of this recipe used `make list_pending`, but that
# enumerates every file in toys/pending/* regardless of build state. The
# resulting bogus symlinks (e.g. /bin/man → toybox when CONFIG_MAN is off)
# shadow real binaries on $PATH and break things like mandoc's `man`.
gcc -I . scripts/install.c -o /tmp/dbos-instlist.$$
/tmp/dbos-instlist.$$ \
    | tr ' ' '\n' | grep -v '^$' | sort -u > "$DBOS_PROFILE_BUILD/.toybox-applets"
rm -f /tmp/dbos-instlist.$$
