#!/usr/bin/env bats
# Issue #1, second slice, step 3: repo-level checks of the log forwarding
# (doc/node-spec.md, "log" and "錯誤處理"). Test-tools image, repo mounted
# read-only. The end-to-end check is test/bats/unit/09_logging.bats.

setup() {
  load test_helper
}

# Dependency names of core/Cargo.toml's [dependencies], one per line.
core_deps() {
  yq -p toml -oy '.dependencies // {} | keys | .[]' "${RS_SRC}/core/Cargo.toml"
}

# The template's "core depends on the log crate" check does not apply:
# mask_compare_core does not log, its failures are reported by the ROS layer.

@test "mask_compare_core does not depend on rclrs" {
  local deps
  deps="$(core_deps)"
  echo "core dependencies: [${deps}]"
  [ -z "$(grep -x rclrs <<<"${deps}" || true)" ]
}

# eprintln! is only allowed inside fn main() of ros/src/main.rs (startup
# failure, before the ROS logger may be usable), at most once. Prints each
# eprintln! as "<line> <in main: 0|1>"; // comments are ignored.
main_eprintlns() {
  awk '
    { code = $0; sub(/\/\/.*/, "", code) }
    !inmain && code ~ /(^|[^A-Za-z0-9_])fn[ \t]+main[ \t]*\(/ { inmain = 1; depth = 0; seen = 0 }
    {
      if (code ~ /eprintln!/) print FNR, inmain
      if (inmain) {
        n = gsub(/\{/, "{", code); m = gsub(/\}/, "}", code)
        depth += n - m
        if (n > 0) seen = 1
        if (seen && depth <= 0) inmain = 0
      }
    }
  ' "${RS_SRC}/ros/src/main.rs"
}

@test "ros/src/main.rs: no eprintln! outside main() (runtime errors go to ROS logging)" {
  skip "paused in mask_compare #1 step 0: the example node ros_node was removed; cycle 1 retargets this check to the mask_compare node"
  local hits
  hits="$(main_eprintlns)"
  echo "eprintln! lines (line, inside main): ${hits}"
  [ -z "$(awk '$2 == 0' <<<"${hits}")" ]
}

@test "ros/src/main.rs: at most one eprintln! in main() (startup failure)" {
  skip "paused in mask_compare #1 step 0: the example node ros_node was removed; cycle 1 retargets this check to the mask_compare node"
  local hits
  hits="$(main_eprintlns)"
  echo "eprintln! lines (line, inside main): ${hits}"
  [ "$(awk '$2 == 1' <<<"${hits}" | wc -l)" -le 1 ]
}
