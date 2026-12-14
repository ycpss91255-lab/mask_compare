#!/usr/bin/env bats

setup() {
  load test_helper
  FAKE_BIN="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "${FAKE_BIN}"
  cat >"${FAKE_BIN}/ros2" <<'SH'
#!/usr/bin/env bash
count_file="${FAKE_ROS2_COUNT}"
n=$(($(cat "${count_file}" 2>/dev/null || echo 0) + 1))
echo "${n}" >"${count_file}"
if [[ "${n}" -eq 1 ]]; then
  echo "$$" >"${FAKE_ROS2_PID}"
  exec sleep 120
fi
cat <<INFO
/t/node
  Subscribers:
    /t/a: std_msgs/msg/String
    /t/b: std_msgs/msg/String
  Publishers:
    /t/c: std_msgs/msg/String
INFO
SH
  chmod +x "${FAKE_BIN}/ros2"
  export FAKE_ROS2_COUNT="${BATS_TEST_TMPDIR}/ros2.count"
  export FAKE_ROS2_PID="${BATS_TEST_TMPDIR}/ros2.pid"
  sleep 300 &
  ALIVE_PID=$!
  export ALIVE_PID
}

teardown() {
  kill -KILL "${ALIVE_PID}" 2>/dev/null || true
  [[ -z "${FAKE_ROS2_PID:-}" || ! -s "${FAKE_ROS2_PID}" ]] || kill -KILL "$(cat "${FAKE_ROS2_PID}")" 2>/dev/null || true
}

@test "node_helper wait_for_endpoints returns in time when ros2 node info never ends" {
  run timeout --kill-after=2 40 bash -c '
    source "${RS_SRC}/test/bats/unit/node_helper.bash"
    BATS_TEST_TMPDIR="'"${BATS_TEST_TMPDIR}"'"
    NODE_LOG="${BATS_TEST_TMPDIR}/node.log"
    : >"${NODE_LOG}"
    NODE_PID="${ALIVE_PID}"
    PATH="'"${FAKE_BIN}"':${PATH}"
    wait_for_endpoints
  '
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "wait_for_endpoints hung on ros2 node info"; false; }
  [ "${status}" -eq 0 ]
  [ "$(cat "${FAKE_ROS2_COUNT}")" -ge 2 ]
}
