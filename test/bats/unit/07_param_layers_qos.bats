#!/usr/bin/env bats
# Parameter layers and QoS of the node mask_compare (doc/node-spec.md,
# "參數分層" and "QoS"); mask_compare #1, ROS layer, cycle 1.
#
# Parameter layers, later wins: repo param file < deployment param file <
# ROS param at start (-p). launch/mask_compare.launch.xml takes the deployment
# param file as the launch argument DEPLOY_ARG (default empty = none); when
# given, it is loaded after the repo param file.
#
# QoS: every endpoint's QoS comes from the parameters
# qos.<input|output>.<port>.{reliability,durability,history,depth}, for the
# ports input.target, input.reference and output.result; their
# defaults live in the repo param file only (no default in code). The schema
# requires them and restricts their values. `ros2 topic info -v` shows a
# remote endpoint's reliability and durability; history and depth show as
# UNKNOWN there, so those two are checked through the param file, the schema
# and the mandatory-parameter tests only.
#
# Install: only the top-level config/*.param.yaml files go to
# share/mask_compare_ros/config/; node_helper.bash plants a base component dir
# (config/shell/) and a stray top-level file in the build copy.

DEPLOY_ARG=deploy_param_file
QOS_KEYS=(reliability durability history depth)
# <dir>.<port> of every endpoint.
QOS_PORTS=(input.target input.reference output.result)

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 170
  REPO_CONFIG="${RS_SRC}/config/mask_compare.param.yaml"
  SCHEMA="${RS_SRC}/schema/mask_compare.schema.json"
  PS="${RS_SRC}/script/lint/param_schema.sh"
}

teardown() {
  node_teardown
}

# param_get <file> <dotted.name>: the value under /** ros__parameters.
param_get() {
  python3 -c '
import sys, yaml
v = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
for k in sys.argv[2].split("."):
    v = v[k]
print(v)
' "$1" "$2"
}

# Temp param files are named case_<n>.param.yaml: param_schema.sh prints the
# file path, so a parameter name in the file name would satisfy the "names
# the field" checks by itself.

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

# The other value of a two-valued QoS policy.
flip() {
  case "$1" in
    reliable) echo best_effort ;;
    best_effort) echo reliable ;;
    volatile) echo transient_local ;;
    transient_local) echo volatile ;;
    *) echo "flip: unexpected value $1" >&2; return 1 ;;
  esac
}

# endpoint_qos <topic> <PUBLISHER|SUBSCRIPTION>: poll `ros2 topic info -v`
# until node /t/mask_compare shows that endpoint on the topic (~30 s); prints
# "<Reliability> <Durability>", e.g. "RELIABLE VOLATILE".
endpoint_qos() {
  local topic="$1" kind="$2" info="" got=""
  for _ in $(seq 1 15); do
    if ! kill -0 "${NODE_PID}" 2>/dev/null; then
      echo "node exited early" >&2
      cat "${NODE_LOG}" >&2
      return 1
    fi
    info="$(ros2 topic info -v --no-daemon "${topic}" 2>/dev/null)" || true
    got="$(awk -v kind="${kind}" '
      function flush() {
        if (name == "mask_compare" && ns == "/t" && type == kind) print rel, dur
        name = ns = type = rel = dur = ""
      }
      /^Node name:/ { flush(); name = $3 }
      /^Node namespace:/ { ns = $3 }
      /^Endpoint type:/ { type = $3 }
      /^  Reliability:/ { rel = $2 }
      /^  Durability:/ { dur = $2 }
      END { flush() }
    ' <<<"${info}")"
    if [[ -n "${got}" ]]; then
      echo "${got}"
      return 0
    fi
    sleep 1
  done
  echo "timed out waiting for /t/mask_compare ${kind} on ${topic}; last info:" >&2
  echo "${info}" >&2
  cat "${NODE_LOG}" >&2
  return 1
}

# expect_qos <topic> <kind> <reliability> <durability> (param spelling).
expect_qos() {
  local got want
  got="$(endpoint_qos "$1" "$2")" || return 1
  want="$(tr '[:lower:]' '[:upper:]' <<<"$3 $4")"
  echo "$1 $2: got [${got}] want [${want}]"
  [ "${got}" = "${want}" ]
}

# schema_check <param file>: run param_schema.sh against the repo schema.
schema_check() {
  run "${PS}" "$1" "${SCHEMA}"
  echo "exit=${status}"
  echo "${output}"
}

# --- parameter layers ----------------------------------------------------------

@test "launch with deploy_param_file: the deployment file's topics.output.result wins over the repo file" {
  local deploy="${BATS_TEST_TMPDIR}/deploy.param.yaml"
  # Only one topic: every other parameter must still come from the repo file.
  cat >"${deploy}" <<'YAML'
/**:
  ros__parameters:
    topics:
      output:
        result: /deploy/result
YAML
  start_launch "${DEPLOY_ARG}:=${deploy}"
  wait_for_endpoints
  echo "subscribers: ${SUBS}"
  echo "publishers:  ${PUBS}"
  [ "${PUBS}" = /deploy/result ]
  [ "${SUBS}" = "$(printf '%s\n' "${REFERENCE_TOPIC}" "${TARGET_TOPIC}" | sort)" ]
}

@test "launch with deploy_param_file: the deployment file overrides a QoS parameter" {
  local deploy="${BATS_TEST_TMPDIR}/deploy.param.yaml" rel dur
  rel="$(param_get "${REPO_CONFIG}" qos.output.result.reliability)"
  dur="$(param_get "${REPO_CONFIG}" qos.output.result.durability)"
  cat >"${deploy}" <<YAML
/**:
  ros__parameters:
    qos:
      output:
        result:
          reliability: $(flip "${rel}")
YAML
  start_launch "${DEPLOY_ARG}:=${deploy}"
  expect_qos "${OUT_TOPIC}" PUBLISHER "$(flip "${rel}")" "${dur}"
}

@test "repo file < deployment file < -p: -p wins (ros2 run)" {
  local deploy="${BATS_TEST_TMPDIR}/deploy.param.yaml"
  cat >"${deploy}" <<'YAML'
/**:
  ros__parameters:
    topics:
      output:
        result: /deploy/result
YAML
  start_run --params-file "$(repo_params)" --params-file "${deploy}" \
    -p topics.output.result:=/cli/result
  wait_for_endpoints
  echo "publishers: ${PUBS}"
  [ "${PUBS}" = /cli/result ]
}

# --- QoS: param file and schema -------------------------------------------------

@test "repo param file sets qos.{input.target,input.reference,output.result}.{reliability,durability,history,depth}" {
  local dir key v
  for dir in "${QOS_PORTS[@]}"; do
    for key in "${QOS_KEYS[@]}"; do
      v="$(param_get "${REPO_CONFIG}" "qos.${dir}.${key}" 2>/dev/null)" ||
        { echo "missing qos.${dir}.${key}"; return 1; }
      echo "qos.${dir}.${key}=${v}"
    done
  done
}

@test "schema requires every qos.<dir>.<port>.* key" {
  local dir key f
  for dir in "${QOS_PORTS[@]}"; do
    for key in "${QOS_KEYS[@]}"; do
      f="${BATS_TEST_TMPDIR}/case_$((++CASE_N)).param.yaml"
      param_edit "${REPO_CONFIG}" "${f}" "qos.${dir}.${key}"
      schema_check "${f}"
      [ "${status}" -eq 1 ] || { echo "accepted without qos.${dir}.${key}"; return 1; }
      grep -q "${key}" <<<"${output}" || { echo "does not name ${key}"; return 1; }
    done
  done
}

@test "schema rejects reliability/durability/history values outside the enum" {
  local dir key f
  for dir in "${QOS_PORTS[@]}"; do
    for key in reliability durability history; do
      f="${BATS_TEST_TMPDIR}/case_$((++CASE_N)).param.yaml"
      param_edit "${REPO_CONFIG}" "${f}" "qos.${dir}.${key}" bogus
      schema_check "${f}"
      [ "${status}" -eq 1 ] || { echo "accepted qos.${dir}.${key}: bogus"; return 1; }
      grep -q "${key}" <<<"${output}" || { echo "does not name ${key}"; return 1; }
    done
  done
}

@test "schema rejects depth 0, a negative depth and a non-integer depth" {
  local dir v f n=0
  for dir in "${QOS_PORTS[@]}"; do
    for v in 0 -1 2.5 '"ten"'; do
      n=$((n + 1))
      f="${BATS_TEST_TMPDIR}/case_$((++CASE_N)).param.yaml"
      param_edit "${REPO_CONFIG}" "${f}" "qos.${dir}.depth" "${v}"
      schema_check "${f}"
      [ "${status}" -eq 1 ] || { echo "accepted qos.${dir}.depth: ${v}"; return 1; }
      grep -q depth <<<"${output}" || { echo "does not name depth"; return 1; }
    done
  done
}

@test "schema accepts the other value of each two-valued policy" {
  local dir key v f
  for dir in "${QOS_PORTS[@]}"; do
    for key in reliability durability; do
      v="$(param_get "${REPO_CONFIG}" "qos.${dir}.${key}")"
      f="${BATS_TEST_TMPDIR}/case_$((++CASE_N)).param.yaml"
      param_edit "${REPO_CONFIG}" "${f}" "qos.${dir}.${key}" "$(flip "${v}")"
      schema_check "${f}"
      [ "${status}" -eq 0 ] || { echo "rejected qos.${dir}.${key}: $(flip "${v}")"; return 1; }
    done
  done
}

# --- QoS: running node ----------------------------------------------------------

@test "publisher and subscription QoS match the repo param file (topic info -v)" {
  start_run --params-file "$(repo_params)"
  expect_qos "${OUT_TOPIC}" PUBLISHER \
    "$(param_get "${REPO_CONFIG}" qos.output.result.reliability)" \
    "$(param_get "${REPO_CONFIG}" qos.output.result.durability)"
  expect_qos "${TARGET_TOPIC}" SUBSCRIPTION \
    "$(param_get "${REPO_CONFIG}" qos.input.target.reliability)" \
    "$(param_get "${REPO_CONFIG}" qos.input.target.durability)"
  expect_qos "${REFERENCE_TOPIC}" SUBSCRIPTION \
    "$(param_get "${REPO_CONFIG}" qos.input.reference.reliability)" \
    "$(param_get "${REPO_CONFIG}" qos.input.reference.durability)"
}

@test "-p qos.output.result.reliability/durability changes the publisher QoS" {
  local rel dur
  rel="$(flip "$(param_get "${REPO_CONFIG}" qos.output.result.reliability)")"
  dur="$(flip "$(param_get "${REPO_CONFIG}" qos.output.result.durability)")"
  start_run --params-file "$(repo_params)" \
    -p "qos.output.result.reliability:=${rel}" -p "qos.output.result.durability:=${dur}"
  expect_qos "${OUT_TOPIC}" PUBLISHER "${rel}" "${dur}"
}

@test "-p qos.output.result.reliability:=best_effort makes the publisher BEST_EFFORT" {
  start_run --params-file "$(repo_params)" -p qos.output.result.reliability:=best_effort
  expect_qos "${OUT_TOPIC}" PUBLISHER best_effort \
    "$(param_get "${REPO_CONFIG}" qos.output.result.durability)"
}

@test "-p qos.input.<port>.reliability/durability changes that subscription's QoS" {
  local port rel dur topic
  for port in target reference; do
    rel="$(flip "$(param_get "${REPO_CONFIG}" "qos.input.${port}.reliability")")"
    dur="$(flip "$(param_get "${REPO_CONFIG}" "qos.input.${port}.durability")")"
    start_run --params-file "$(repo_params)" \
      -p "qos.input.${port}.reliability:=${rel}" -p "qos.input.${port}.durability:=${dur}"
    topic="/t/mask_compare/input/${port}"
    expect_qos "${topic}" SUBSCRIPTION "${rel}" "${dur}" || return 1
    node_teardown
    NODE_PID=""
  done
}

@test "a param file without a qos.<dir>.<port>.* key: node fails naming it" {
  require_build
  local params dir key f
  params="$(repo_params)"
  for dir in "${QOS_PORTS[@]}"; do
    for key in "${QOS_KEYS[@]}"; do
      f="${BATS_TEST_TMPDIR}/case_$((++CASE_N)).param.yaml"
      param_edit "${params}" "${f}" "qos.${dir}.${key}"
      run timeout --signal=INT --kill-after=5 30 ros2 run mask_compare_ros mask_compare \
        --ros-args -r __ns:=/t --params-file "${f}"
      echo "without qos.${dir}.${key}: exit=${status}"
      echo "${output}"
      [ "${status}" -ne 0 ] || return 1
      [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "node did not exit by itself (timeout: exit ${status})"; return 1; }
      grep -qF "qos.${dir}.${key}" <<<"${output}" || return 1
    done
  done
}

@test "an invalid QoS value at start: node fails naming the parameter" {
  require_build
  run timeout --signal=INT --kill-after=5 30 ros2 run mask_compare_ros mask_compare --ros-args -r __ns:=/t \
    --params-file "$(repo_params)" -p qos.output.result.reliability:=bogus
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "node did not exit by itself (timeout: exit ${status})"; false; }
  grep -qF 'qos.output.result.reliability' <<<"${output}"
}

# --- install: only top-level config/*.param.yaml -------------------------------

@test "share/mask_compare_ros/config holds exactly the top-level config/*.param.yaml files" {
  require_build
  local share want got
  share="$(share_dir)"
  want="$(cd "${RS_SRC}/config" && find . -maxdepth 1 -type f -name '*.param.yaml' | sort)"
  got="$(cd "${share}/config" && find . ! -type d | sort)"
  echo "want:"; echo "${want}"
  echo "got:"; echo "${got}"
  [ -n "${want}" ]
  [ "${got}" = "${want}" ]
}

@test "the planted base component dir config/shell/ is not installed" {
  require_build
  local share
  share="$(share_dir)"
  [ ! -e "${share}/config/shell" ] || { echo "installed: ${share}/config/shell"; ls -R "${share}/config"; false; }
  [ ! -e "${share}/config/notes.txt" ] || { echo "installed: ${share}/config/notes.txt"; false; }
}
