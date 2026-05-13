# shellcheck shell=sh
# mksh — MirBSD Korn Shell. ~250 KB binary, no libreadline dep, ships with
# emacs/vi line editing, history, and basic filename/command completion.
# Used as the default *interactive* shell for the dbos user; toybox sh
# stays as /bin/sh so /etc/rc and other scripts keep their guarantees.
#
# Upstream releases live at www.mirbsd.org, but that host is flaky from
# many CI environments. Pull from the canonical GitHub mirror by tag —
# its auto-generated tarball is byte-stable and is what Alpine and
# others have been pinning against for years.
MKSH_VER=R59c
MKSH_SHA256=f9d437710bc75de84fdd226508f5855a0f7d2d766679a3fff1d2fec803bb8859
URL="https://github.com/MirBSD/mksh/archive/refs/tags/mksh-${MKSH_VER}.tar.gz"

src=$(fetch "$URL" "$MKSH_SHA256")
extract "$src" "$RECIPE_WORK/src"

cd "$RECIPE_WORK/src" || die "cd $RECIPE_WORK/src failed"

# mksh has no autoconf — it ships Build.sh, a single shell script that does
# compile-and-run feature detection. For cross builds the test binaries
# must be runnable on the build host. We link them statically so the host
# kernel's 32-bit ELF support (CONFIG_IA32_EMULATION on x86_64 Linux —
# default everywhere) can execute them without a 32-bit dynamic linker.
#
# -r = release (strip debug, skip the long test suite).
# Note: Build.sh's -c flag only accepts dragonegg|llvm in R59c — it is NOT
# the right knob for LTO. LTO would be enabled by adding -flto to CFLAGS,
# but it bloats the static test binaries enough to break detection on some
# hosts and saves only a few KB; not worth it.
if [ ! -f .dbos.built ]; then
    LDSTATIC="-static" sh Build.sh -r

    # Build.sh links mksh statically (we forced LDSTATIC so its compile-and-run
    # feature probes could execute on the build host). The shipped binary
    # should be dynamic against system musl — ~250 KB vs ~1.2 MB static —
    # so relink the .o files without -static. The object list is stable
    # across mksh R59x; if a future bump adds a TU, this will fail loudly.
    rm -f mksh
    $CC $LDFLAGS -o mksh \
        lalloc.o edit.o eval.o exec.o expr.o funcs.o histrap.o jobs.o \
        lex.o main.o misc.o shf.o syn.o tree.o var.o ulimit.o
    : > .dbos.built
fi

install -d "$SYSROOT/bin"
install -m 0755 mksh "$SYSROOT/bin/mksh"

# Stash the example rc; rootfs assembly drops a /etc/mkshrc that sources it.
install -d "$SYSROOT/usr/share/mksh"
install -m 0644 dot.mkshrc "$SYSROOT/usr/share/mksh/dot.mkshrc"
