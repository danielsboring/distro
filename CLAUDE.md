# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

DBOS ("Daniel's Boring OS") is a from-scratch Linux distro builder for old 32-bit x86 hardware. The whole build system is POSIX `sh` — no Make, no Python, no Bazel. The single entry point is `./dbos`.

`README.md` is the user-facing doc (boot, login, day-to-day). This file is the developer reference. Source license is **GPL-2.0-only** (`LICENSE`). Contributor AI-tooling policy lives in `docs/AI-USAGE.md` — TL;DR: use `Assisted-by: AGENT_NAME:MODEL_VERSION` trailers; do not author commits as the AI.

## Common commands

```sh
./dbos doctor                  # check host has required tools (run this first)
./dbos list                    # show buildable profiles and stages
./dbos build <profile>         # full build (toolchain → kernel → userland → rootfs → image)
./dbos build <profile> <stage> # run one stage
./dbos clean [<profile>]       # rm -rf build/ or build/<profile>
./dbos shell <profile>         # subshell with the cross toolchain on PATH
./dbos test <profile>          # headless QEMU boot smoke test (kernel + initramfs)
./dbos menuconfig <profile> kernel|toybox   # TUI editor; rewrites the profile fragment
./dbos bump kernel <ver>       # repin kernel.org tarball + sha256 in config/kernel.version
./dbos bump recipe <name> <ver># repin a userland recipe
./dbos bump mcm <sha|HEAD>     # repin musl-cross-make revision
```

Stages run in this order and are individually invokable: `toolchain kernel userland rootfs image`.

Per-stage logs land in `build/<profile>/logs/<stage>.log`; on failure the driver prints the last 30 lines and tells you the path to the full log.

## Architecture

### The stamp/input-checksum model (most important thing to understand)

There is no Makefile. Each stage is rerun iff the sha256 of its declared inputs changes. Stamps live at `build/<profile>/.stamps/<stage>` and contain that hash. Two functions in `dbos` drive this:

- `stage_inputs <stage>` — emits absolute paths the stage depends on (config files, profile fragments, the stage script itself, and the **previous stage's stamp file** so invalidation propagates forward).
- `stage_clean <stage>` — when a stamp goes stale, deletes the stage's working tree before rerunning. Critical because `extract()` is a no-op when the dest dir already exists; without `stage_clean` a version bump wouldn't actually pick up the new tarball.

Consequence: editing a kernel fragment, bumping a recipe version, or touching `scripts/stage-foo.sh` automatically and correctly invalidates the right stages. Force a full rebuild with `./dbos clean <profile>`.

`hash_inputs` (in `scripts/lib.sh`) hashes both file paths AND content for directories, so adding/renaming/removing a file inside an overlay tree invalidates the stamp.

### Profiles and inheritance

`profiles/<name>/profile.sh` sets at minimum `TARGET`, `MARCH`, `ARCH`, `HOSTNAME`, and `APPS` (the user-facing programs to install — libraries are pulled in transitively from each recipe's `meta`). `load_profile` in `scripts/lib.sh` enforces all five. A profile may declare `INHERITS=<other>`; `load_profile` then sources the parent first, then re-sources the child so child values win. **Single-level only — no transitive `INHERITS` chains.** `APPS` is conventionally set in `_common/profile.sh` and inherited; per-profile profiles override or extend with `APPS="$APPS extra1 extra2"`.

Profiles whose name starts with `_` (e.g. `_common`) are parents-only and hidden from `./dbos list`.

`profile_files <basename>` (in `lib.sh`) emits the parent's and child's copy of a file in inheritance order. Both `stage_inputs` (for stamping) and `stage-kernel.sh` (for fragment merging) use it, which is how parent kernel fragments contribute to the child's stamp hash.

### Kernel config flow

The kernel `.config` is built by merging `kernel/base.config` + each profile's `kernel.config` fragment (parent first, then child) on top of `allnoconfig`. `./dbos menuconfig <profile> kernel` re-derives the profile fragment as the **diff** between the user's edited `.config` and a clean baseline (`allnoconfig` + `base.config`), so the fragment only ever contains the profile's deltas. It then deletes the kernel/rootfs/image stamps so the next build picks the change up.

### Toybox config flow

Mirrors the kernel flow but toybox doesn't ship `diffconfig`, so the menuconfig path diffs against a fresh `defconfig` and keeps the changed `CONFIG_*` lines. Overrides live at `recipes/toybox/toybox.config` (single file — toybox config is not per-profile).

### Recipes

`recipes/<name>/build.sh` is sourced (not executed) by `stage-userland.sh`. Each recipe declares `<PREFIX>_VER` and `<PREFIX>_SHA256` and uses the helpers from `lib.sh`:

- `fetch <url> <sha256>` — caches into `build/cache/`, verifies sha256, prints path.
- `extract <tarball> <dest>` — idempotent (no-op if dest non-empty).
- `apply_patches` — applies `recipes/<name>/patches/*.patch` once, marked by `.dbos.patches_applied`. Prefer real patches over inline `sed` in build scripts.
- `toolchain_env` — exports `CC/CXX/AR/LD/RANLIB/STRIP/CFLAGS/SYSROOT/PATH` for cross builds. **Toybox is a special case** that unsets these and drives only `CROSS_COMPILE`, because its Makefile would otherwise double-prefix tool names.

`./dbos bump recipe <name> <ver>` finds the `<PREFIX>_VER` line, re-derives the URL by sourcing only the version + URL lines (sourcing the whole recipe would call `fetch`/`extract`/etc.), downloads, and rewrites both `_VER=` and `_SHA256=`.

### Recipe metadata and dependency resolution

Each recipe ships a sibling `recipes/<name>/meta` file — pure `KEY=VALUE`, sourceable, **must have no side effects**:

```sh
NAME=curl
VERSION=8.20.0
DESCRIPTION="HTTP/HTTPS client and library"
BUILD_DEPS="zlib mbedtls"
RUNTIME_DEPS="zlib mbedtls ca-certificates"
```

The build is driven from a profile's `APPS=` list (in `profiles/<name>/profile.sh` or `_common/profile.sh`). `stage-userland.sh` calls `topo_sort` (in `lib.sh`) to walk `BUILD_DEPS` transitively and compile in dep order. `closure_runtime` walks `RUNTIME_DEPS` to compute what actually ships in the rootfs (build-only deps that aren't also runtime deps are excluded). Both helpers use **subshell function bodies** (`()` not `{}`) — POSIX sh has no `local`, so recursion would otherwise clobber variables.

### Per-package manifest

`stage-userland.sh` **wipes `$SYSROOT` at the start of every run, preserving only `lib/modules`** (planted there by the kernel stage). This isn't an optimization — it's a correctness requirement. The per-recipe file capture below diffs `$SYSROOT` before vs. after each recipe; if files left over from prior builds were still present at "before" time, the diff would be empty and `installed.db` would lose track of which package owns what.

After each recipe runs, `stage-userland.sh` snapshots `$SYSROOT` before/after and writes `build/<profile>/.manifests/<name>.files`. `stage-rootfs.sh` consumes those plus each `meta` to populate:

- `/etc/dbos-release` — machine-readable release metadata.
- `/var/lib/dbos/installed.db` — TSV: `name<TAB>version<TAB>description`.
- `/var/lib/dbos/files/<name>.list` — files owned by each package (paths relative to /).
- `/var/lib/dbos/deps/<name>.runtime` — runtime deps.

`/usr/bin/dbos-pkg` is a small shell front-end: `list | files | owns | info`. Live install/remove is **not yet implemented** — the manifest is the substrate for v0.2.

### Splash + welcome (text only)

- Pre-login `/etc/issue`: ANSI-colored DBOS banner from `profiles/_common/rootfs-overlay/etc/issue`. Uses getty escapes (`\n`, `\l`, `\m`, `\r`) and the placeholder `@VERSION@` substituted at rootfs-assembly time.
- Post-login MOTD: a static template at `/etc/motd.template` (overlay-supplied) is concatenated with a dynamic block (kernel, uptime, IP, mem, disk) at boot by `/etc/rc → build_motd`. `/etc/profile` cats the result on top-level interactive logins (`SHLVL <= 1`).
- Profiles override either by dropping their own copy in `<profile>/rootfs-overlay/etc/{issue,motd.template}`.

### Toolchain

`stage-toolchain.sh` clones `musl-cross-make` at the pinned `MUSL_CROSS_MAKE_REV` and writes a generated `config.mak` from `config/toolchain.versions`. Important constraint documented in that file: pinned component versions (gcc/binutils/musl/gmp/mpc/mpfr/linux) **must match what the chosen MCM rev's `hashes/` dir vouches for**, otherwise the build fails with "no rule to make target …". After a `./dbos bump mcm`, inspect `build/<profile>/musl-cross-make/hashes/` and adjust `config/toolchain.versions` accordingly.

### Conventions

- POSIX `sh` only. No bashisms. `set -eu` at the top of every **build-host** script.
- Every stage script begins with `. "$DBOS_ROOT/scripts/lib.sh"`.
- Use `log` / `die` from `lib.sh` for messages; both go to stderr.
- Path with spaces is not supported (the stamp argument-passing trick in `run_stage` would break).
- All build-host scripts carry an `SPDX-License-Identifier: GPL-2.0-only` line as their second line.

### Things that have bitten us (read before debugging)

- **Toybox sh rejects `set -eu`** — *target-side* shell scripts (anything shipped in the rootfs and run by toybox `/bin/sh`) must not use `-e` or it's `set: bad -e`. Use plain `[ ... ] || { ...; exit 1; }` patterns instead. Scripts that explicitly run under `/bin/mksh` are fine.
- **Toybox shipped without `awk` by default.** It lives in `toys/pending/` so neither `make defconfig` nor `list_pending` reflects it correctly. We force-enable it via `CONFIG_AWK=y` in `recipes/toybox/toybox.config`. Several places (the boot-time MOTD builder, `dbos-pkg list`) silently produce empty output without it.
- **POSIX sh has no `local`.** Recursive helpers (`_topo_visit`, `_runtime_collect` in `lib.sh`) use **subshell function bodies** (`name() ( ... )`, parens not braces) so each call has its own variable scope. Without that, recursion clobbers the parent's `$n`/`$work` and emits the same node multiple times.
- **Cross-compile feature detection that needs to *run* probe binaries** — used by mksh's `Build.sh` and mandoc's custom `configure`. Those scripts compile a small program with `$CC` and try to execute it. We side-step the cross-execution problem by linking probes statically (`LDSTATIC=-static` for mksh, `-static` injected into `CFLAGS` for mandoc) so the i686 ELF runs natively on the x86_64 build host via the kernel's IA32 emulation. Build hosts without `CONFIG_IA32_EMULATION` will fail those recipes.
- **Toybox applet enumeration** uses toybox's own `scripts/install.c` (compiled with the host `gcc`, run on the host) — that's what `make install` uses internally and it reflects the actual built-in applets. Earlier versions used `make list_pending` which lists every file in `toys/pending/*.c` regardless of build state and produced bogus `/bin/<applet> → toybox` symlinks that shadowed real binaries (notably `/bin/man` shadowing mandoc's `man`).
- **The toolchain stamp depends on `profile.sh`.** Editing the profile (e.g. extending `APPS`) invalidates the toolchain stamp via `TARGET`/`MARCH` even if those didn't change in content. Be aware that profile edits force ~25 min of rebuild.

### Boot test (`./dbos test <profile>`)

`scripts/test-boot.sh` boots kernel + initramfs under `qemu-system-i386`, scripts a login as `root`/`dbos` over the serial console, runs a marker-wrapped probe (`echo MARK; …; echo MARK_END`), and greps the captured log for expected substrings. Add a new check by appending one `printf` block to the input pipeline and one `check` line. Patterns are extended regex against the raw serial-console capture (`tr -d '\r'` is applied; ANSI escapes are not stripped, so don't grep for things they sit inside).
