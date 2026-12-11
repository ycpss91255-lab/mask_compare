#!/usr/bin/env bats

setup() {
  load test_helper
}

@test "ros/Cargo.toml declares the bin target node_ready" {
  local bins
  bins="$(yq -p toml -oy '(.bin // []) | .[] | .name' "${RS_SRC}/ros/Cargo.toml")"
  echo "bin targets: [${bins}]"
  grep -qx node_ready <<<"${bins}"
}
