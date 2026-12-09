#!/usr/bin/env bats
# Issue #1, second slice, step 4: the health check command node_ready is a
# bin target of the ros crate (mask_compare_ros). Test-tools image, repo mounted
# read-only. Behaviour: test/bats/unit/10_ready.bats.

setup() {
  load test_helper
}

@test "ros/Cargo.toml declares the bin target node_ready" {
  local bins
  bins="$(yq -p toml -oy '(.bin // []) | .[] | .name' "${RS_SRC}/ros/Cargo.toml")"
  echo "bin targets: [${bins}]"
  grep -qx node_ready <<<"${bins}"
}
