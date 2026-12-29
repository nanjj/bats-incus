#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

# One shared instance for the whole file: per-file setup avoids spawning
# a fresh Arch container per @test.
setup_file() {
    instance=$(incus create images:archlinux --quiet |
        awk 'sub("Instance name is: ", "")')
    export instance
    incus start "$instance"
    incus wait "$instance" ipv4
    # Use explicit UTC to avoid timezone drift between local touch and the
    # timestamp reported by `incus file info`.
    touch -d '2020-01-01 00:00:00 UTC' "$BATS_FILE_TMPDIR"/old-2020-01-01
    touch -d '2024-01-01 00:00:00 UTC' "$BATS_FILE_TMPDIR"/new-2024-01-01
    incus exec "$instance" -- bash -c '
          mkdir -p /tmp/remoted-2022-06-01
          touch -d "2022-06-01 00:00:00 UTC" /tmp/remote-2022-06-01
          touch -r /tmp/remote-2022-06-01 /tmp/remoted-2022-06-01
          mkdir -p /tmp/remoted-2024-01-01
          touch -d "2024-01-01 00:00:00 UTC" /tmp/remote-2024-01-01
          touch -r /tmp/remote-2024-01-01 /tmp/remoted-2024-01-01
          mkdir -p /tmp/remoted-2025-01-01
          touch -d "2025-01-01 00:00:00 UTC" /tmp/remote-2025-01-01
          touch -r /tmp/remote-2025-01-01 /tmp/remoted-2025-01-01'
}

teardown_file() {
    incus delete "$instance" --force
}

setup() {
    bats_load_library 'bats-support'
    bats_load_library 'bats-assert'
    load '../load'
}

# bats file_tags=tn:newerthan
@test "fails single param and no local file" {
    run -1 newerthan "${instance}/etc/hosts"
    assert_output -p "local file does not exist: hosts"
}

@test "fails no remote file" {
    run -1 newerthan "${instance}/does-not-exist" \
        "$BATS_FILE_TMPDIR/new-2024-01-01"
    assert_output -p "cannot read remote file time"
}

@test "fails no local file" {
    run -1 newerthan "${instance}/etc/hosts" \
        "$BATS_FILE_TMPDIR/nonexistent-1" \
        "$BATS_FILE_TMPDIR/nonexistent-2"
    assert_output -p "local file does not exist:"
}

@test "fails when any local file does not exist" {
    run -1 newerthan "${instance}/tmp/remote-2025-01-01" \
        "$BATS_FILE_TMPDIR/nonexistent" "$BATS_FILE_TMPDIR/new-2024-01-01"
    assert_output -p "local file does not exist:"
    assert_output -p "nonexistent"
}

@test "fails remote file older local file" {
    # remote = 2022, newest local = 2024 → remote is older → must fail,
    # which triggers the caller's `|| push` branch.
    run -1 newerthan "${instance}/tmp/remote-2022-06-01" "$BATS_FILE_TMPDIR/new-2024-01-01"
    assert_output -p "is OLDER than"
}

@test "fails remote file is older than the newest local" {
    # remote = 2022, locals = {2020, 2024}. newest local = 2024.
    # remote < 2024 → fail. Guards against using the oldest local (2020)
    # instead of the newest, which would have incorrectly succeeded.
    run -1 newerthan "${instance}/tmp/remote-2022-06-01" \
        "$BATS_FILE_TMPDIR/old-2020-01-01" \
        "$BATS_FILE_TMPDIR/new-2024-01-01"
}

@test "fails single argument derives remote basename" {
    # remote: 2022; CWD/new: 2024 → remote older → fail (triggers push)
    incus exec "$instance" -- touch -d '2022-06-01 00:00:00 UTC' /tmp/new-2024-01-01
    cd ${BATS_FILE_TMPDIR}
    run -1 newerthan "${instance}/tmp/new-2024-01-01"
    assert_output -p "is OLDER than"
}

@test "fails single argument when local does not exist" {
    # remote basename is "no-such-local-file"; nothing to compare → fail
    incus exec "$instance" -- touch -d '2025-01-01 00:00:00 UTC' \
        /tmp/no-such-local-file
    cd ${BATS_FILE_TMPDIR}
    run -1 newerthan "${instance}/tmp/no-such-local-file"
    assert_output -p "local file does not exist:"
}

@test "fails nonexistent local files" {
    run -1 newerthan "${instance}/tmp/remote-2025-01-01" \
        "$BATS_FILE_TMPDIR/nonexistent" "$BATS_FILE_TMPDIR/new-2024-01-01"
    assert_output -p "local file does not exist:"
}

@test "when remote file is newer than newest local file" {
    run -0 newerthan "${instance}/tmp/remote-2025-01-01" \
        "$BATS_FILE_TMPDIR/new-2024-01-01"
    run -0 newerthan "${instance}/tmp/remoted-2025-01-01" \
        "$BATS_FILE_TMPDIR/new-2024-01-01"
}

@test "when remote and newest local have equal mtime (idempotent skip)" {
    # Equal mtime must yield success so `newerthan … || push` does not
    # re-push an already-synchronized file.
    run -0 newerthan "${instance}/tmp/remote-2024-01-01" \
        "$BATS_FILE_TMPDIR/new-2024-01-01"
    run -0 newerthan "${instance}/tmp/remoted-2024-01-01" \
        "$BATS_FILE_TMPDIR/new-2024-01-01"
}

@test "single argument when remote newer than local" {
    # remote: 2025; CWD/new: 2024 → remote newer → pass (skip push)
    incus exec "$instance" -- touch -d '2025-01-01 00:00:00 UTC' /tmp/new-2024-01-01
    cd ${BATS_FILE_TMPDIR}
    run -0 newerthan "${instance}/tmp/new-2024-01-01"
}
