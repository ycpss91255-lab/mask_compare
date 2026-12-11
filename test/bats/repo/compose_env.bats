#!/usr/bin/env bats

setup() {
  load test_helper
  DOCKER_ARGS="${BATS_TEST_TMPDIR}/docker.args"
}

compose_command() {
  (
    docker() { printf '%s\n' "$@" >"${DOCKER_ARGS}"; }
    # shellcheck source=script/local/_compose.sh
    source "${RS_SRC}/script/local/_compose.sh"
    rs_compose_run devel ro -- 'echo SNIPPET'
  )
  awk 'prev == "-c" { print; exit } { prev = $0 }' "${DOCKER_ARGS}"
}

offset_of() {
  local before="${1%%"$2"*}"
  if [[ "${before}" == "$1" ]]; then echo -1; else echo "${#before}"; fi
}

@test "rs_compose_run sources ROS, then /opt/interfaces/install, before the snippet" {
  local cmd ros iface snip
  cmd="$(compose_command)"
  echo "bash -c: ${cmd}"
  [ -n "${cmd}" ]
  ros="$(offset_of "${cmd}" '/opt/ros/${ROS_DISTRO}/setup.bash')"
  iface="$(offset_of "${cmd}" 'source /opt/interfaces/install/setup.bash')"
  snip="$(offset_of "${cmd}" 'echo SNIPPET')"
  echo "offsets: ros=${ros} interfaces=${iface} snippet=${snip}"
  [ "${ros}" -ge 0 ]
  [ "${iface}" -gt "${ros}" ]
  [ "${snip}" -gt "${iface}" ]
}
