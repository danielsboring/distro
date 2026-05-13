# shellcheck shell=sh
# mbedTLS — small TLS/crypto library used by curl and lynx for HTTPS.
# Dropbear is unrelated (has its own crypto), so HTTPS is the only consumer.
MBEDTLS_VER=3.6.3.1
MBEDTLS_SHA256=243ed496d5f88a5b3791021be2800aac821b9a4cc16e7134aa413c58b4c20e0c
URL="https://github.com/Mbed-TLS/mbedtls/releases/download/v${MBEDTLS_VER}/mbedtls-${MBEDTLS_VER}.tar.bz2"

src=$(fetch "$URL" "$MBEDTLS_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"

# Build the library only — `make install` would also build the test/CLI
# `programs/`, which we don't ship and which add a few minutes to the
# build. Compile with -fPIC so the resulting .so is relocatable, and pass
# SHARED=1 to produce both static (.a) and shared (.so) artifacts.
if [ ! -f library/libmbedtls.a ]; then
    make CC="$CC" AR="$AR" \
         CFLAGS="$CFLAGS -fPIC" \
         LDFLAGS="$LDFLAGS" \
         SHARED=1 \
         -j"$JOBS" lib
fi

# Manual install — mirror what the upstream `install:` target does for
# headers + libs, skipping the programs/tests dependency chain.
mkdir -p "$SYSROOT/usr/include/mbedtls" \
         "$SYSROOT/usr/include/psa" \
         "$SYSROOT/usr/lib"
cp -rp include/mbedtls/. "$SYSROOT/usr/include/mbedtls/"
cp -rp include/psa/.     "$SYSROOT/usr/include/psa/"
# -P preserves symlinks for the .so version chain (libfoo.so -> libfoo.so.X).
cp -RPp library/libmbedtls.*    "$SYSROOT/usr/lib/"
cp -RPp library/libmbedx509.*   "$SYSROOT/usr/lib/"
cp -RPp library/libmbedcrypto.* "$SYSROOT/usr/lib/"
