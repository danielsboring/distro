# shellcheck shell=sh
# Lynx — TUI web browser. Depends on ncurses (already in $SYSROOT).
LYNX_VER=2.9.2
LYNX_SHA256=7374b89936d991669e101f4e97f2c9592036e1e8cdaa7bafc259a77ab6fb07ce
URL="https://invisible-mirror.net/archives/lynx/tarballs/lynx${LYNX_VER}.tar.bz2"

src=$(fetch "$URL" "$LYNX_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"
apply_patches
if [ ! -f .configured ]; then
    CPPFLAGS="-I$SYSROOT/usr/include -I$SYSROOT/usr/include/ncursesw -DNCURSES_OPAQUE=0 -DNCURSES_INTERNALS -DHAVE_REMOVE=1 -DHAVE_PUTENV=1" \
    LDFLAGS="-L$SYSROOT/usr/lib $LDFLAGS" \
    ac_cv_func_putenv=yes \
    ac_cv_func_remove=yes \
    ac_cv_func_setenv=yes \
    ac_cv_func_unsetenv=yes \
    cf_cv_baddef_remove=no \
    ac_cv_func_getcwd=yes \
    ac_cv_func_getwd=no \
    ./configure \
        --host="$TARGET" \
        --prefix=/usr \
        --with-screen=ncursesw \
        --enable-widec \
        --disable-color-style \
        --disable-nls \
        --without-zlib --without-bzlib --without-ssl
    : > .configured
fi
make -j"$JOBS"
make DESTDIR="$SYSROOT" install
