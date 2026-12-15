#!/usr/bin/env bats

setup() {
  load mask_compare_helper
  rt_setup
}

teardown() {
  rt_teardown
}

@test "runtime: the ROS package is installed with mask_compare, node_ready, its launch file and param file" {
  local share
  share="$(rt_share)" || { echo "${share}"; return 1; }
  run timeout --kill-after=5 60 ros2 pkg executables "${PKG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -qx "${PKG} mask_compare" <<<"${output}"
  grep -qx "${PKG} node_ready" <<<"${output}"
  [ -f "${share}/launch/mask_compare.launch.xml" ] || { echo "missing ${share}/launch/mask_compare.launch.xml"; return 1; }
  [ -f "${share}/config/mask_compare.param.yaml" ] || { echo "missing ${share}/config/mask_compare.param.yaml"; return 1; }
}

@test "runtime: ros2 run starts mask_compare directly and it becomes ready" {
  local share
  share="$(rt_share)" || { echo "${share}"; return 1; }
  ! rt_ready "${RT_RUN_NODE}" || { echo "${RT_RUN_NODE} is ready before it was started"; return 1; }
  start_node ros2 run "${PKG}" mask_compare --ros-args -r __ns:=/t --params-file "${share}/config/mask_compare.param.yaml"
  rt_wait_ready "${RT_RUN_NODE}"
}

@test "runtime: ros2 launch starts mask_compare from the installed launch file and it becomes ready" {
  rt_share >/dev/null || { rt_share; return 1; }
  ! rt_ready "${RT_LAUNCH_NODE}" || { echo "${RT_LAUNCH_NODE} is ready before it was launched"; return 1; }
  start_node ros2 launch "${PKG}" mask_compare.launch.xml
  rt_wait_ready "${RT_LAUNCH_NODE}"
}
