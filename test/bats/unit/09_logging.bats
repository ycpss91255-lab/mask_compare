#!/usr/bin/env bats

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 200
}

teardown() {
  stop_rosout
  node_teardown
}

warns_with() {
  local recs w
  recs="$(rosout_records "${ROS_WARN}" | awk -v l="${ROS_WARN}" '$1 == l')"
  for w in "$@"; do
    recs="$(grep -F -- "${w}" <<<"${recs}" || true)"
  done
  [[ -z "${recs}" ]] || echo "${recs}"
}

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
