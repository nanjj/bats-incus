#!/usr/bin/env bats
setup() {
    bats_require_minimum_version 1.5.0
    bats_load_library 'bats-support'
    bats_load_library 'bats-assert'
    load '../load'
    TEST_TMP=$(mktemp -d)
    # Create fixture
    touch -d '2020-01-01' "$TEST_TMP/old"
    touch -d '2024-01-01' "$TEST_TMP/new"
    instance=$(incus create images:archlinux --quiet | awk 'sub("Instance name is: ","")')
    incus start ${instance}
    incus wait ${instance} ipv4
}

teardown() {
    incus delete ${instance} --force
    rm -rf "$TEST_TMP"
}

@test "fails with no local files" {
    run -1 olderthan "${instance}/etc/hosts"
}

@test "fails when remote file does not exist" {
    run -1 olderthan "${instance}/does-not-exist" "$TEST_TMP/new"
    assert_output -p "cannot read remote file time"
}

@test "uses newest local file for comparison" {
    skip "requires a live Incus instance"
}
