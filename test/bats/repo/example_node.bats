#!/usr/bin/env bats
# Repo-level checks of the ROS package and its code (test-tools image,
# repo mounted read-only): no parameter default written in code, and the
# ROS package node_ros built with ament_cargo.

setup() {
  load test_helper
}

@test "param_no_default lint: ros/ and core/ are clean" {
  cd "${RS_SRC}" || return 1
  run sh script/lint/param_no_default.sh ros core
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "ros/package.xml declares ROS package node_ros, build type ament_cargo" {
  local px="${RS_SRC}/ros/package.xml" name build_type
  [ -f "${px}" ] || { echo "missing ros/package.xml"; false; }
  name="$(yq -p xml -oy '.package.name' "${px}")"
  build_type="$(yq -p xml -oy '.package.export.build_type' "${px}")"
  echo "name=[${name}] build_type=[${build_type}]"
  [ "${name}" = node_ros ]
  [ "${build_type}" = ament_cargo ]
}
