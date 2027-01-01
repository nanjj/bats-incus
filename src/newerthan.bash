#!/usr/bin/env bash
#
# Provides the `newerthan` assertion: check whether a file inside an
# Incus instance is at least as new as the newest of a set of local files.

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
#   0 on success, 1 on failure (file not found, or incus exec failed).
# ---------------------------------------------------------------------------
_modtime() {
    local instance=${1%%/*}
    local path=/${1#*/}
    incus exec -T "$instance" -- date -r "$path" '+%s' 2>/dev/null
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
# ---------------------------------------------------------------------------
newerthan() {
    if [ "$#" -lt 1 ]; then
        echo "newerthan: usage: newerthan <remote_file> [local_file]..." >&3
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
            echo "newerthan: local file does not exist: $f" >&3
            return 1
        fi
    done

    # --- Remote mtime ---
    local remote_time
    remote_time=$(_modtime "$remote_file") || {
        echo "newerthan: cannot read remote file time: $remote_file" >&3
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
        echo "newerthan: cannot stat local file: $latest" >&3
        return 1
    }

    if [ "$remote_time" -ge "$latest_time" ]; then
        return 0
    fi

    echo "newerthan: $remote_file (mtime=$remote_time) is OLDER than $latest (mtime=$latest_time)" >&3
    return 1
}
