#!/usr/bin/env bash
#
# Provides the `md5same` assertion: check whether a file md5sum
# inside an Incus instance is same with the local one.

# ---------------------------------------------------------------------------
# Private helper: _md5sum
#
# md5sum of a file inside an Incus instance.
#
# Arguments:
#   $1 - remote file spec, "<instance>/<path>"
#
# Output (stdout):
#   the file's md5sum.
#
# Returns:
#   0 on success, 1 on failure (file not found, or incus exec failed).
# ---------------------------------------------------------------------------
_md5sum() {
    local instance=${1%%/*}
    local path=/${1#*/}
    incus exec -T "$instance" -- md5sum "$path" 2>/dev/null |
        awk 'sub("'$path'",""){print $1}'
}

# ---------------------------------------------------------------------------
# Public assertion: md5same
#
# Check whether a file inside an Incus instance md5sum is same with
# the local one.
#
# Usage:
#   md5same <remote_file> [local_file]
#
# Arguments:
#   remote_file - path inside an Incus instance, "<instance>/<path>"
#   local_file  - zero or one paths on the local filesystem
#
# Single-argument shorthand:
#   When no local_file is given, the basename of remote_file (the substring
#   after the last "/") is used as the sole local file. The basename is
#   resolved relative to the current working directory.
#
#     md5same myct/etc/nginx/nginx.conf
#     # equivalent to:
#     md5same myct/etc/nginx/nginx.conf nginx.conf
#
# ---------------------------------------------------------------------------
md5same() {
    if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
        echo "md5same: usage: md5same <remote_file> [local_file]" >&3
        return 1
    fi

    local remote_file=$1
    local local_file=$2

    if [ "${local_file}" = "" ]; then
        local_file="${remote_file##*/}"
    fi

    local remote_md5sum=$(_md5sum "$remote_file") || {
        echo "md5same: cannot md5sum remote file: $remote_file" >&3
        return 1
    }

    local local_md5sum=$(md5sum "$local_file" |
          awk 'sub("'${local_file}'", ""){print $1}') || {
        echo "md5same: cannot md5sum local file: $local_file" >&3
        return 1
    }

    [ "${remote_md5sum}" = "${local_md5sum}" ]
}
