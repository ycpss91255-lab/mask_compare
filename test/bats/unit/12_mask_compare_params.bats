#!/usr/bin/env bats
# mask_compare #1, ROS layer, cycle 2: the node's own parameters (besides
# topics.* and qos.*, covered by 06 and 07) and their schema
# (doc/node-spec.md, "參數": defaults only in config/mask_compare.param.yaml,
# the code only declares them; a missing or invalid value fails start-up
# with a non-zero exit code and a log naming the parameter).
#
#   metrics.centroid, metrics.boundary, metrics.non_overlap  bool, default true
#   pairing        string all_pairs | best_confidence, default all_pairs
#   scheduler.step            string, non-empty, default mask_compare (the
#                             deployment file sets the step name)
#   scheduler.node            absolute node name, default /pipeline_scheduler
#   scheduler.wiring.enabled  bool, default true
#   scheduler.input_buffer    integer >= 1, default 10
#   (the scheduler.* parameters are read by pipeline_scheduler_step's
#   StepNode; pipeline_scheduler doc/contract.md 5.1. Their start-up
#   failures are checked with the scheduler integration, not here.)
#   qos.{input.target,input.reference,output.result}: default reliable,
#     volatile, keep_last, depth 10
#
# All three metrics off is a start-up failure (non-zero exit, log names the
# metrics); any one metric on is a valid configuration.
#
# Node helpers: node_helper.bash. Start-up failures run the node under a
# timeout and require that it exits by itself (not 124/137).

# Parameters the schema requires (this file's share of them).
PARAMS=(metrics.centroid metrics.boundary metrics.non_overlap pairing
  scheduler.step scheduler.node scheduler.wiring.enabled scheduler.input_buffer)
# Parameters whose absence the node itself reports at start-up (here).
NODE_PARAMS=(metrics.centroid metrics.boundary metrics.non_overlap pairing)
METRICS=(metrics.centroid metrics.boundary metrics.non_overlap)
QOS_PORTS=(input.target input.reference output.result)

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 120
  REPO_CONFIG="${RS_SRC}/config/mask_compare.param.yaml"
  SCHEMA="${RS_SRC}/schema/mask_compare.schema.json"
  PS="${RS_SRC}/script/lint/param_schema.sh"
}

teardown() {
  node_teardown
}

# param_get <file> <dotted.name>: the value under /** ros__parameters, as
# JSON (true/false, numbers, quoted strings), so types are checked too.
param_get() {
  python3 -c '
import json, sys, yaml
v = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
for k in sys.argv[2].split("."):
    v = v[k]
print(json.dumps(v))
' "$1" "$2"
}

# param_edit <in> <out> <dotted.name> [<yaml value>]: copy a param file with
# one parameter set to the value, or removed when no value is given. On
# removal, parent maps left empty are removed too (rcl's YAML parser rejects
# an empty map).
param_edit() {
  python3 -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
root = d["/**"]["ros__parameters"]
*path, last = sys.argv[3].split(".")
chain = [root]
for k in path:
    chain.append(chain[-1].setdefault(k, {}))
if len(sys.argv) > 4:
    chain[-1][last] = yaml.safe_load(sys.argv[4])
else:
    del chain[-1][last]
    for parent, k in reversed(list(zip(chain, path))):
        if parent[k]:
            break
        del parent[k]
yaml.safe_dump(d, open(sys.argv[2], "w"))
' "$@"
}

# next_tmp: set TMP_FILE to a fresh temp param file path whose name contains
# no parameter name (param_schema.sh prints the file path, so a name in it
# would satisfy the "names the field" checks by itself). Not in a $(...):
# the counter must survive.
next_tmp() {
  TMP_N=$((${TMP_N:-0} + 1))
  TMP_FILE="${BATS_TEST_TMPDIR}/case_${TMP_N}.param.yaml"
}

# schema_check <param file>: run param_schema.sh against the repo schema.
schema_check() {
  run "${PS}" "$1" "${SCHEMA}"
  echo "exit=${status}"
  echo "${output}"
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

# --- repo param file: defaults --------------------------------------------------

@test "repo param file: metrics.centroid/boundary/non_overlap default to true" {
  local p v
  for p in "${METRICS[@]}"; do
    v="$(param_get "${REPO_CONFIG}" "${p}")" || { echo "missing ${p}"; return 1; }
    echo "${p}=${v}"
    [ "${v}" = true ] || return 1
  done
}

@test "repo param file: pairing defaults to all_pairs" {
  local v
  v="$(param_get "${REPO_CONFIG}" pairing)" || { echo "missing pairing"; false; }
  echo "pairing=${v}"
  [ "${v}" = '"all_pairs"' ]
}

@test "repo param file: scheduler.step mask_compare, scheduler.node /pipeline_scheduler" {
  local v
  v="$(param_get "${REPO_CONFIG}" scheduler.step)" || { echo "missing scheduler.step"; false; }
  echo "scheduler.step=${v}"
  [ "${v}" = '"mask_compare"' ]
  v="$(param_get "${REPO_CONFIG}" scheduler.node)" || { echo "missing scheduler.node"; false; }
  echo "scheduler.node=${v}"
  [ "${v}" = '"/pipeline_scheduler"' ]
}

@test "repo param file: scheduler.wiring.enabled true, scheduler.input_buffer the integer 10" {
  local v
  v="$(param_get "${REPO_CONFIG}" scheduler.wiring.enabled)" || { echo "missing scheduler.wiring.enabled"; false; }
  echo "scheduler.wiring.enabled=${v}"
  [ "${v}" = true ]
  v="$(param_get "${REPO_CONFIG}" scheduler.input_buffer)" || { echo "missing scheduler.input_buffer"; false; }
  echo "scheduler.input_buffer=${v}"
  [ "${v}" = 10 ]
}

@test "repo param file: the removed sync.max_pending is not there" {
  run param_get "${REPO_CONFIG}" sync.max_pending
  echo "exit=${status} ${output}"
  [ "${status}" -ne 0 ]
}

@test "repo param file: every port's QoS defaults to reliable, volatile, keep_last, depth 10" {
  local port got
  for port in "${QOS_PORTS[@]}"; do
    got="$(param_get "${REPO_CONFIG}" "qos.${port}.reliability") $(param_get "${REPO_CONFIG}" "qos.${port}.durability") $(param_get "${REPO_CONFIG}" "qos.${port}.history") $(param_get "${REPO_CONFIG}" "qos.${port}.depth")" ||
      { echo "missing qos.${port}.*"; return 1; }
    echo "qos.${port}: ${got}"
    [ "${got}" = '"reliable" "volatile" "keep_last" 10' ] || return 1
  done
}

# --- schema -------------------------------------------------------------------------

@test "schema requires metrics.*, pairing and scheduler.*" {
  local p f
  for p in "${PARAMS[@]}"; do
    param_get "${REPO_CONFIG}" "${p}" >/dev/null 2>&1 || { echo "repo param file has no ${p}"; return 1; }
    next_tmp; f="${TMP_FILE}"
    param_edit "${REPO_CONFIG}" "${f}" "${p}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted without ${p}"; return 1; }
    grep -qF "${p}" <<<"${output}" || { echo "does not name ${p}"; return 1; }
  done
}

@test "schema rejects a non-boolean metrics.* value" {
  local p v f n=0
  for p in "${METRICS[@]}"; do
    for v in '"yes"' 1 0; do
      n=$((n + 1))
      next_tmp; f="${TMP_FILE}"
      param_edit "${REPO_CONFIG}" "${f}" "${p}" "${v}"
      schema_check "${f}"
      [ "${status}" -eq 1 ] || { echo "accepted ${p}: ${v}"; return 1; }
      grep -q "${p##*.}" <<<"${output}" || { echo "does not name ${p##*.}"; return 1; }
    done
  done
}

@test "schema accepts pairing best_confidence and rejects any other value" {
  local f v n=0
  next_tmp; f="${TMP_FILE}"
  param_edit "${REPO_CONFIG}" "${f}" pairing best_confidence
  schema_check "${f}"
  [ "${status}" -eq 0 ] || { echo "rejected pairing: best_confidence"; false; }
  for v in bogus All_Pairs '""' 1; do
    n=$((n + 1))
    next_tmp; f="${TMP_FILE}"
    param_edit "${REPO_CONFIG}" "${f}" pairing "${v}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted pairing: ${v}"; return 1; }
    grep -q pairing <<<"${output}" || { echo "does not name pairing"; return 1; }
  done
}

@test "schema accepts scheduler.input_buffer 1 and rejects 0, a negative, a non-integer" {
  local f v n=0
  next_tmp; f="${TMP_FILE}"
  param_edit "${REPO_CONFIG}" "${f}" scheduler.input_buffer 1
  schema_check "${f}"
  [ "${status}" -eq 0 ] || { echo "rejected scheduler.input_buffer: 1"; false; }
  for v in 0 -1 2.5 '"ten"'; do
    n=$((n + 1))
    next_tmp; f="${TMP_FILE}"
    param_edit "${REPO_CONFIG}" "${f}" scheduler.input_buffer "${v}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.input_buffer: ${v}"; return 1; }
    grep -q input_buffer <<<"${output}" || { echo "does not name input_buffer"; return 1; }
  done
}

@test "schema rejects a non-boolean scheduler.wiring.enabled and accepts false" {
  local f v n=0
  next_tmp; f="${TMP_FILE}"
  param_edit "${REPO_CONFIG}" "${f}" scheduler.wiring.enabled false
  schema_check "${f}"
  [ "${status}" -eq 0 ] || { echo "rejected scheduler.wiring.enabled: false"; false; }
  for v in '"true"' 1; do
    n=$((n + 1))
    next_tmp; f="${TMP_FILE}"
    param_edit "${REPO_CONFIG}" "${f}" scheduler.wiring.enabled "${v}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.wiring.enabled: ${v}"; return 1; }
    grep -q enabled <<<"${output}" || { echo "does not name enabled"; return 1; }
  done
}

@test "schema: scheduler.node must be an absolute node name" {
  local f v n=0
  next_tmp; f="${TMP_FILE}"
  param_edit "${REPO_CONFIG}" "${f}" scheduler.node /vision/pipeline_scheduler
  schema_check "${f}"
  [ "${status}" -eq 0 ] || { echo "rejected scheduler.node: /vision/pipeline_scheduler"; false; }
  for v in pipeline_scheduler '""' 1; do
    n=$((n + 1))
    next_tmp; f="${TMP_FILE}"
    param_edit "${REPO_CONFIG}" "${f}" scheduler.node "${v}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.node: ${v}"; return 1; }
    grep -q node <<<"${output}" || { echo "does not name node"; return 1; }
  done
}

@test "schema: scheduler.step must be a non-empty string" {
  local f v n=0
  next_tmp; f="${TMP_FILE}"
  param_edit "${REPO_CONFIG}" "${f}" scheduler.step cmp
  schema_check "${f}"
  [ "${status}" -eq 0 ] || { echo "rejected scheduler.step: cmp"; false; }
  for v in '""' 1; do
    n=$((n + 1))
    next_tmp; f="${TMP_FILE}"
    param_edit "${REPO_CONFIG}" "${f}" scheduler.step "${v}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.step: ${v}"; return 1; }
    grep -q step <<<"${output}" || { echo "does not name step"; return 1; }
  done
}

# --- node start-up --------------------------------------------------------------------

@test "a param file without metrics.* or pairing: node fails naming it" {
  require_build
  local params p f
  params="$(repo_params)"
  for p in "${NODE_PARAMS[@]}"; do
    param_get "${params}" "${p}" >/dev/null 2>&1 || { echo "installed param file has no ${p}"; return 1; }
    next_tmp; f="${TMP_FILE}"
    param_edit "${params}" "${f}" "${p}"
    echo "--- without ${p}"
    start_fails --params-file "${f}" || return 1
    grep -qF "${p}" <<<"${output}" || { echo "log does not name ${p}"; return 1; }
  done
}

@test "all three metrics off: node fails at start-up and the log names the metrics" {
  start_fails --params-file "$(repo_params)" \
    -p metrics.centroid:=false -p metrics.boundary:=false -p metrics.non_overlap:=false
  local p
  for p in "${METRICS[@]}"; do
    grep -qF "${p}" <<<"${output}" || { echo "log does not name ${p}"; return 1; }
  done
}

@test "any single metric on is enough: the node starts (control for the all-off case)" {
  local on p args
  for on in "${METRICS[@]}"; do
    args=()
    for p in "${METRICS[@]}"; do
      [ "${p}" = "${on}" ] || args+=(-p "${p}:=false")
    done
    echo "--- only ${on} on"
    start_run --params-file "$(repo_params)" "${args[@]}"
    wait_for_endpoints || return 1
    node_teardown
    NODE_PID=""
  done
}

@test "pairing best_confidence: the node starts" {
  start_run --params-file "$(repo_params)" -p pairing:=best_confidence
  wait_for_endpoints
}

@test "an invalid pairing value at start: node fails naming pairing" {
  start_fails --params-file "$(repo_params)" -p pairing:=bogus
  grep -qF pairing <<<"${output}" || { echo "log does not name pairing"; false; }
}

@test "a metrics.* parameter of the wrong type at start: node fails naming it" {
  # An integer, not a string like "yes" (rcl's YAML reads yes/no as booleans).
  start_fails --params-file "$(repo_params)" -p metrics.boundary:=1
  grep -qF metrics.boundary <<<"${output}" || { echo "log does not name metrics.boundary"; false; }
}

@test "a pairing of the wrong type at start: node fails naming pairing" {
  start_fails --params-file "$(repo_params)" -p pairing:=1
  grep -qF pairing <<<"${output}" || { echo "log does not name pairing"; false; }
}
