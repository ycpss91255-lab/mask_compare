#!/usr/bin/env bats
# The container commands of `just build` / `just lint` (and the unit suite
# of `just test`) run through rs_compose_run in script/local/_compose.sh.
# Their environment must have ROS and then the interface packages built
# into the image (/opt/interfaces/install, from interfaces.repos), so
# cargo sees the generated vision_interfaces crate there too.
#
# No Docker here: `docker` is a shell function that records its
# arguments; the spec inspects the `bash -c` command it was handed.

setup() {
  load test_helper
  DOCKER_ARGS="${BATS_TEST_TMPDIR}/docker.args"
}

# Runs rs_compose_run devel ro -- <snippet> with the stub docker; prints
# the command string given to the container's `bash -c`.
compose_command() {
  (
    docker() { printf '%s\n' "$@" >"${DOCKER_ARGS}"; }
    # shellcheck source=script/local/_compose.sh
    source "${RS_SRC}/script/local/_compose.sh"
    rs_compose_run devel ro -- 'echo SNIPPET'
  )
  awk 'prev == "-c" { print; exit } { prev = $0 }' "${DOCKER_ARGS}"
}

# Byte offset of <needle> in <haystack> (-1 if absent).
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
