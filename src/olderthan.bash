#!/usr/bin/env bash
# bats-incus: Incus file assertion helpers for BATS

_modtime() {
    local rfile=$1
    local raw ts

    raw=$(incus file info "$rfile" 2>/dev/null |
        awk 'sub(/^Modified:[[:space:]]+/, "") { print; exit }') || return 1

    [ -n "$raw" ] || return 1

    ts=$(date -d "$raw" '+%s' 2>/dev/null) ||
        ts=$(date -j -f '%Y-%m-%d %H:%M:%S %z' "$raw" '+%s' 2>/dev/null) ||
        return 1

    printf '%s\n' "$ts"
}

olderthan() {
    if [ "$#" -lt 2 ]; then
        echo "olderthan: usage: olderthan <remote_file> <local_file>..." >&2
        return 1
    fi

    local remote_file=$1
    shift

    local remote_time
    remote_time=$(_modtime "$remote_file") || {
        echo "olderthan: cannot read remote file time: $remote_file" >&2
        return 1
    }

    local latest="" f
    for f in "$@"; do
        [ -e "$f" ] || continue
        if [ -z "$latest" ] || [ "$f" -nt "$latest" ]; then
            latest=$f
        fi
    done

    if [ -z "$latest" ]; then
        echo "olderthan: no local file exists among: $*" >&2
        return 1
    fi

    local latest_time
    latest_time=$(date -r "$latest" '+%s') || {
        echo "olderthan: cannot stat local file: $latest" >&2
        return 1
    }

    if [ "$remote_time" -lt "$latest_time" ]; then
        return 0
    fi

    echo "olderthan: $remote_file (mtime=$remote_time) is NOT older than $latest (mtime=$latest_time)" >&2
    return 1
}
