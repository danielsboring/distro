# Inheritance parent for all 32-bit-x86 profiles. Real profiles set
# INHERITS=_common in their profile.sh and override what's specific.
ARCH=i386
TARGET=i686-linux-musl

# Apps installed in the rootfs. The build computes the transitive closure
# of BUILD_DEPS from each recipe's `meta` file, so libraries (ncurses,
# zlib, mbedtls, ca-certificates) are pulled in automatically — list only
# user-facing programs here. A child profile can override by reassigning
# APPS, or extend with: APPS="$APPS extra1 extra2".
APPS="toybox mksh dropbear lynx nano less htop mandoc curl"
