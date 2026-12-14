#!/usr/bin/env bats

load test_helper

setup_file() {
  RS_IPC_CTR="rs-ipc-spec-$$-${RANDOM}"
  export RS_IPC_CTR
}

teardown_file() {
  docker rm -f "${RS_IPC_CTR}" >/dev/null 2>&1 || true
}

rs_test_compose() {
  docker compose --project-directory "${RS_SRC}" \
    -f "${RS_SRC}/compose.yaml" \
    --env-file "${RS_SRC}/.env.generated" --profile test "$@"
}

rs_ipc_container() {
  if [[ -z "$(docker ps -q --filter "name=^${RS_IPC_CTR}$")" ]]; then
    docker rm -f "${RS_IPC_CTR}" >/dev/null 2>&1 || true
    rs_test_compose run -d --rm --no-deps --name "${RS_IPC_CTR}" \
      --entrypoint /bin/bash test -c 'sleep 600' >/dev/null
  fi
}

rs_ipc_exec() {
  docker exec "${RS_IPC_CTR}" bash -c \
    'source "/opt/ros/${ROS_DISTRO}/setup.bash" && '"$1"
}

rs_host_shm_ls() {
  docker run --rm --entrypoint /bin/sh \
    -v /dev/shm:/host_shm:ro "${RS_TEST_TOOLS_IMAGE}" -c 'ls -1 /host_shm'
}

@test "ipc: just test container (compose test service) HostConfig.IpcMode is private or shareable" {
  rs_ipc_container
  run docker inspect -f '{{.HostConfig.IpcMode}}' "${RS_IPC_CTR}"
  echo "test IpcMode=${output} want private|shareable"
  [ "${status}" -eq 0 ]
  [ "${output}" = "private" ] || [ "${output}" = "shareable" ]
}

@test "ipc: a ROS node in the just test container leaves no fastrtps_* file in host /dev/shm" {
  rs_ipc_container
  rs_ipc_exec 'nohup timeout --kill-after=5 300 ros2 topic pub -r 10 /rs_ipc_probe std_msgs/msg/String "{data: ipc}" >/tmp/rs_ipc_pub.log 2>&1 & echo $! >/tmp/rs_ipc_pub.pid'
  run rs_ipc_exec 'timeout --kill-after=5 60 ros2 topic echo --once /rs_ipc_probe std_msgs/msg/String'
  echo "echo status=${status} output=${output}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"data: ipc"* ]]
  local inside="${BATS_TEST_TMPDIR}/inside" host="${BATS_TEST_TMPDIR}/host"
  rs_ipc_exec 'ls -1 /dev/shm | grep -E "^fastrtps_[0-9a-f]{16}$" || true' | sort -u >"${inside}"
  rs_host_shm_ls | sort -u >"${host}"
  rs_ipc_exec 'kill -INT "$(cat /tmp/rs_ipc_pub.pid)" 2>/dev/null || true; sleep 2'
  local shared
  shared="$(comm -12 "${inside}" "${host}")"
  echo "fastrtps segments in container /dev/shm: $(wc -l <"${inside}")"
  echo "of them also in host /dev/shm: $(grep -c . <<<"${shared}" || true)"
  echo "first shared: $(head -n 5 <<<"${shared}" | tr '\n' ' ')"
  [ -z "${shared}" ]
}
