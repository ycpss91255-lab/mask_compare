#!/usr/bin/env bats

DEPLOY_ARG=deploy_param_file
QOS_KEYS=(reliability durability history depth)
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
  [[ -z "${FAKE_ROS2_PID:-}" || ! -s "${FAKE_ROS2_PID}" ]] || kill -KILL "$(cat "${FAKE_ROS2_PID}")" 2>/dev/null || true
  node_teardown
}

param_get() {
  python3 -c '
import sys, yaml
v = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
for k in sys.argv[2].split("."):
    v = v[k]
print(v)
' "$1" "$2"
}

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

flip() {
  case "$1" in
    reliable) echo best_effort ;;
    best_effort) echo reliable ;;
    volatile) echo transient_local ;;
    transient_local) echo volatile ;;
    *) echo "flip: unexpected value $1" >&2; return 1 ;;
  esac
}

endpoint_qos() {
  local topic="$1" kind="$2" info="" got=""
  for _ in $(seq 1 15); do
    if ! kill -0 "${NODE_PID}" 2>/dev/null; then
      echo "node exited early" >&2
      cat "${NODE_LOG}" >&2
      return 1
    fi
    info="$(timeout --kill-after=2 10 ros2 topic info -v --no-daemon "${topic}" 2>/dev/null)" || true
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

expect_qos() {
  local got want
  got="$(endpoint_qos "$1" "$2")" || return 1
  want="$(tr '[:lower:]' '[:upper:]' <<<"$3 $4")"
  echo "$1 $2: got [${got}] want [${want}]"
  [ "${got}" = "${want}" ]
}

schema_check() {
  run "${PS}" "$1" "${SCHEMA}"
  echo "exit=${status}"
  echo "${output}"
}

@test "launch with deploy_param_file: the deployment file's topics.output.result wins over the repo file" {
  local deploy="${BATS_TEST_TMPDIR}/deploy.param.yaml"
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

@test "endpoint_qos returns in time when ros2 topic info never ends" {
  local fake="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "${fake}"
  cat >"${fake}/ros2" <<'SH'
#!/usr/bin/env bash
n=$(($(cat "${FAKE_ROS2_COUNT}" 2>/dev/null || echo 0) + 1))
echo "${n}" >"${FAKE_ROS2_COUNT}"
if [[ "${n}" -eq 1 ]]; then
  echo "$$" >"${FAKE_ROS2_PID}"
  exec sleep 120
fi
cat <<INFO
Type: std_msgs/msg/String

Publisher count: 1

Node name: mask_compare
Node namespace: /t
Topic type: std_msgs/msg/String
Endpoint type: PUBLISHER
QoS profile:
  Reliability: RELIABLE
  Durability: VOLATILE

Subscription count: 0

INFO
SH
  chmod +x "${fake}/ros2"
  export FAKE_ROS2_COUNT="${BATS_TEST_TMPDIR}/ros2.count"
  export FAKE_ROS2_PID="${BATS_TEST_TMPDIR}/ros2.pid"
  sleep 300 &
  NODE_PID=$!
  : >"${NODE_LOG}"
  export NODE_PID NODE_LOG
  export -f endpoint_qos
  run timeout --kill-after=2 40 env PATH="${fake}:${PATH}" bash -c 'endpoint_qos /t/mask_compare/output/result PUBLISHER'
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "endpoint_qos hung on ros2 topic info"; false; }
  [ "${status}" -eq 0 ]
  [ "${output}" = "RELIABLE VOLATILE" ]
  [ "$(cat "${FAKE_ROS2_COUNT}")" -ge 2 ]
}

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
