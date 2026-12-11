#!/usr/bin/env bats

setup() {
  load test_helper
}

core_deps() {
  yq -p toml -oy '.dependencies // {} | keys | .[]' "${RS_SRC}/core/Cargo.toml"
}

@test "mask_compare_core does not depend on rclrs" {
  local deps
  deps="$(core_deps)"
  echo "core dependencies: [${deps}]"
  [ -z "$(grep -x rclrs <<<"${deps}" || true)" ]
}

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
  [ -f "${RS_SRC}/ros/src/main.rs" ] || { echo "missing ros/src/main.rs"; false; }
  local hits
  hits="$(main_eprintlns)"
  echo "eprintln! lines (line, inside main): ${hits}"
  [ -z "$(awk '$2 == 0' <<<"${hits}")" ]
}

@test "ros/src/main.rs: at most one eprintln! in main() (startup failure)" {
  [ -f "${RS_SRC}/ros/src/main.rs" ] || { echo "missing ros/src/main.rs"; false; }
  local hits
  hits="$(main_eprintlns)"
  echo "eprintln! lines (line, inside main): ${hits}"
  [ "$(awk '$2 == 1' <<<"${hits}" | wc -l)" -le 1 ]
}
