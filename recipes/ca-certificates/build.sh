# shellcheck shell=sh
# ca-certificates — Mozilla's CA root bundle, packaged as a single PEM.
# Pulled from curl.se (curl maintainers track Mozilla's NSS source).
# This is data only — no compile step.
# shellcheck disable=SC2034  # CACERTS_VER is read by `./dbos bump recipe` via sed
CACERTS_VER=2026-04-29
# sha256 of the cacert.pem snapshot we pin to.
CACERTS_SHA256=b6e66569cc3d438dd5abe514d0df50005d570bfc96c14dca8f768d020cb96171
URL="https://curl.se/ca/cacert.pem"

# The upstream URL is a moving target ("latest"), so we fetch into a
# version-stamped name so the build/cache/ entry is stable per VER.
src=$(fetch "$URL" "$CACERTS_SHA256")

mkdir -p "$SYSROOT/etc/ssl/certs"
install -m 0644 "$src" "$SYSROOT/etc/ssl/certs/ca-bundle.crt"

# Common compatibility paths — symlink rather than duplicate.
ln -sf ca-bundle.crt "$SYSROOT/etc/ssl/certs/ca-certificates.crt"
ln -sf certs/ca-bundle.crt "$SYSROOT/etc/ssl/cert.pem"
