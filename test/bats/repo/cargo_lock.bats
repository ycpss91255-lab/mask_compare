#!/usr/bin/env bats

setup() {
  load test_helper
}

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
