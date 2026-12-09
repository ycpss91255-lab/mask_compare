#!/usr/bin/env bats
# Log forwarding of the node mask_compare (doc/node-spec.md, "log" and
# "錯誤處理"); mask_compare #1, ROS layer, cycle 5.
#
# mask_compare_ros::logging forwards `log` records to the node's ROS
# logger, so they reach /rosout; the forwarder throttles per call site (at
# most one record per site per second). The node warns (it does not fail):
#   - in CONTINUOUS mode, when the same port gets the same request_id again
#     (the newer input replaces the older; the warning names the port and
#     the request_id);
#   - when an instance is skipped because its mask is invalid (the warning
#     names the side, the instance_id and the reason); the other instances
#     are still compared and published.
# A normal request logs no warning.
#
# Each test records /rosout (rcl_interfaces/msg/Log) with
# `ros2 topic echo --no-daemon` from before the node starts, under a
# timeout, then plays a scenario with test/fixtures/mc_tools.py (a fake
# scheduler: StepCommand CONTINUOUS, then SegmentationResults). Node and
# scenario helpers: node_helper.bash.

# rcl_interfaces/msg/Log level of WARN.
ROS_WARN=30

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 200
  ROSOUT_LOG="${BATS_TEST_TMPDIR}/rosout.yaml"
  ROSOUT_PID=""
}

teardown() {
  stop_rosout
  node_teardown
}

# start_rosout: record /rosout in the background (unbuffered, so the file
# is up to date while the recorder runs).
start_rosout() {
  PYTHONUNBUFFERED=1 timeout --signal=INT --kill-after=5 120 \
    ros2 topic echo --no-daemon /rosout rcl_interfaces/msg/Log \
    >"${ROSOUT_LOG}" 2>&1 3>&- &
  ROSOUT_PID=$!
  sleep 2
}

stop_rosout() {
  [[ -n "${ROSOUT_PID}" ]] || return 0
  kill -INT -- "-${ROSOUT_PID}" 2>/dev/null || kill -INT "${ROSOUT_PID}" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "${ROSOUT_PID}" 2>/dev/null || break
    sleep 0.5
  done
  kill -KILL -- "-${ROSOUT_PID}" 2>/dev/null || true
  ROSOUT_PID=""
}

# rosout_records <min level>: the recorded /rosout messages from a logger
# whose name contains mask_compare with level >= <min level>, one per line
# as "<level> <name> <msg>".
rosout_records() {
  python3 -c '
import sys, yaml
min_level = int(sys.argv[2])
for doc in open(sys.argv[1]).read().split("\n---"):
    try:
        m = yaml.safe_load(doc)
    except yaml.YAMLError:
        continue  # a record cut short by stopping the recorder
    if not isinstance(m, dict) or "level" not in m:
        continue
    if "mask_compare" in str(m.get("name", "")) and int(m["level"]) >= min_level:
        print(m["level"], m.get("name"), str(m.get("msg")).replace("\n", " "))
' "${ROSOUT_LOG}" "$1"
}

# warns_with <word>...: the WARN records containing every word, one per line.
warns_with() {
  local recs w
  recs="$(rosout_records "${ROS_WARN}" | awk -v l="${ROS_WARN}" '$1 == l')"
  for w in "$@"; do
    recs="$(grep -F -- "${w}" <<<"${recs}" || true)"
  done
  [[ -z "${recs}" ]] || echo "${recs}"
}

# wait_warn <word>...: poll the recording (~20 s) for such a WARN record.
wait_warn() {
  for _ in $(seq 1 20); do
    [[ -n "$(warns_with "$@")" ]] && return 0
    sleep 1
  done
  echo "no WARN record from mask_compare containing: $*; records >= WARN:"
  rosout_records "${ROS_WARN}"
  echo "all mask_compare records:"
  rosout_records 0
  return 1
}

# start_continuous_node: the node with the repo params, recording /rosout.
start_continuous_node() {
  start_rosout
  start_run --params-file "$(repo_params)"
  wait_for_endpoints
}

@test "CONTINUOUS: the same port and request_id again: WARN naming target and the request_id; the newer input is used" {
  start_continuous_node
  scenario "[$(cmd CONTINUOUS run1),
    $(send target rq7 "$(dot 1 0 0)"),
    $(send target rq7 "$(dot 2 1 1)"),
    $(send reference rq7 "$(dot 7 3 0)"),
    {\"wait_results\": {\"count\": 1, \"within\": 10}}]"
  echo "${SCENARIO}"
  [ "$(q 'r["results"][0]["pairs"] if r["results"] else None')" = "[[2, 7]]" ] ||
    { echo "want one result comparing the newer target input (instance 2) with 7"; false; }
  [ "$(q 'len(r["results"])')" = 1 ]
  wait_warn target rq7
}

@test "CONTINUOUS: the same request_id again on the reference port: WARN naming reference" {
  start_continuous_node
  scenario "[$(cmd CONTINUOUS run1),
    $(send reference rq8 "$(dot 7 3 0)"),
    $(send reference rq8 "$(dot 8 3 3)"),
    $(send target rq8 "$(dot 1 0 0)"),
    {\"wait_results\": {\"count\": 1, \"within\": 10}}]"
  echo "${SCENARIO}"
  [ "$(q 'r["results"][0]["pairs"] if r["results"] else None')" = "[[1, 8]]" ]
  wait_warn reference rq8
}

@test "an invalid instance mask: one output without it, and a WARN naming target, the instance_id and rgb8" {
  start_continuous_node
  scenario "[$(cmd CONTINUOUS run1),
    $(send target rq9 "$(dot 1 0 0)" "$(rgb8_instance 345)"),
    $(send reference rq9 "$(dot 7 3 0)"),
    {\"wait_results\": {\"count\": 1, \"within\": 10}}]"
  echo "${SCENARIO}"
  [ "$(q 'r["results"][0]["pairs"] if r["results"] else None')" = "[[1, 7]]" ] ||
    { echo "want one result comparing only the valid instance 1"; false; }
  wait_warn target 345 rgb8
}

@test "a normal request: an output and no WARN (or worse) from mask_compare (control: a replacement does warn)" {
  start_continuous_node
  scenario "[$(cmd CONTINUOUS run1),
    $(send target ok1 "$(dot 1 0 0)"),
    $(send reference ok1 "$(dot 7 3 0)"),
    {\"wait_results\": {\"count\": 1, \"within\": 10}}]" 3.0
  echo "${SCENARIO}"
  [ "$(q 'len(r["results"])')" = 1 ] || { echo "no output for a normal request"; false; }
  local recs
  recs="$(rosout_records "${ROS_WARN}")"
  echo "records >= WARN after a normal request: [${recs}]"
  [ -z "${recs}" ] || { echo "warning for a normal request"; false; }
  # Control: the recording works, so the silence above is real.
  scenario "[$(send target ok2 "$(dot 1 0 0)"), $(send target ok2 "$(dot 2 0 0)")]"
  wait_warn target ok2 ||
    { echo "control failed: no WARN for a replacement either (recorder or forwarding broken)"; false; }
}

@test "throttle: 5 replacements within 1 s give one WARN; one more after > 1 s gives a second" {
  start_continuous_node
  local steps i n
  steps="$(cmd CONTINUOUS run1), $(send target th1 "$(dot 1 0 0)")"
  for i in 1 2 3 4 5; do
    steps+=", $(send target th1 "$(dot 1 0 0)")"
  done
  scenario "[${steps}]" 1.0
  sleep 1
  n="$(warns_with target th1 | grep -c . || true)"
  echo "after 5 replacements in ~0.3 s: ${n} WARN record(s)"
  [ "${n}" -eq 1 ] || { rosout_records "${ROS_WARN}"; false; }
  # More than a second after the first warning (the node stays in
  # CONTINUOUS mode; the new driver only sends data).
  sleep 1
  scenario "[$(send target th1 "$(dot 1 0 0)")]" 1.0
  for _ in $(seq 1 10); do
    [ "$(warns_with target th1 | grep -c . || true)" -ge 2 ] && break
    sleep 0.5
  done
  n="$(warns_with target th1 | grep -c . || true)"
  echo "after one more replacement > 1 s later: ${n} WARN record(s)"
  [ "${n}" -eq 2 ] || { rosout_records "${ROS_WARN}"; false; }
}
