# bats-incus
BATS helpers for [Incus](https://linuxcontainers.org/incus/).

`bats-incus` is a small helper library for [BATS](https://github.com/bats-core/bats-core)
that makes Incus-based tests and provisioning scripts **idempotent**:
push a file into an instance only when the remote copy is missing or older
than the local source(s).

The library is intentionally minimal: one helper per file, one public
helper so far (`newerthan`), no framework lock-in.

## Why bats-incus?

Two choices define the library: `newerthan` for idempotent file updates,
and BATS as the runner that sequences and tests them.

Shell's `check || update` idiom needs `check` to return 0 when no
update is needed and 1 when it is. `newerthan` is that check. Incus CLI
is idempotent at the resource level, but `incus file push` is not —
`newerthan` adds the missing file-level gate. It can be used in bash
scripts directly, but why introduce BATS?

1. Bash scripts grow messy without per-step names, `--filter`, or
   structured failures.
2. Deployment and verification belong together.
3. The language is still bash — no new DSL, so the excellent `incus`
   CLI stays in use.

## Features

- `newerthan` — gating helper: is the remote file at least as new as the
  newest local file?
- Single-argument shorthand: `newerthan <instance>/<path>` derives the
  local file from the basename of the remote path.
- Strict precondition: **all** declared local files must exist; a missing
  source is reported as a failure instead of silently skipping an update.
- Equal mtimes count as "newer" (`>=`), so `newerthan ... || push` is
  idempotent and does not re-push synchronized files.
- One helper per file; `load.bash` is the entry point.
- Usable both inside BATS `@test` blocks and in plain shell scripts.

## Requirements

- `bash`
- `incus` CLI with access to an Incus daemon (local or remote)
- `awk`
- `date` (GNU; remote-timestamp parsing falls back to BSD/macOS `date -j -f`)
- `bats-core >= 1.5` (to run `.bats` files)
- Optional, for the library's own test suite: `bats-support`, `bats-assert`

## Installation

### Option 1: system library path (recommended)

```bash
git clone https://github.com/nanjj/bats-incus.git
find bats-incus -type f -name '*.bash' \
    -exec sudo install -D {} /usr/lib/bats/{} \;
```

`bats_load_library` searches `/usr/lib/bats` by default when
`BATS_LIB_PATH` is unset or empty. If `BATS_LIB_PATH` is already
exported with a non-empty value, bats-core searches only that list —
prepend `/usr/lib/bats` to it, or use Option 2.

### Option 2: install only the `.bash` files

```bash
git clone https://github.com/nanjj/bats-incus.git
find bats-incus -type f -name '*.bash' \
    -exec install -D {} ~/.local/lib/bats/{} \;
export BATS_LIB_PATH="${BATS_LIB_PATH:-/usr/lib/bats}:${HOME}/.local/lib/bats"
```
Add the `export` line to your shell profile.

## Usage

`build.bats`:
```bash
#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
    bats_load_library 'bats-support'
    bats_load_library 'bats-assert'
    bats_load_library 'bats-incus'
}

@test "install nginx" {
    incus exec -T myct -- bash -c 'command -v nginx || (
    pacman --noconfirm -S nginx
    )'
}

@test "config nginx" {
    newerthan myct/etc/nginx/nginx.conf \
        nginx.{conf,key,crt} ||
    (
        incus file push -p nginx.{conf,key,crt} myct/etc/nginx/
        incus exec -T myct -- bash -c 'nginx -t && systemctl reload nginx'
    )
}
```

Run:
```bash
chmod +x build.bats
./build.bats # run all
./build.bats --filter install # run only the install
./build.bats --filter nginx   # run nginx all
```
## API

### `newerthan <remote_file> [local_file...]`

Check whether a file inside an Incus instance is at least as new as the
newest existing local file.

**Arguments**

|Argument       |Description                                       |
|---------------|--------------------------------------------------|
|`remote_file`  |Path inside an Incus instance, `<instance>/<path>`|
|`local_file...`|Zero or more local paths                          |

**Single-argument shorthand**

When no `local_file` is given, the basename of `remote_file` is used as
the sole local file, resolved relative to the current working directory:

```bash
newerthan myct/etc/nginx/nginx.conf
# equivalent to:
newerthan myct/etc/nginx/nginx.conf ./nginx.conf
```

When one or more local files are given, they are used verbatim. The
basename of `remote_file` is **not** added automatically; the caller's
explicit list is authoritative.

**Return value**

- `0` — remote is at least as new as the newest local file; caller's
  `||` branch is skipped.
- `1` — remote is older, or a precondition failed; caller's `||` branch
  should run (or the misconfiguration is surfaced).

**Error behavior (all return 1 with a diagnostic on stderr)**

|Condition             |Message                                                            |
|----------------------|-------------------------------------------------------------------|
|No arguments          |`newerthan: usage: newerthan <remote_file> [local_file]...`        |
|Any local file missing|`newerthan: local file does not exist: <path>`                     |
|Remote file unreadable|`newerthan: cannot read remote file time: <path>`                  |
|Remote is older       |`newerthan: <remote> (mtime=...) is OLDER than <local> (mtime=...)`|

## Semantics

`newerthan` is a **gating assertion**, not a pure comparator. Its contract
is:

> All declared local files exist **and** the remote file's mtime is `>=`
> the newest local mtime.

Consequences:

- **All local files must exist.** If any local file is missing, the
  helper fails. This is a precondition failure: without the source file,
  the caller's `|| push` branch cannot succeed either, so failing here
  surfaces the problem instead of silently doing nothing.
- **Equal mtimes count as "newer"** (`>=`). This keeps
  `newerthan ... || push` idempotent: an already-synchronized file is not
  pushed again.
- **Remote missing** fails with `cannot read remote file time`. The
  caller's `|| push` branch then creates the remote file.
- **Local missing** fails with `local file does not exist`. This includes
  the basename derived in single-argument form.

## Provisioning example

`newerthan` is useful beyond testing: it turns a BATS file into an
idempotent provisioning script. A real-world excerpt (`build.bats`):

`build.bats`:

```bash
#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup_file() {
    instance=$(incus create images:archlinux --quiet |
        awk 'sub("Instance name is: ", "")')
    export instance
    incus start "$instance"
    incus wait "$instance" ipv4
}

setup() {
    bats_load_library 'bats-support'
    bats_load_library 'bats-assert'
    bats_load_library 'bats-incus'
}

@test "install nginx" {
    newerthan ${instance}/etc/nginx/nginx.conf \
        nginx.sh || incus exec -T "${instance}" \
        -- bash -c "$(cat nginx.sh)"
}
    
@test "config nginx" {
    newerthan ${instance}/etc/nginx/nginx.conf \
        nginx.{conf,key,crt,sh} || (
        incus file push -p nginx.{conf,key,crt} ${instance}/etc/nginx/
        incus exec -T ${instance} -- bash -c "$(cat nginx.sh)")
}
    
    
```

`nginx.sh`:

```bash
set -eo pipefail
command -v nginx || pacman --noconfirm -S nginx
nginx -t && (
    systemctl daemon-reload
    if systemctl is-enabled nginx.service ; then
        systemctl stop nginx.service
        systemctl start nginx.service
    else
        systemctl enable nginx.service
        systemctl start nginx.service
    fi
)
```

Re-running the BATS file only pushes files whose local sources changed
since the last run.

## License

Apache-2.0. See [`LICENSE`](LICENSE) for the full text.

