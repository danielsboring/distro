# shellcheck shell=sh
# nano — friendly editor. Depends on ncurses.
NANO_VER=9.0
NANO_SHA256=9f384374b496110a25b73ad5a5febb384783c6e3188b37063f677ac908013fde
URL="https://www.nano-editor.org/dist/v9/nano-${NANO_VER}.tar.xz"

src=$(fetch "$URL" "$NANO_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"
if [ ! -f .configured ]; then
    CPPFLAGS="-I$SYSROOT/usr/include -I$SYSROOT/usr/include/ncursesw" \
    LDFLAGS="-L$SYSROOT/usr/lib $LDFLAGS" \
    ./configure \
        --host="$TARGET" \
        --prefix=/usr \
        --enable-utf8 \
        --disable-nls --disable-libmagic
    : > .configured
fi
make -j"$JOBS"
make DESTDIR="$SYSROOT" install
