# shellcheck shell=sh
# curl — HTTP/HTTPS client. TLS via mbedTLS, gzip via zlib (both built
# upstream of us in dep order). The CA bundle for HTTPS verification is
# at /etc/ssl/certs/ca-bundle.crt (ca-certificates recipe).
CURL_VER=8.20.0
CURL_SHA256=63fe2dc148ba0ceae89922ef838f7e5c946272c2e78b7c59fab4b79d3ce2b896
URL="https://curl.se/download/curl-${CURL_VER}.tar.xz"

src=$(fetch "$URL" "$CURL_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"
if [ ! -f .configured ]; then
    CPPFLAGS="-I$SYSROOT/usr/include" \
    LDFLAGS="-L$SYSROOT/usr/lib $LDFLAGS" \
    ./configure \
        --host="$TARGET" \
        --prefix=/usr \
        --with-mbedtls="$SYSROOT/usr" \
        --with-ca-bundle=/etc/ssl/certs/ca-bundle.crt \
        --without-libpsl \
        --disable-ldap --disable-ldaps \
        --disable-rtsp --disable-dict --disable-telnet \
        --disable-tftp --disable-pop3 --disable-imap --disable-smb \
        --disable-smtp --disable-gopher --disable-mqtt --disable-manual \
        --without-brotli --without-zstd --without-libidn2 --without-nghttp2 \
        --without-libssh2
    : > .configured
fi
make -j"$JOBS"
make DESTDIR="$SYSROOT" install
