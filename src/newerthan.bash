#!/usr/bin/env bash
# bats-incus: BATS assertions for Incus instances
#
# Provides the `newerthan` assertion: check whether a file inside an
# Incus instance is at least as new as the newest of a set of local files.
# Intended for use in the idiom:
#
#     newerthan <instance>/<path> <local_file>... || \
#         incus file push <local_file> <instance>/<path>

# ---------------------------------------------------------------------------
# Private helper: _modtime
#
# Parse the mtime of a file inside an Incus instance as Unix epoch seconds.
#
# Arguments:
#   $1 - remote file spec, "<instance>/<path>"
#
# Output (stdout):
#   Unix epoch seconds.
#
# Returns:
#   0 on success, 1 on failure (file not found or unparsable timestamp).
# ---------------------------------------------------------------------------
_modtime() {
    local rfile=$1
    local raw ts

    # Extract the "Modified: <timestamp>" line from `incus file info` output.
    raw=$(incus file info "$rfile" 2>/dev/null |
        awk 'sub(/^Modified:[[:space:]]+/, "") { print; exit }') || return 1

    [ -n "$raw" ] || return 1

    # Parse the timestamp. Prefer GNU date (-d), fall back to BSD/macOS date
    # (-j -f) for portability on macOS hosts talking to a remote Incus server.
    ts=$(date -d "$raw" '+%s' 2>/dev/null) ||
        ts=$(date -j -f '%Y-%m-%d %H:%M:%S %z' "$raw" '+%s' 2>/dev/null) ||
        return 1

    printf '%s\n' "$ts"
}

# ---------------------------------------------------------------------------
# Public assertion: newerthan
#
# Check whether a file inside an Incus instance is at least as new as
# the newest of the given local files.
#
# Usage:
#   newerthan <remote_file> [local_file...]
#
# Arguments:
#   remote_file    - path inside an Incus instance, "<instance>/<path>"
#   local_file...  - zero or more paths on the local filesystem
#
# Single-argument shorthand:
#   When no local_file is given, the basename of remote_file (the substring
#   after the last "/") is used as the sole local file. The basename is
#   resolved relative to the current working directory.
#
#     newerthan myct/etc/nginx/nginx.conf
#     # equivalent to:
#     newerthan myct/etc/nginx/nginx.conf nginx.conf
#
# Multi-argument form:
#   When one or more local files are given, they are used verbatim. The
#   basename of remote_file is NOT added automatically: the caller's
#   explicit list is authoritative. This keeps behavior predictable when
#   the local file lives elsewhere or intentionally differs in name.
#
# Semantics:
#   Computes the mtime of the remote file and of the newest existing local
#   file. Returns 0 if remote_mtime >= newest_local_mtime, 1 otherwise.
#
#   Equal mtimes are treated as "not older": the remote copy is assumed to
#   be up to date, so the caller's `||` branch is skipped. This keeps the
#   common `newerthan ... || push` idiom idempotent.
#
# Typical usage:
#   newerthan myct/etc/config ./config ||
#       incus file push ./config myct/etc/config
#
# Error behavior (all return 1 with a diagnostic on stderr):
#   - No arguments at all (usage).
#   - Remote file cannot be read (missing or unparsable mtime).
#   - No local file exists among the resolved local files.
#   - Remote file is strictly older than the newest local file.
#
# Notes:
#   - ALL local files must exist. If any local file is missing, the
#     assertion fails with a diagnostic naming the missing file.
#   - Comparison is non-strict (>=), so equal mtimes yield success.
#   - Single-argument form resolves the derived basename against CWD;
#     a missing derived basename is reported the same way.
# ---------------------------------------------------------------------------
newerthan() {
    if [ "$#" -lt 1 ]; then
        echo "newerthan: usage: newerthan <remote_file> [local_file]..." >&2
        return 1
    fi

    local remote_file=$1
    shift

    local -a locals=("$@")
    if [ "${#locals[@]}" -eq 0 ]; then
        locals=("${remote_file##*/}")
    fi

    # --- Precondition: every declared local file must exist ---
    local f
    for f in "${locals[@]}"; do
        if [ ! -e "$f" ]; then
            echo "newerthan: local file does not exist: $f" >&2
            return 1
        fi
    done

    # --- Remote mtime ---
    local remote_time
    remote_time=$(_modtime "$remote_file") || {
        echo "newerthan: cannot read remote file time: $remote_file" >&2
        return 1
    }

    # --- Newest local file (all exist at this point) ---
    local latest="${locals[0]}"
    for f in "${locals[@]}"; do
        if [ "$f" -nt "$latest" ]; then
            latest=$f
        fi
    done

    # --- Compare (non-strict: equal mtimes count as "newer") ---
    local latest_time
    latest_time=$(date -r "$latest" '+%s') || {
        echo "newerthan: cannot stat local file: $latest" >&2
        return 1
    }

    if [ "$remote_time" -ge "$latest_time" ]; then
        return 0
    fi

    echo "newerthan: $remote_file (mtime=$remote_time) is OLDER than $latest (mtime=$latest_time)" >&2
    return 1
}
