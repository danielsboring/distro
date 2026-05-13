#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Assemble the final rootfs from the staged sysroot, plus toybox symlinks,
# /etc skeleton, kernel modules, and per-profile overlay.
set -eu
. "$DBOS_ROOT/scripts/lib.sh"

toolchain_env

ROOT="$DBOS_PROFILE_BUILD/rootfs"
rm -rf "$ROOT"
mkdir -p "$ROOT"

# 1. FHS skeleton.
for d in bin sbin etc dev proc sys tmp var var/log var/run var/empty \
         home root lib usr usr/bin usr/sbin usr/lib usr/share \
         mnt media boot run; do
    mkdir -p "$ROOT/$d"
done
chmod 1777 "$ROOT/tmp"
chmod 0700 "$ROOT/root"
chmod 0700 "$ROOT/var/empty"

# 2. Copy everything the sysroot accumulated (toybox bin, ncurses libs, dropbear,
#    lynx, nano, kernel modules under lib/modules/<ver>/).
cp -a "$SYSROOT/." "$ROOT/"

# 3. musl dynamic linker — copy from toolchain sysroot.
TC_SYSROOT="$DBOS_PROFILE_BUILD/toolchain/${TARGET}"
if [ -d "$TC_SYSROOT" ]; then
    # Prefer the toolchain's own sysroot layout; copy libc.so and ld-musl-*.so.1
    mkdir -p "$ROOT/lib"
    for so in "$TC_SYSROOT"/lib/libc.so "$TC_SYSROOT"/lib/ld-musl-*.so.1; do
        [ -f "$so" ] || continue
        cp -a "$so" "$ROOT/lib/"
    done
    # libstdc++ if any C++ ended up in the rootfs.
    for so in "$TC_SYSROOT"/lib/libstdc++.so*; do
        [ -f "$so" ] || continue
        cp -a "$so" "$ROOT/lib/"
    done
fi

# 4. Toybox applet symlinks → /bin/toybox. Honor the applet list captured at
#    recipe time.
applets="$DBOS_PROFILE_BUILD/.toybox-applets"
if [ -f "$applets" ]; then
    while IFS= read -r a; do
        [ -n "$a" ] || continue
        case "$a" in toybox) continue;; esac
        # Default to /bin; toybox is fine with absolute path resolution.
        if [ ! -e "$ROOT/bin/$a" ]; then
            ln -sf toybox "$ROOT/bin/$a"
        fi
    done < "$applets"
fi
# Make sh available unconditionally (toybox provides it).
[ -e "$ROOT/bin/sh" ] || ln -sf toybox "$ROOT/bin/sh"

# 5. /etc skeleton — minimal, profile overlay can override any of these.
cat > "$ROOT/etc/hostname" <<EOF
${HOSTNAME:-dbos}
EOF

# Both users default to mksh for the line-editing/history/completion UX.
# /etc/rc and recipe scripts have explicit #!/bin/sh shebangs, so toybox
# sh is still what runs the boot path — flipping login shells does not
# change that. If mksh ever goes missing, drop to single-user with
# `init=/bin/sh` on the kernel cmdline.
cat > "$ROOT/etc/passwd" <<'EOF'
root:x:0:0:root:/root:/bin/mksh
dbos:x:1000:1000:dbos:/home/dbos:/bin/mksh
EOF
cat > "$ROOT/etc/shells" <<'EOF'
/bin/sh
/bin/mksh
EOF
cat > "$ROOT/etc/group" <<'EOF'
root:x:0:
dbos:x:1000:
EOF
# Default password for both root and dbos is "dbos" — explicitly set since
# toybox login refuses empty-password fields. Generated once at build time;
# regenerate with: openssl passwd -6 <newpw>
DEFAULT_PWHASH='$6$XQeY7AAo5I7tNVQi$ivOy3o/VSwUe2lAr4VbuLCbae50cFc0hJ3DLTd9QDXdx8lsIqffU7E1M.baPz7l95BC2QwsrRWDt7YaPSA/3b/'
cat > "$ROOT/etc/shadow" <<EOF
root:$DEFAULT_PWHASH:0:0:99999:7:::
dbos:$DEFAULT_PWHASH:0:0:99999:7:::
EOF
chmod 0640 "$ROOT/etc/shadow"

# /etc/issue is supplied by the profile rootfs-overlay (see
# profiles/_common/rootfs-overlay/etc/issue). Write a minimal fallback
# here so a profile that drops the overlay still has a sane prompt.
cat > "$ROOT/etc/issue" <<EOF

DBOS \\n  v$DBOS_VERSION  on \\l

EOF

cat > "$ROOT/etc/profile" <<'EOF'
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
export PS1='\u@\h:\w\$ '
umask 022
# mksh reads $ENV for interactive shells. Point it at a system-wide rc;
# users can still drop a ~/.mkshrc to override.
export ENV=/etc/mkshrc

# Print the dynamic MOTD on top-level interactive logins only — nested
# shells (running mc, screen, scripts) shouldn't redraw it.
if [ "${SHLVL:-1}" -le 1 ] && [ -t 0 ] && [ -r /etc/motd ]; then
    cat /etc/motd
fi
EOF

# System-wide mksh rc: enable emacs-mode line editing, sane history,
# command + filename completion. mksh's completion is "good enough"
# (filenames, $PATH commands, variables) — no bash-completion needed.
cat > "$ROOT/etc/mkshrc" <<'EOF'
# Loaded for every interactive mksh via $ENV (set in /etc/profile).

# Line editor: emacs by default, vi available via `set -o vi`.
set -o emacs

# History: keep a generous in-memory buffer plus a per-user file.
HISTFILE=$HOME/.mksh_history
HISTSIZE=2000

# Prompt with exit-status hint and current path.
PS1='${USER}@${HOSTNAME%%.*}:${PWD/#$HOME/~}$ '

alias ls='ls --color=auto 2>/dev/null || ls'
alias ll='ls -lh'
alias la='ls -lha'
alias grep='grep --color=auto 2>/dev/null || grep'

# Source the user's own rc last so it can override anything above.
[ -r "$HOME/.mkshrc" ] && . "$HOME/.mkshrc"
EOF

cat > "$ROOT/etc/fstab" <<'EOF'
# fs        mountpoint  type    options             dump pass
proc        /proc       proc    defaults            0 0
sysfs       /sys        sysfs   defaults            0 0
devtmpfs    /dev        devtmpfs defaults           0 0
tmpfs       /tmp        tmpfs   defaults,mode=1777  0 0
tmpfs       /run        tmpfs   defaults,mode=0755  0 0
EOF

# /etc/rc — runs once at boot (executed by /init via toybox oneit).
# Kept deliberately simple to avoid tripping toybox sh edge cases on old hw.
cat > "$ROOT/etc/rc" <<'EOF'
#!/bin/sh
mountpoint -q /proc || mount -t proc proc /proc
mountpoint -q /sys  || mount -t sysfs sysfs /sys
mountpoint -q /dev  || mount -t devtmpfs devtmpfs /dev
mountpoint -q /tmp  || mount -t tmpfs -o mode=1777 tmpfs /tmp
mountpoint -q /run  || mount -t tmpfs -o mode=0755 tmpfs /run

hostname -F /etc/hostname 2>/dev/null
ifconfig lo 127.0.0.1 up 2>/dev/null

# Bring up the first non-loopback wired interface via DHCP. /etc/network
# selects the policy; default is "auto" (try every iface). Override by
# putting IFACE=eth1 (or NETWORK=static + STATIC_IP=...) into /etc/network.
[ -f /etc/network ] && . /etc/network
[ -n "${NETWORK:-}" ] || NETWORK=auto

# Apply persistent hardening / tuning from /etc/sysctl.d/*.conf. Toybox
# sysctl honors -p; we suppress its output so failed entries (e.g. a
# sysctl that needs a module not yet loaded) don't clutter the boot log.
for f in /etc/sysctl.d/*.conf; do
    [ -r "$f" ] && sysctl -p "$f" >/dev/null 2>&1
done

# Allow toybox ping (SOCK_DGRAM) to work for everyone, including root.
echo 0 65535 > /proc/sys/net/ipv4/ping_group_range 2>/dev/null

if [ "$NETWORK" = "auto" ] || [ "$NETWORK" = "dhcp" ]; then
    ifaces="${IFACE:-}"
    if [ -z "$ifaces" ]; then
        for i in /sys/class/net/*; do
            n=${i##*/}
            [ "$n" = "lo" ] && continue
            ifaces="$ifaces $n"
        done
    fi
    for n in $ifaces; do
        [ -d "/sys/class/net/$n" ] || continue
        ifconfig "$n" up 2>/dev/null
        # toybox dhcp: -i IFACE, -s SCRIPT, -b background, -q quit on lease.
        # Fully detach stdio: -b daemonizes and would otherwise keep /dev/console
        # open, scribbling "udhcp: sending discover..." over the login prompt.
        # User-visible lease announcement is done by dhcp.script instead.
        dhcp -b -i "$n" -s /usr/share/dbos/dhcp.script </dev/null >/dev/null 2>&1 &
    done
elif [ "$NETWORK" = "static" ]; then
    ifconfig "${IFACE:-eth0}" "${STATIC_IP:?STATIC_IP required for static}" \
        netmask "${STATIC_NETMASK:-255.255.255.0}" up
    [ -n "${STATIC_GW:-}" ] && route add default gw "$STATIC_GW"
    [ -n "${STATIC_DNS:-}" ] && printf 'nameserver %s\n' $STATIC_DNS > /etc/resolv.conf
fi

# Build /etc/motd: static template + a one-shot dynamic block (kernel,
# uptime, IP, mem, disk). Regenerated each boot so the values are fresh.
build_motd() {
    [ -r /etc/motd.template ] || return 0
    {
        cat /etc/motd.template
        printf '  System status:\n'
        printf '    Kernel    %s\n' "$(uname -srm)"
        printf '    Uptime    %s\n' "$(uptime 2>/dev/null | sed 's/^[[:space:]]*//')"
        ip4=$(ifconfig 2>/dev/null \
            | awk '/^[a-z]/ {ifn=$1} /inet / && ifn != "lo" {print ifn": "$2; exit}')
        printf '    Address   %s\n' "${ip4:-(no IPv4 yet)}"
        mem=$(awk '/MemAvailable:/ {printf "%.0f MB free", $2/1024}' /proc/meminfo)
        printf '    Memory    %s\n' "$mem"
        df=$(df -h / 2>/dev/null | awk 'NR==2 {printf "%s used of %s (%s)", $3, $2, $5}')
        printf '    Root FS   %s\n' "$df"
        printf '\n'
    } > /etc/motd
}
build_motd

# First-boot host keys for dropbear, then start the daemon.
mkdir -p /etc/dropbear
[ -f /etc/dropbear/dropbear_rsa_host_key     ] || dropbearkey -t rsa     -f /etc/dropbear/dropbear_rsa_host_key     >/dev/null 2>&1
[ -f /etc/dropbear/dropbear_ecdsa_host_key   ] || dropbearkey -t ecdsa   -f /etc/dropbear/dropbear_ecdsa_host_key   >/dev/null 2>&1
[ -f /etc/dropbear/dropbear_ed25519_host_key ] || dropbearkey -t ed25519 -f /etc/dropbear/dropbear_ed25519_host_key >/dev/null 2>&1
dropbear -R -B 2>/dev/null
EOF
chmod 0755 "$ROOT/etc/rc"

# DHCP state script — invoked by toybox dhcp on lease events. The dhcp
# client exports interface, ip, subnet, router, dns, ... in the env.
mkdir -p "$ROOT/usr/share/dbos"
cat > "$ROOT/usr/share/dbos/dhcp.script" <<'EOF'
#!/bin/sh
# Called by toybox dhcp with $1 = deconfig|bound|renew|nak.

# Print one line to /dev/console *above* whatever's currently on screen
# (typically getty's "login:" prompt) without clobbering it. VT100 dance:
#   ESC 7        save cursor + attrs
#   ESC [ L      insert blank line at cursor's row (pushes current line down)
#   ESC [ 1 A    move up onto the inserted blank
#   \r MSG       write at column 0
#   ESC 8        restore cursor (back on the original prompt line, untouched)
# Falls back to a plain newline if /dev/console isn't writable.
notify() {
    if [ -w /dev/console ]; then
        printf '\0337\033[L\033[1A\r%s\0338' "$*" > /dev/console
    fi
}

case "$1" in
    deconfig)
        ifconfig "$interface" 0.0.0.0
        ;;
    bound|renew)
        ifconfig "$interface" "$ip" netmask "${subnet:-255.255.255.0}"
        for r in $router; do
            route add default gw "$r" dev "$interface" 2>/dev/null
        done
        if [ -n "$dns" ]; then
            : > /etc/resolv.conf
            for d in $dns; do
                printf 'nameserver %s\n' "$d" >> /etc/resolv.conf
            done
        fi
        [ "$1" = "bound" ] && \
            notify "[dhcp] $interface: $ip via ${router:-?}"
        ;;
    nak)
        # Lease denied; tear the iface back down so next attempt is clean.
        ifconfig "$interface" 0.0.0.0
        notify "[dhcp] $interface: lease denied"
        ;;
esac
EOF
chmod 0755 "$ROOT/usr/share/dbos/dhcp.script"

# Default /etc/network — empty means "use defaults from /etc/rc". Profiles
# can drop a different file via rootfs-overlay/etc/network for static IP.
cat > "$ROOT/etc/network" <<'EOF'
# DBOS network configuration. Sourced by /etc/rc at boot.
#
# Variables:
#   NETWORK     auto (default) | dhcp | static | none
#   IFACE       interface name; if unset and NETWORK=auto, every non-lo iface
#               is brought up with DHCP in parallel
#   STATIC_IP, STATIC_NETMASK, STATIC_GW, STATIC_DNS  (used when NETWORK=static)
#
# Examples:
#   NETWORK=dhcp; IFACE=eth0
#   NETWORK=static; IFACE=eth0; STATIC_IP=192.168.1.50
#       STATIC_NETMASK=255.255.255.0; STATIC_GW=192.168.1.1
#       STATIC_DNS="1.1.1.1 9.9.9.9"
NETWORK=auto
EOF

# Placeholder resolv.conf — a public resolver, in case DHCP gets nothing
# useful (or NETWORK=none and you still want name resolution).
cat > "$ROOT/etc/resolv.conf" <<'EOF'
nameserver 1.1.1.1
nameserver 9.9.9.9
EOF

# /etc/hosts — minimum sane entries.
cat > "$ROOT/etc/hosts" <<EOF
127.0.0.1   localhost ${HOSTNAME:-dbos}
::1         localhost ip6-localhost
EOF

# /etc/inittab — toybox init reads this. Format:
#   <id>:<runlevels>:<action>:<command>
# We respawn getty on tty1 and ttyS0 (so both VGA and qemu/serial users
# get a login). sysinit lines are not used; /etc/rc handles that.
cat > "$ROOT/etc/inittab" <<'EOF'
::sysinit:/etc/rc
::respawn:/bin/getty 38400 tty1
::respawn:/bin/getty 38400 tty2
::respawn:/bin/getty 115200 ttyS0
::ctrlaltdel:/bin/poweroff
::shutdown:/bin/sync
EOF

# 6. Profile overlay — copied last so it can override anything above.
#    Inheritance: walk parent → child so child can override parent.
for ov_dir in $(profile_files rootfs-overlay); do
    [ -d "$ov_dir" ] || continue
    [ -n "$(ls -A "$ov_dir" 2>/dev/null)" ] || continue
    log "applying overlay from $ov_dir"
    cp -a "$ov_dir/." "$ROOT/"
done

# 6a. Substitute @VERSION@ / @RELEASE_DATE@ into select files copied from
# overlays (currently /etc/issue and /etc/motd.template), then convert
# \e and \033 escape literals into real ESC bytes so getty's plain
# read-and-emit treats them as ANSI control sequences.
for f in "$ROOT/etc/issue" "$ROOT/etc/motd.template"; do
    [ -f "$f" ] || continue
    sed -i \
        -e "s|@VERSION@|$DBOS_VERSION|g" \
        -e "s|@RELEASE_DATE@|$DBOS_RELEASE_DATE|g" \
        "$f"
    # Convert escape literals to real bytes. POSIX awk has sprintf("\033").
    awk 'BEGIN{ESC=sprintf("\033")}
         {gsub(/\\033/, ESC); gsub(/\\e/, ESC); print}' "$f" > "$f.tmp"
    mv "$f.tmp" "$f"
done

# 6b. /etc/dbos-release — machine-readable version metadata.
cat > "$ROOT/etc/dbos-release" <<EOF
NAME="DBOS"
PRETTY_NAME="Daniel's Boring OS $DBOS_VERSION"
VERSION="$DBOS_VERSION"
VERSION_ID="$DBOS_VERSION"
RELEASE_DATE="$DBOS_RELEASE_DATE"
PROFILE="$DBOS_PROFILE"
ARCH="$ARCH"
EOF

# 6c. Package manifest: /var/lib/dbos/{installed.db,files/,deps/}
# Inputs: $DBOS_PROFILE_BUILD/.manifests/<name>.files (per-recipe sysroot
# diffs captured by stage-userland.sh) plus each recipe's meta file. We
# emit only packages in the runtime closure (computed in stage-userland).
log "writing package manifest"
mkdir -p "$ROOT/var/lib/dbos/files" "$ROOT/var/lib/dbos/deps"
runtime_set="$DBOS_PROFILE_BUILD/.manifests/.runtime-set"
db="$ROOT/var/lib/dbos/installed.db"
{
    printf '# name\tversion\tdescription\n'
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        load_recipe_meta "$r"
        printf '%s\t%s\t%s\n' "$META_NAME" "$META_VERSION" "$META_DESCRIPTION"
        files_in="$DBOS_PROFILE_BUILD/.manifests/$r.files"
        [ -f "$files_in" ] && cp "$files_in" "$ROOT/var/lib/dbos/files/$r.list"
        printf '%s\n' "$META_RUNTIME_DEPS" > "$ROOT/var/lib/dbos/deps/$r.runtime"
    done < "$runtime_set"
} > "$db"

# 6d. /usr/bin/dbos-pkg — small query CLI over the manifest.
cat > "$ROOT/usr/bin/dbos-pkg" <<'EOF'
#!/bin/sh
# dbos-pkg — query the installed-package manifest.
# Subcommands: list | files <name> | owns <path> | info <name>
# Uses plain POSIX sh (no `set -eu`) — toybox sh rejects `-e` in this version.
DB=/var/lib/dbos/installed.db
case "${1:-list}" in
    list)
        # Skip header (lines starting with #) and pretty-print as columns.
        awk -F'\t' '!/^#/ { printf "%-18s %-14s %s\n", $1, $2, $3 }' "$DB"
        ;;
    files)
        [ $# -ge 2 ] || { echo "usage: dbos-pkg files <name>" >&2; exit 1; }
        f="/var/lib/dbos/files/$2.list"
        [ -f "$f" ] || { echo "dbos-pkg: no such package: $2" >&2; exit 1; }
        cat "$f"
        ;;
    owns)
        [ $# -ge 2 ] || { echo "usage: dbos-pkg owns <path>" >&2; exit 1; }
        # Strip leading slash to match list entries (relative to /).
        rel=${2#/}
        for f in /var/lib/dbos/files/*.list; do
            [ -f "$f" ] || continue
            grep -qxF "$rel" "$f" || continue
            n=${f##*/}; n=${n%.list}
            printf '%s\n' "$n"
            exit 0
        done
        echo "dbos-pkg: $2 not owned by any package" >&2
        exit 1
        ;;
    info)
        [ $# -ge 2 ] || { echo "usage: dbos-pkg info <name>" >&2; exit 1; }
        awk -F'\t' -v n="$2" '!/^#/ && $1==n { printf "name:        %s\nversion:     %s\ndescription: %s\n", $1, $2, $3; found=1 }
                              END { exit !found }' "$DB" \
            || { echo "dbos-pkg: no such package: $2" >&2; exit 1; }
        f="/var/lib/dbos/deps/$2.runtime"
        [ -f "$f" ] && printf 'runtime:     %s\n' "$(cat "$f")"
        ;;
    -h|--help|help)
        cat <<USAGE
dbos-pkg — query the installed-package manifest.
  dbos-pkg list                list installed packages with versions
  dbos-pkg files <name>        list files owned by <name>
  dbos-pkg owns <path>         show which package owns <path>
  dbos-pkg info <name>         show name/version/desc/runtime-deps
USAGE
        ;;
    *) echo "dbos-pkg: unknown subcommand: $1" >&2; exit 1 ;;
esac
EOF
chmod 0755 "$ROOT/usr/bin/dbos-pkg"

# 7. Strip everything we can to keep the image small.
find "$ROOT" -type f \( -name '*.so*' -o -perm -u+x \) 2>/dev/null | while read -r f; do
    "$STRIP" --strip-unneeded "$f" 2>/dev/null || true
done

log "rootfs assembled at $ROOT"
