#!/usr/bin/env bats
# Issue #1 scope added by the system coordinator: the image generates
# Rust bindings (rosidl_generator_rs) for a custom interface package, and
# a Rust crate can use them. Downstream interface repos (vision_interfaces)
# rely on this: building their package in this image must yield a crate.
#
# Fixtures: test/fixtures/rs_fixture_msgs (ament_cmake, one .msg) and
# test/fixtures/rs_fixture_consumer (ament_cargo, uses Ping via ros-env).

setup_file() {
  load test_helper
  rs_fixture_build_once
}

setup() {
  load test_helper
  rs_fixture_build_once
}

@test "rosidl_generator_rs is installed in the image" {
  run ros2 pkg prefix rosidl_generator_rs
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "colcon lists the consumer as an ament_cargo package" {
  # colcon writes a log dir: keep it in the scratch ws, not the ro mount.
  run env COLCON_LOG_PATH="${RS_WS}/colcon_list_log" \
    colcon list --base-paths "${RS_FIXTURES}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -E '^rs_fixture_consumer[[:space:]].*\(ament_cargo\)' <<<"${output}"
}

@test "colcon build of the fixture packages exits 0 and builds both" {
  local log="${RS_WS}/fixtures_ws/build.log"
  run cat "${RS_WS}/fixtures_ws/build.status"
  cat "${log}"
  [ "${output}" = "0" ]
  # colcon exits 0 even when it silently skips a package it has no build
  # task for (ament_cargo without colcon-ros-cargo), so check both ran.
  grep -q 'Finished <<< rs_fixture_msgs' "${log}"
  grep -q 'Finished <<< rs_fixture_consumer' "${log}"
}

@test "Rust bindings were generated for rs_fixture_msgs" {
  local crate="${RS_WS}/fixtures_ws/install/rs_fixture_msgs/share/rs_fixture_msgs/rust"
  ls -R "${crate}" || true
  [ -f "${crate}/Cargo.toml" ]
  [ -f "${crate}/src/lib.rs" ]
  grep -rq 'Ping' "${crate}/src"
}

@test "consumer crate using rs_fixture_msgs::msg::Ping compiled and runs" {
  local bin="${RS_WS}/fixtures_ws/install/rs_fixture_consumer/lib/rs_fixture_consumer/rs_fixture_consumer"
  [ -x "${bin}" ] || { cat "${RS_WS}/fixtures_ws/build.log"; false; }
  run "${bin}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "seq=42 text=pong" ]
}
