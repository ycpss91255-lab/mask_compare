#!/usr/bin/env bats
# Issue #1, second slice, step 3: log forwarding (doc/node-spec.md, "log").
#
# the core logs with the `log` crate; mask_compare_ros::logging forwards the
# records to the node's ROS logger, so they reach /rosout. The example
# node's core warns (message contains "empty") on an empty input and still
# outputs the prefix; a normal input logs no warning. The forwarder
# throttles per call site: at most one record per site per second.
#
# Each test records /rosout (rcl_interfaces/msg/Log) with
# `ros2 topic echo --no-daemon` from before the node starts, under a
# timeout, then inspects the records. Node helpers: node_helper.bash.

# rcl_interfaces/msg/Log level of WARN.
ROS_WARN=30

setup_file() {
  # paused in mask_compare #1: the example node was removed; the mask_compare node logs only once it handles requests (cycle 6 retargets this file).
  return 0
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  skip "paused in mask_compare #1: the example node was removed; the mask_compare node logs only once it handles requests (cycle 6 retargets this file)"
  load test_helper
  load node_helper
  node_setup 200
  ROSOUT_LOG="${BATS_TEST_TMPDIR}/rosout.yaml"
  ROSOUT_PID=""
  OUT_LOG="${BATS_TEST_TMPDIR}/output.yaml"
  OUT_PID=""
}

teardown() {
  # Paused (see setup): setup skipped before loading the helpers.
  declare -F node_teardown >/dev/null || return 0
  stop_rosout
  stop_bg "${OUT_PID}"
  node_teardown
}

# stop_bg <pid>: stop a background job started under timeout (own group).
stop_bg() {
  [[ -n "$1" ]] || return 0
  kill -INT -- "-$1" 2>/dev/null || kill -INT "$1" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "$1" 2>/dev/null || break
    sleep 0.5
  done
  kill -KILL -- "-$1" 2>/dev/null || true
}

# start_output_echo: record every message on the output topic.
start_output_echo() {
  PYTHONUNBUFFERED=1 timeout --signal=INT --kill-after=5 120 \
    ros2 topic echo --no-daemon --field data "${OUT_TOPIC}" std_msgs/msg/String \
    >"${OUT_LOG}" 2>&1 3>&- &
  OUT_PID=$!
}

# Number of messages recorded on the output topic.
output_count() {
  grep -cx -- '---' "${OUT_LOG}" || true
}

# wait_outputs <n>: wait (~15 s) until <n> outputs were recorded.
wait_outputs() {
  for _ in $(seq 1 30); do
    [ "$(output_count)" -ge "$1" ] && return 0
    sleep 0.5
  done
  echo "expected $1 outputs, got $(output_count)"
  dump_node_log
  return 1
}

# send_empty <n>: publish <n> empty strings at 10 Hz on the input, once the
# node's subscription is matched (so none is lost).
send_empty() {
  timeout --signal=INT --kill-after=5 30 ros2 topic pub -w 1 -t "$1" -r 10 \
    "${IN_TOPIC}" std_msgs/msg/String "{data: ''}" >/dev/null 2>&1 3>&-
}

# Number of WARN records from ros_node containing "empty".
warn_empty_count() {
  rosout_records "${ROS_WARN}" | awk -v w="${ROS_WARN}" '$1 == w' | grep -c empty || true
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
# whose name contains ros_node with level >= <min level>, one per line as
# "<level> <name> <msg>".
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
    if "ros_node" in str(m.get("name", "")) and int(m["level"]) >= min_level:
        print(m["level"], m.get("name"), m.get("msg"))
' "${ROSOUT_LOG}" "$1"
}

# wait_for_warn_empty: poll the recording (~20 s) for a WARN record from
# ros_node whose message contains "empty".
wait_for_warn_empty() {
  for _ in $(seq 1 20); do
    rosout_records "${ROS_WARN}" | awk -v w="${ROS_WARN}" '$1 == w' | grep -q empty && return 0
    sleep 1
  done
  return 1
}

@test "empty input: output is still the prefix, and /rosout gets a WARN from ros_node containing 'empty'" {
  local prefix
  prefix="$(prefix_in "${RS_SRC}/config/ros_node.param.yaml")"
  start_rosout
  start_run --params-file "$(repo_params)"
  roundtrip ""
  echo "prefix=[${prefix}] received=[${RECEIVED}]"
  [ "${RECEIVED}" = "${prefix}" ] || { echo "empty input was not prefixed"; false; }
  if ! wait_for_warn_empty; then
    echo "no WARN record from ros_node containing 'empty' on /rosout; records >= WARN:"
    rosout_records "${ROS_WARN}"
    echo "all ros_node records:"
    rosout_records 0
    echo "recorder output (head):"
    head -n 40 "${ROSOUT_LOG}"
    false
  fi
}

@test "normal input: /rosout gets no WARN (or worse) from ros_node (control: empty input does)" {
  start_rosout
  start_run --params-file "$(repo_params)"
  roundtrip hello
  echo "received=[${RECEIVED}]"
  # Leave time for a (wrong) warning to arrive.
  sleep 3
  local recs
  recs="$(rosout_records "${ROS_WARN}")"
  echo "records >= WARN after 'hello': [${recs}]"
  [ -z "${recs}" ] || { echo "warning for a normal input"; false; }
  # Control: the recording works (an empty input does show up), so the
  # silence above is real and not a dead recorder.
  roundtrip ""
  wait_for_warn_empty ||
    { echo "control failed: no WARN 'empty' record either (recorder or forwarding broken)"; false; }
}

@test "throttle: 5 empty inputs within 1 s give one WARN; one more after > 1 s gives a second" {
  start_rosout
  start_output_echo
  start_run --params-file "$(repo_params)"
  wait_for_endpoints
  send_empty 5
  # All five were processed (the node still outputs the prefix each time).
  wait_outputs 5
  sleep 1
  local n
  n="$(warn_empty_count)"
  echo "after 5 empty inputs in ~0.5 s: ${n} WARN 'empty' record(s)"
  [ "${n}" -eq 1 ] || { rosout_records "${ROS_WARN}"; false; }
  # More than a second after the first warning.
  sleep 1
  send_empty 1
  wait_outputs 6
  for _ in $(seq 1 10); do
    [ "$(warn_empty_count)" -ge 2 ] && break
    sleep 0.5
  done
  sleep 1
  n="$(warn_empty_count)"
  echo "after one more empty input > 1 s later: ${n} WARN 'empty' record(s)"
  [ "${n}" -eq 2 ] || { rosout_records "${ROS_WARN}"; false; }
}
