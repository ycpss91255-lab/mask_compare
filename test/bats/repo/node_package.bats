#!/usr/bin/env bats
# Repo-level checks of the ROS package and its code (test-tools image,
# repo mounted read-only): no parameter default written in code, the ROS
# package / ros crate mask_compare_ros (ament_cargo) with the executable
# mask_compare, and what cargo ament-build installs to share/ (the end to
# end install check is test/bats/unit/06_mask_compare_node.bats).

setup() {
  load test_helper
  ROS_TOML="${RS_SRC}/ros/Cargo.toml"
}

@test "param_no_default lint: ros/ and core/ are clean" {
  cd "${RS_SRC}" || return 1
  run sh script/lint/param_no_default.sh ros core
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "ros/package.xml declares ROS package mask_compare_ros, build type ament_cargo" {
  local px="${RS_SRC}/ros/package.xml" name build_type
  [ -f "${px}" ] || { echo "missing ros/package.xml"; false; }
  name="$(yq -p xml -oy '.package.name' "${px}")"
  build_type="$(yq -p xml -oy '.package.export.build_type' "${px}")"
  echo "name=[${name}] build_type=[${build_type}]"
  [ "${name}" = mask_compare_ros ]
  [ "${build_type}" = ament_cargo ]
}

@test "ros/Cargo.toml: package mask_compare_ros, same name as the ROS package" {
  local name
  name="$(yq -p toml -oy '.package.name' "${ROS_TOML}")"
  echo "package.name=[${name}]"
  [ "${name}" = mask_compare_ros ]
}

@test "core/Cargo.toml: package mask_compare_core" {
  local name
  name="$(yq -p toml -oy '.package.name' "${RS_SRC}/core/Cargo.toml")"
  echo "package.name=[${name}]"
  [ "${name}" = mask_compare_core ]
}

@test "ros/Cargo.toml declares the bin target mask_compare at src/main.rs" {
  local path
  path="$(yq -p toml -oy '(.bin // []) | .[] | select(.name == "mask_compare") | .path' "${ROS_TOML}")"
  echo "mask_compare path=[${path}]"
  [ "${path}" = src/main.rs ]
  [ -f "${RS_SRC}/ros/src/main.rs" ] || { echo "missing ros/src/main.rs"; false; }
}

@test "install_to_share is share/config, ../schema, ../launch and each exists" {
  local got d
  got="$(yq -p toml -oy '.package.metadata.ros.install_to_share // [] | .[]' "${ROS_TOML}")"
  echo "install_to_share: [${got}]"
  [ "${got}" = "$(printf '%s\n' share/config ../schema ../launch)" ]
  for d in share/config ../schema ../launch; do
    [ -d "${RS_SRC}/ros/${d}" ] || { echo "missing directory ros/${d}"; return 1; }
  done
}

@test "ros/share/config: one symlink per top-level config/*.param.yaml, nothing else" {
  local want got f
  want="$(cd "${RS_SRC}/config" && find . -maxdepth 1 -type f -name '*.param.yaml' | sort)"
  echo "top-level param files: [${want}]"
  [ -n "${want}" ] || { echo "no config/*.param.yaml"; false; }
  got="$(cd "${RS_SRC}/ros/share/config" && find . -mindepth 1 | sort)"
  echo "ros/share/config: [${got}]"
  [ "${got}" = "${want}" ]
  for f in ${want}; do
    f="${f#./}"
    [ -L "${RS_SRC}/ros/share/config/${f}" ] || { echo "not a symlink: ros/share/config/${f}"; return 1; }
    [ "$(readlink "${RS_SRC}/ros/share/config/${f}")" = "../../../config/${f}" ] ||
      { echo "ros/share/config/${f} -> $(readlink "${RS_SRC}/ros/share/config/${f}"), want ../../../config/${f}"; return 1; }
  done
}

@test "the node's files are named after mask_compare: config, schema, launch" {
  local f
  for f in config/mask_compare.param.yaml schema/mask_compare.schema.json launch/mask_compare.launch.xml; do
    [ -f "${RS_SRC}/${f}" ] || { echo "missing ${f}"; return 1; }
  done
}
