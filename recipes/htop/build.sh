# shellcheck shell=sh
# htop — friendlier process viewer. Depends on ncurses.
# We disable the optional libs (libcap, libnl, hwloc, sensors, systemd) to
# avoid a dependency tree that this distro doesn't have anyway. unicode
# stays on because we link against ncursesw.
HTOP_VER=3.5.1
HTOP_SHA256=526cecd62870aa8d14d2a79a35ea197e4e2b5317d275b567cee0574b2ddb2e9a
URL="https://github.com/htop-dev/htop/releases/download/${HTOP_VER}/htop-${HTOP_VER}.tar.xz"

src=$(fetch "$URL" "$HTOP_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"
if [ ! -f .configured ]; then
    CPPFLAGS="-I$SYSROOT/usr/include -I$SYSROOT/usr/include/ncursesw" \
    LDFLAGS="-L$SYSROOT/usr/lib $LDFLAGS" \
    ./configure \
        --host="$TARGET" \
        --prefix=/usr \
        --enable-unicode \
        --disable-hwloc \
        --disable-sensors \
        --disable-capabilities \
        --without-systemd
    : > .configured
fi
make -j"$JOBS"
make DESTDIR="$SYSROOT" install
