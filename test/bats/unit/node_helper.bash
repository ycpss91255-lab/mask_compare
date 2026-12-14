PKG=mask_compare_ros
EXE=mask_compare
NODE=/t/mask_compare
TARGET_TOPIC=/t/mask_compare/input/target
REFERENCE_TOPIC=/t/mask_compare/input/reference
OUT_TOPIC=/t/mask_compare/output/result
SEG_TYPE=vision_interfaces/msg/SegmentationResult
SCHED=/pipeline_scheduler
OUT_TYPE=vision_interfaces/msg/MaskComparisonArray
NODE_WS="${RS_WS}/node_ws"
NODE_SRC="${RS_WS}/node_src"

RS_PLANTED_CONFIG=(config/shell/x config/shell/extra.param.yaml config/notes.txt)

node_setup() {
  if [[ -f "${NODE_WS}/install/setup.bash" ]]; then
    # shellcheck disable=SC1091
    source "${NODE_WS}/install/setup.bash"
  fi
  NODE_LOG="${BATS_TEST_TMPDIR}/node.log"
  NODE_PID=""
  PUB_PID=""
  export ROS_DOMAIN_ID=$(($1 + BATS_TEST_NUMBER))
  export ROS_LOCALHOST_ONLY=1
  ROSOUT_LOG="${BATS_TEST_TMPDIR}/rosout.yaml"
  ROSOUT_PID=""
}

node_teardown() {
  local pid
  for pid in "${PUB_PID}" "${NODE_PID}"; do
    [[ -n "${pid}" ]] || continue
    kill -INT -- "-${pid}" 2>/dev/null || kill -INT "${pid}" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "${pid}" 2>/dev/null || break
      sleep 0.5
    done
    kill -KILL -- "-${pid}" 2>/dev/null || kill -KILL "${pid}" 2>/dev/null || true
  done
  wait 2>/dev/null || true
  timeout --kill-after=5 30 ros2 daemon stop >/dev/null 2>&1 || true
}

rs_node_build_once() {
  local ws="${NODE_WS}"
  if [[ ! -f "${ws}/build.status" ]]; then
    local src="${NODE_SRC}" rc=0 f
    rm -rf "${src}"
    mkdir -p "${src}" "${ws}"
    cp -a "${RS_SRC}/." "${src}/"
    rm -rf "${src}/target"
    for f in "${RS_PLANTED_CONFIG[@]}"; do
      mkdir -p "$(dirname "${src}/${f}")"
      echo "planted by the spec: must not be installed" >"${src}/${f}"
    done
    (
      cd "${ws}" &&
        COLCON_LOG_PATH="${ws}/log" colcon build \
          --base-paths "${src}" \
          --packages-up-to "${PKG}" \
          --build-base "${ws}/build" \
          --install-base "${ws}/install" \
          --event-handlers console_direct+
    ) >"${ws}/build.log" 2>&1 || rc=$?
    echo "${rc}" >"${ws}/build.status"
  fi
}

require_build() {
  if [[ "$(cat "${NODE_WS}/build.status")" != "0" ]]; then
    echo "colcon build of ${PKG} failed:"
    tail -n 60 "${NODE_WS}/build.log"
    return 1
  fi
  [[ -f "${NODE_WS}/install/setup.bash" ]] || { echo "no install/setup.bash"; return 1; }
}

share_dir() {
  timeout --kill-after=5 60 ros2 pkg prefix --share "${PKG}" 2>/dev/null
}

repo_params() {
  local f
  f="$(share_dir)/config/mask_compare.param.yaml"
  [[ -f "${f}" ]] || { echo "not installed: ${f}" >&2; return 1; }
  echo "${f}"
}

start_node() {
  timeout --signal=INT --kill-after=5 120 "$@" >"${NODE_LOG}" 2>&1 3>&- &
  NODE_PID=$!
}

start_launch() {
  require_build || return 1
  local wrapper="${BATS_TEST_TMPDIR}/wrap.launch.xml" a args=""
  for a in "$@"; do
    args+="      <arg name=\"${a%%:=*}\" value=\"${a#*:=}\"/>"$'\n'
  done
  cat >"${wrapper}" <<XML
<launch>
  <group>
    <push-ros-namespace namespace="t"/>
    <include file="\$(find-pkg-share mask_compare_ros)/launch/mask_compare.launch.xml">
${args}    </include>
  </group>
</launch>
XML
  start_node ros2 launch "${wrapper}"
}

start_run() {
  require_build || return 1
  start_node ros2 run "${PKG}" "${EXE}" --ros-args -r __ns:=/t "$@"
}

all_topics() {
  local section="$1" info="$2"
  awk -v want="  ${section}:" '
    /^  [A-Z][A-Za-z ]*:$/ { insec = ($0 == want); next }
    insec && /^    \// { sub(/^ +/, ""); sub(/:.*/, ""); print }
  ' <<<"${info}" | grep -vxE '/parameter_events|/rosout' | sort
}

node_topics() {
  all_topics "$1" "$2" | grep -v "^${SCHED}/" || true
}

sched_topics() {
  all_topics "$1" "$2" | grep "^${SCHED}/" || true
}

topic_type() {
  local section="$1" topic="$2" info="$3"
  awk -v want="  ${section}:" -v topic="${topic}" '
    /^  [A-Z][A-Za-z ]*:$/ { insec = ($0 == want); next }
    insec && /^    \// {
      line = $0; sub(/^ +/, "", line)
      name = line; sub(/:.*/, "", name)
      if (name == topic) { sub(/^[^:]*: */, "", line); print line }
    }
  ' <<<"${info}"
}

dump_node_log() {
  echo "node log:"
  cat "${NODE_LOG}"
}

wait_for_endpoints() {
  local info="" deadline=$((SECONDS + 30))
  SUBS="" PUBS="" SCHED_SUBS="" SCHED_PUBS="" INFO=""
  while ((SECONDS < deadline)); do
    if ! kill -0 "${NODE_PID}" 2>/dev/null; then
      echo "node exited early"
      dump_node_log
      return 1
    fi
    info="$(timeout --kill-after=2 10 ros2 node info --no-daemon --spin-time 1 "${NODE}" 2>/dev/null)" || true
    SUBS="$(node_topics Subscribers "${info}")"
    PUBS="$(node_topics Publishers "${info}")"
    SCHED_SUBS="$(sched_topics Subscribers "${info}")"
    SCHED_PUBS="$(sched_topics Publishers "${info}")"
    INFO="${info}"
    [[ "$(grep -c . <<<"${SUBS}")" -ge 2 && -n "${PUBS}" ]] && return 0
    sleep 1
  done
  echo "timed out waiting for ${NODE} endpoints; last info:"
  echo "${info}"
  dump_node_log
  return 1
}

scenario() {
  local steps="$1" linger="${2:-2.0}" f="${BATS_TEST_TMPDIR}/scenario.json" wiring=""
  [[ -z "${SC_WIRING:-}" ]] || wiring="\"wiring\": ${SC_WIRING},"
  cat >"${f}" <<JSON
{"sched": "${SCHED}", "target": "${SC_TARGET:-${TARGET_TOPIC}}",
 "reference": "${SC_REFERENCE:-${REFERENCE_TOPIC}}", "result": "${SC_RESULT:-${OUT_TOPIC}}",
 ${wiring} "linger": ${linger}, "steps": ${steps}}
JSON
  timeout --signal=INT --kill-after=5 120 python3 "${RS_SRC}/test/fixtures/mc_tools.py" "${f}" \
    >"${BATS_TEST_TMPDIR}/scenario.out" 2>"${BATS_TEST_TMPDIR}/scenario.err" ||
    { echo "mc_tools.py failed:"; cat "${BATS_TEST_TMPDIR}/scenario.err"; return 1; }
  SCENARIO="$(cat "${BATS_TEST_TMPDIR}/scenario.out")"
  q 'r["ready"]' | grep -qx True ||
    { echo "scenario: node endpoints never matched"; dump_node_log; return 1; }
}

q() {
  python3 -c 'import json, sys; r = json.loads(sys.argv[2]); print(eval(sys.argv[1]))' "$1" "${SCENARIO}"
}

dot() {
  printf '{"id": %s, "confidence": %s, "width": 4, "height": 4, "fg": [[%s, %s]]}' \
    "$1" "${4:-0.5}" "$2" "$3"
}

rgb8_instance() {
  printf '{"id": %s, "confidence": %s, "width": 4, "height": 4, "encoding": "rgb8", "step": 12, "fg": [[0, 0]]}' \
    "$1" "${2:-0.5}"
}

send() {
  local port="$1" rid="$2" inst
  shift 2
  inst="$(IFS=,; echo "$*")"
  printf '{"send": {"port": "%s", "request_id": "%s", "instances": [%s]}}' "${port}" "${rid}" "${inst}"
}

cmd() {
  printf '{"command": {"mode": "%s", "request_id": "%s", "step": "%s", "timeout_ms": %s}}' \
    "$1" "$2" "${4:-mask_compare}" "${3:-5000}"
}

ROS_WARN=30
ROS_ERROR=40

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

wait_record() {
  local level="$1" recs w
  shift
  for _ in $(seq 1 20); do
    recs="$(rosout_records "${level}")"
    for w in "$@"; do
      recs="$(grep -F -- "${w}" <<<"${recs}" || true)"
    done
    [[ -n "${recs}" ]] && return 0
    sleep 1
  done
  echo "no record >= level ${level} from mask_compare containing: $*; all mask_compare records:"
  rosout_records 0
  return 1
}
