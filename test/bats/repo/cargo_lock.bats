#!/usr/bin/env bats
# Cargo.lock does not pin a yanked crate version (test-tools image, repo
# mounted read-only).
#
# Scope: a one-off guard for one known case, serde 1.0.229. It does not
# find other yanked versions (that needs the live crates.io index). The
# lasting fix is the one noted at generate-lockfile in the Dockerfile:
# fixtures resolving with the workspace's Cargo.lock.
#
# serde 1.0.229 was yanked from crates.io: a crate without a lock of its
# own that resolves against the image's index (the test fixtures, offline)
# can no longer select it, and a lock that pins it keeps the image on a
# version crates.io has withdrawn.

setup() {
  load test_helper
}

# lock_versions <crate>: every version of <crate> in Cargo.lock, one per line.
lock_versions() {
  awk -v want="$1" '
    /^\[\[package\]\]/ { name = "" }
    /^name = / { name = $3; gsub(/"/, "", name) }
    /^version = / && name == want { v = $3; gsub(/"/, "", v); print v }
  ' "${RS_SRC}/Cargo.lock"
}

@test "Cargo.lock has serde" {
  run lock_versions serde
  echo "serde: [${output}]"
  [ -n "${output}" ]
}

@test "Cargo.lock does not pin the yanked serde 1.0.229" {
  run lock_versions serde
  echo "serde: [${output}]"
  if grep -qx '1\.0\.229' <<<"${output}"; then
    echo "Cargo.lock pins serde 1.0.229 (yanked)"
    return 1
  fi
}
