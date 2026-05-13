# shellcheck shell=sh
# zlib — required by mandoc (decompresses gzipped man pages). Tiny, no deps.
ZLIB_VER=1.3.2
ZLIB_SHA256=d7a0654783a4da529d1bb793b7ad9c3318020af77667bcae35f95d0e42a792f3
URL="https://zlib.net/zlib-${ZLIB_VER}.tar.xz"

src=$(fetch "$URL" "$ZLIB_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"

# zlib's ./configure isn't autotools — it picks CC from the env (already
# set by toolchain_env) and writes a Makefile. No --host needed.
if [ ! -f .configured ]; then
    ./configure --prefix=/usr
    : > .configured
fi
make -j"$JOBS"
make DESTDIR="$SYSROOT" install
