# shellcheck shell=sh
# ncurses — required by lynx and any TUI tool.
NCURSES_VER=6.6
NCURSES_SHA256=355b4cbbed880b0381a04c46617b7656e362585d52e9cf84a67e2009b749ff11
URL="https://invisible-mirror.net/archives/ncurses/ncurses-${NCURSES_VER}.tar.gz"

src=$(fetch "$URL" "$NCURSES_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"
if [ ! -f .configured ]; then
    ./configure \
        --host="$TARGET" \
        --prefix=/usr \
        --with-shared --without-debug --without-ada \
        --enable-widec --without-tests --disable-stripping
    : > .configured
fi
make -j"$JOBS"
make DESTDIR="$SYSROOT" install

# Make non-widec apps still link by symlinking lib*.so → lib*w.so equivalents.
for lib in ncurses form panel menu; do
    if [ -e "$SYSROOT/usr/lib/lib${lib}w.so" ] && [ ! -e "$SYSROOT/usr/lib/lib${lib}.so" ]; then
        ln -sf "lib${lib}w.so" "$SYSROOT/usr/lib/lib${lib}.so"
    fi
done
