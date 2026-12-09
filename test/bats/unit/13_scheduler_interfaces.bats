#!/usr/bin/env bats
# Scheduler integration packages (pipeline_scheduler v0.1.1), mask_compare #1
# ROS layer:
#   - pipeline_scheduler_msgs (StepCommand, StepStatus, Wiring, ...): pinned
#     in interfaces.repos and built into /opt/interfaces/install like the
#     other interface packages (11_interfaces.bats), with Rust and Python
#     bindings (rclpy test tools send StepCommand). Only that package of
#     the pipeline_scheduler repo is built, not the scheduler itself.
#   - pipeline_scheduler_step (StepNode, the integration crate): a git
#     dependency of the ros crate, pinned to the same tag; the image
#     pre-fetches it, so it builds offline (CARGO_NET_OFFLINE) against the
#     installed pipeline_scheduler_msgs.

IFACE_PREFIX=/opt/interfaces/install
SCHED_REPO=pipeline_scheduler
SCHED_MSGS=pipeline_scheduler_msgs
SCHED_STEP=pipeline_scheduler_step
SCHED_URL=https://github.com/ycpss91255-lab/pipeline_scheduler
SCHED_TAG=v0.1.1
# Commit of tag v0.1.1 in the pipeline_scheduler repo, from a local clone:
#   git rev-parse 'v0.1.1^{commit}'
SCHED_SHA=bf204e5fc8f4dee7812587b9a2069679ab2cc7f4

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

# --- pipeline_scheduler_msgs ---------------------------------------------------

@test "interfaces.repos pins pipeline_scheduler (git) to tag v0.1.1" {
  run repos_entry "${SCHED_REPO}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  read -r type url version <<<"${output}"
  [ "${type}" = git ]
  [ "${url%.git}" = "${SCHED_URL}" ]
  [ "${version}" = "${SCHED_TAG}" ]
}

@test "ros2 interface show pipeline_scheduler_msgs/msg/StepCommand succeeds" {
  run timeout --signal=INT --kill-after=5 60 \
    ros2 interface show "${SCHED_MSGS}/msg/StepCommand"
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}

@test "pipeline_scheduler_msgs is installed under /opt/interfaces/install" {
  run ros2 pkg prefix "${SCHED_MSGS}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == "${IFACE_PREFIX}"* ]]
}

@test "only pipeline_scheduler_msgs of the pipeline_scheduler repo is built (not the scheduler)" {
  local pkgs
  pkgs="$(cd "${IFACE_PREFIX}" && find . -mindepth 1 -maxdepth 1 -type d -name 'pipeline_scheduler*' -printf '%f\n' | sort)"
  echo "installed: [${pkgs}]"
  [ "${pkgs}" = "${SCHED_MSGS}" ]
  run ros2 pkg prefix "${SCHED_REPO}"
  echo "ros2 pkg prefix ${SCHED_REPO}: exit=${status} ${output}"
  [ "${status}" -ne 0 ]
}

@test "Rust bindings of pipeline_scheduler_msgs were generated (share/pipeline_scheduler_msgs/rust)" {
  local crate="${IFACE_PREFIX}/${SCHED_MSGS}/share/${SCHED_MSGS}/rust"
  [ -f "${crate}/Cargo.toml" ] || { ls "${IFACE_PREFIX}" 2>&1; false; }
  grep -rq 'StepCommand' "${crate}/src"
}

@test "Python: pipeline_scheduler_msgs.msg imports (StepCommand, StepStatus)" {
  # rclpy test tools publish StepCommand and read StepStatus.
  run python3 -c 'from pipeline_scheduler_msgs.msg import StepCommand, StepStatus; print(StepCommand(), StepStatus())'
  echo "${output}"
  [ "${status}" -eq 0 ]
}

# --- pipeline_scheduler_step ---------------------------------------------------

@test "mask_compare_ros depends on pipeline_scheduler_step from git, tag v0.1.1" {
  local meta
  meta="$(rs_cargo_metadata)" || { echo "cargo metadata failed"; false; }
  python3 -c '
import json, sys
meta = json.load(sys.stdin)
want_url, want_tag = sys.argv[1], sys.argv[2]
ros = [p for p in meta["packages"] if p["name"] == "mask_compare_ros"]
if not ros:
    sys.exit("no package mask_compare_ros")
deps = [d for d in ros[0]["dependencies"] if d["name"] == "pipeline_scheduler_step"]
if not deps:
    sys.exit("mask_compare_ros has no dependency pipeline_scheduler_step")
src = deps[0].get("source") or ""
print("source:", src)
if not src.startswith("git+" + want_url) or ("tag=" + want_tag) not in src:
    sys.exit("want git+%s?tag=%s" % (want_url, want_tag))
' "${SCHED_URL}" "${SCHED_TAG}" <<<"${meta}"
}

@test "Cargo.lock pins pipeline_scheduler_step to the commit of tag v0.1.1" {
  local src
  # The source line of the [[package]] entry named pipeline_scheduler_step.
  src="$(awk '
    /^\[\[package\]\]/ { in_pkg = 0 }
    $0 == "name = \"pipeline_scheduler_step\"" { in_pkg = 1 }
    in_pkg && /^source = / { sub(/^source = "/, ""); sub(/"$/, ""); print }
  ' "${RS_SRC}/Cargo.lock")"
  echo "source: [${src}]"
  [ "${src}" = "git+${SCHED_URL}?tag=${SCHED_TAG}#${SCHED_SHA}" ]
}

@test "pipeline_scheduler_step builds offline from the image's pre-fetched sources (--locked)" {
  local src
  src="$(rs_stage_src)"
  run env CARGO_TARGET_DIR="${RS_WS}/sched_step_target" CARGO_NET_OFFLINE=true \
    cargo build --offline --locked -p "${SCHED_STEP}" --manifest-path "${src}/Cargo.toml"
  echo "${output}" | tail -n 40
  [ "${status}" -eq 0 ]
}
