#!/usr/bin/env bats
# mask_compare #1, ROS layer, cycle 5: the node runs under the pipeline
# scheduler through pipeline_scheduler_step (pipeline_scheduler
# doc/contract.md 5.1):
#   - StepNode::new reads scheduler.step, scheduler.node,
#     scheduler.wiring.enabled and scheduler.input_buffer (all mandatory,
#     no default in code); a missing one, scheduler.input_buffer < 1 or a
#     relative scheduler.node fails start-up with a non-zero exit code and
#     a log naming the parameter;
#   - the node subscribes <scheduler.node>/step_command and
#     <scheduler.node>/wiring and publishes <scheduler.node>/step_status;
#   - its data ports go through the package (paired inputs target and
#     reference, output result), so the data topics stay as in 06.
# The ONCE / CONTINUOUS behaviour end to end is cycle 6; the log paths are
# 09_logging. Node helpers: node_helper.bash.

SCHED_PARAMS=(scheduler.step scheduler.node scheduler.wiring.enabled scheduler.input_buffer)

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  # 07 uses 171..186; this file stays below 09's 201.
  node_setup 186
}

teardown() {
  node_teardown
}

# param_drop <in> <out> <dotted.name>: copy a param file without one
# parameter; parent maps left empty are removed too (rcl's YAML parser
# rejects an empty map).
param_drop() {
  python3 -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
root = d["/**"]["ros__parameters"]
*path, last = sys.argv[3].split(".")
chain = [root]
for k in path:
    chain.append(chain[-1][k])
del chain[-1][last]
for parent, k in reversed(list(zip(chain, path))):
    if parent[k]:
        break
    del parent[k]
yaml.safe_dump(d, open(sys.argv[2], "w"))
' "$@"
}

# start_fails <ros args...>: `ros2 run` the node in /t under a timeout; the
# node must exit by itself with a non-zero code (bats `run`: status, output).
start_fails() {
  require_build || return 1
  run timeout --signal=INT --kill-after=5 30 ros2 run "${PKG}" "${EXE}" --ros-args -r __ns:=/t "$@"
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -ne 0 ] || { echo "node started (exit 0)"; return 1; }
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] ||
    { echo "node did not exit by itself (timeout: exit ${status})"; return 1; }
}

# --- start-up ----------------------------------------------------------------------

@test "a param file without a scheduler.* parameter: node fails naming it" {
  require_build
  local params p f n=0
  params="$(repo_params)"
  for p in "${SCHED_PARAMS[@]}"; do
    n=$((n + 1))
    # Neutral file name: the log must name the parameter, not the file.
    f="${BATS_TEST_TMPDIR}/case_${n}.param.yaml"
    param_drop "${params}" "${f}" "${p}"
    echo "--- without ${p}"
    start_fails --params-file "${f}" || return 1
    grep -qF "${p}" <<<"${output}" || { echo "log does not name ${p}"; return 1; }
  done
}

@test "scheduler.input_buffer 0 at start: node fails naming scheduler.input_buffer" {
  start_fails --params-file "$(repo_params)" -p scheduler.input_buffer:=0
  grep -qF scheduler.input_buffer <<<"${output}" || { echo "log does not name scheduler.input_buffer"; false; }
}

@test "a relative scheduler.node at start: node fails naming scheduler.node" {
  start_fails --params-file "$(repo_params)" -p scheduler.node:=pipeline_scheduler
  grep -qF scheduler.node <<<"${output}" || { echo "log does not name scheduler.node"; false; }
}

# --- scheduler endpoints ---------------------------------------------------------

@test "the node subscribes /pipeline_scheduler/step_command and /wiring and publishes /step_status" {
  start_run --params-file "$(repo_params)"
  wait_for_endpoints
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [[ -n "${SCHED_PUBS}" && "$(grep -c . <<<"${SCHED_SUBS}")" -ge 2 ]] && break
    sleep 1
    wait_for_endpoints
  done
  echo "scheduler subscriptions: [${SCHED_SUBS//$'\n'/ }] publications: [${SCHED_PUBS}]"
  [ "${SCHED_SUBS}" = "$(printf '%s\n' /pipeline_scheduler/step_command /pipeline_scheduler/wiring)" ]
  [ "${SCHED_PUBS}" = /pipeline_scheduler/step_status ]
}

@test "scheduler endpoint types: StepCommand, Wiring, StepStatus" {
  start_run --params-file "$(repo_params)"
  wait_for_endpoints
  local t
  t="$(topic_type Subscribers /pipeline_scheduler/step_command "${INFO}")"
  echo "step_command: [${t}]"
  [ "${t}" = pipeline_scheduler_msgs/msg/StepCommand ]
  t="$(topic_type Subscribers /pipeline_scheduler/wiring "${INFO}")"
  echo "wiring: [${t}]"
  [ "${t}" = pipeline_scheduler_msgs/msg/Wiring ]
  t="$(topic_type Publishers /pipeline_scheduler/step_status "${INFO}")"
  echo "step_status: [${t}]"
  [ "${t}" = pipeline_scheduler_msgs/msg/StepStatus ]
}

@test "-p scheduler.node:=/x/sched moves the scheduler endpoints under /x/sched" {
  SCHED=/x/sched
  start_run --params-file "$(repo_params)" -p scheduler.node:=/x/sched
  wait_for_endpoints
  echo "scheduler subscriptions: [${SCHED_SUBS//$'\n'/ }] publications: [${SCHED_PUBS}]"
  [ "${SCHED_SUBS}" = "$(printf '%s\n' /x/sched/step_command /x/sched/wiring)" ]
  [ "${SCHED_PUBS}" = /x/sched/step_status ]
  # Nothing left under the default scheduler name.
  [ -z "$(all_topics Subscribers "${INFO}" | grep '^/pipeline_scheduler/' || true)" ]
}

@test "the data ports are unchanged by the integration: target, reference in, result out" {
  start_run --params-file "$(repo_params)"
  wait_for_endpoints
  echo "data subscriptions: [${SUBS//$'\n'/ }] publications: [${PUBS}]"
  [ "${SUBS}" = "$(printf '%s\n' "${REFERENCE_TOPIC}" "${TARGET_TOPIC}" | sort)" ]
  [ "${PUBS}" = "${OUT_TOPIC}" ]
}
