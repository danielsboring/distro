# shellcheck shell=sh
# Dropbear SSH (server + client + scp/dbclient).
DROPBEAR_VER=2026.90
DROPBEAR_SHA256=16be820347723271b0fea6049ffeed6d6680d7429c65406d8af37776393a0250
URL="https://matt.ucc.asn.au/dropbear/releases/dropbear-${DROPBEAR_VER}.tar.bz2"

src=$(fetch "$URL" "$DROPBEAR_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"
if [ ! -f .configured ]; then
    # --disable-harden: musl-cross-make doesn't ship libssp_nonshared.a,
    # and gcc's spec for -fstack-protector-strong + -fPIE emits calls to
    # __stack_chk_fail_local without auto-adding -lssp_nonshared on a
    # musl-targeting toolchain. A local stub archive isn't picked up by
    # the link line either (LIBS comes from configure, ignores our env).
    # Drop hardening rather than chase the missing libssp wiring.
    ./configure \
        --host="$TARGET" \
        --prefix=/usr \
        --disable-zlib \
        --disable-harden \
        --disable-utmp --disable-utmpx \
        --disable-wtmp --disable-wtmpx \
        --disable-pututline --disable-pututxline \
        --disable-lastlog --disable-loginfunc
    : > .configured
fi
make -j"$JOBS" PROGRAMS="dropbear dbclient dropbearkey dropbearconvert scp"
make DESTDIR="$SYSROOT" PROGRAMS="dropbear dbclient dropbearkey dropbearconvert scp" install

# Convenience symlink: ssh → dbclient.
ln -sf dbclient "$SYSROOT/usr/bin/ssh" 2>/dev/null || true
