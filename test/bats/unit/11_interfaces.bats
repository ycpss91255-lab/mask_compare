#!/usr/bin/env bats
# Interface packages in the image (same direction as ros_node-rs#9).
# interfaces.repos at the repo root pins each interface package to a tag;
# the image vcs-imports and colcon-builds them into /opt/interfaces/install,
# and the test helper sources that tree after ROS. mask_compare needs
# vision_interfaces v0.1.0 (SegmentationResult in, MaskComparisonArray out):
# its message definitions, its generated Rust crate (through ros-env, the
# same way the repo's `cargo test --workspace` sees it, offline) and its
# Python module (rclpy test fixtures).

IFACE_PREFIX=/opt/interfaces/install
IFACE_PKG=vision_interfaces
IFACE_TAG=v0.1.0

setup() {
  load test_helper
}

# Prints "<type> <url> <version>" of entry <name> in interfaces.repos.
repos_entry() {
  python3 -c '
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1])) or {}
e = (doc.get("repositories") or {}).get(sys.argv[2])
if not e:
    sys.exit("no entry %s in %s" % (sys.argv[2], sys.argv[1]))
print(e.get("type"), e.get("url"), e.get("version"))
' "${RS_SRC}/interfaces.repos" "$1"
}

@test "interfaces.repos pins vision_interfaces (git) to tag v0.1.0" {
  run repos_entry "${IFACE_PKG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  read -r type url version <<<"${output}"
  [ "${type}" = git ]
  [[ "${url}" == *"/vision_interfaces"* || "${url}" == *"/vision_interfaces.git" ]]
  [ "${version}" = "${IFACE_TAG}" ]
}

@test "the image has the interfaces install tree at /opt/interfaces/install" {
  [ -f "${IFACE_PREFIX}/setup.bash" ]
}

@test "the test environment finds vision_interfaces under /opt/interfaces/install" {
  run ros2 pkg prefix "${IFACE_PKG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == "${IFACE_PREFIX}"* ]]
}

@test "the installed vision_interfaces is version 0.1.0 (the pinned tag)" {
  local xml="${IFACE_PREFIX}/${IFACE_PKG}/share/${IFACE_PKG}/package.xml"
  [ -f "${xml}" ] || { echo "no ${xml}"; false; }
  run python3 -c 'import sys, xml.etree.ElementTree as E; print(E.parse(sys.argv[1]).getroot().findtext("version"))' "${xml}"
  echo "version=${output}"
  [ "${output}" = "${IFACE_TAG#v}" ]
}

@test "ros2 interface show vision_interfaces/msg/MaskComparisonArray succeeds" {
  run timeout --signal=INT --kill-after=5 60 \
    ros2 interface show "${IFACE_PKG}/msg/MaskComparisonArray"
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -q 'comparisons' <<<"${output}"
}

@test "Rust bindings of vision_interfaces were generated (share/vision_interfaces/rust)" {
  local crate="${IFACE_PREFIX}/${IFACE_PKG}/share/${IFACE_PKG}/rust"
  [ -f "${crate}/Cargo.toml" ] || { ls -R "${IFACE_PREFIX}" 2>&1 | head -40; false; }
  grep -rq 'MaskComparisonArray' "${crate}/src"
}

@test "cargo test --workspace (offline) of a crate using ros_env::vision_interfaces passes" {
  local probe="${RS_WS}/vision_interfaces_probe"
  rm -rf "${probe}"
  mkdir -p "${RS_WS}"
  cp -a "${RS_FIXTURES}/vision_interfaces_probe" "${probe}"
  run env CARGO_TARGET_DIR="${RS_WS}/vision_interfaces_probe_target" CARGO_NET_OFFLINE=true \
    cargo test --workspace --offline --manifest-path "${probe}/Cargo.toml"
  echo "${output}" | tail -n 40
  [ "${status}" -eq 0 ]
  grep -q 'vision_interfaces_messages_are_usable ... ok' <<<"${output}"
}

@test "Python: vision_interfaces.msg imports (SegmentationResult, MaskComparisonArray)" {
  run python3 -c 'from vision_interfaces.msg import SegmentationResult, MaskComparisonArray; print(MaskComparisonArray().comparisons)'
  echo "${output}"
  [ "${status}" -eq 0 ]
}
