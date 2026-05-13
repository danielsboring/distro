# shellcheck shell=sh
# less — proper pager. Uses ncurses for terminfo if available (and ours is).
LESS_VER=692
LESS_SHA256=61300f603798ecf1d7786570789f0ff3f5a1acf075a6fb9f756837d166e37d14
URL="https://www.greenwoodsoftware.com/less/less-${LESS_VER}.tar.gz"

src=$(fetch "$URL" "$LESS_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"
if [ ! -f .configured ]; then
    CPPFLAGS="-I$SYSROOT/usr/include -I$SYSROOT/usr/include/ncursesw" \
    LDFLAGS="-L$SYSROOT/usr/lib $LDFLAGS" \
    ./configure \
        --host="$TARGET" \
        --prefix=/usr \
        --with-regex=posix
    : > .configured
fi
make -j"$JOBS"
make DESTDIR="$SYSROOT" install
