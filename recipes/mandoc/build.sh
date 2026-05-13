# shellcheck shell=sh
# mandoc — man / mdoc renderer. Self-contained; no external deps.
#
# mandoc has its own ./configure (not autotools). It compiles-and-runs
# small probe binaries to feature-detect; same trick as mksh: link them
# static so the i686 ELFs run on the build host via CONFIG_IA32_EMULATION.
#
# We don't build makewhatis/apropos's database support (mandocdb wants
# zlib for compressed pages); plain `man` and -T modes are enough.
MANDOC_VER=1.14.6
MANDOC_SHA256=8bf0d570f01e70a6e124884088870cbed7537f36328d512909eb10cd53179d9c
URL="https://mandoc.bsd.lv/snapshots/mandoc-${MANDOC_VER}.tar.gz"

src=$(fetch "$URL" "$MANDOC_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"

if [ ! -f .configured ]; then
    # mandoc's configure builds COMP="$CC $CFLAGS" (no LDFLAGS!) for its
    # compile-and-run feature probes. To make the i686 probes runnable on
    # the x86_64 build host (CONFIG_IA32_EMULATION), -static must land in
    # CFLAGS, not LDFLAGS — gcc happily forwards it to the linker.
    cat > configure.local <<EOF
CC="$CC"
CFLAGS="$CFLAGS -static -I$SYSROOT/usr/include"
LDFLAGS="$LDFLAGS -L$SYSROOT/usr/lib"
STATIC="-static"
PREFIX=/usr
BINDIR=/usr/bin
SBINDIR=/usr/sbin
MANDIR=/usr/share/man
INCLUDEDIR=/usr/include
LIBDIR=/usr/lib
EOF
    ./configure
    : > .configured
fi

make -j"$JOBS" mandoc
# `base-install` installs just the mandoc/demandoc/soelim binaries +
# their man pages, and hard-links /usr/bin/{man,apropos,whatis} to
# mandoc itself (mandoc's argv[0] dispatch handles them). The bare
# `install` target also pulls in cgi-install/www-install, skip those.
make DESTDIR="$SYSROOT" base-install
