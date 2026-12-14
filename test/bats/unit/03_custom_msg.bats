#!/usr/bin/env bats

setup_file() {
  load test_helper
  rs_fixture_build_once
}

setup() {
  load test_helper
  rs_fixture_build_once
}

@test "rosidl_generator_rs is installed in the image" {
  run timeout --kill-after=5 60 ros2 pkg prefix rosidl_generator_rs
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "colcon lists the consumer as an ament_cargo package" {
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
