#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=script/local/_compose.sh
source "$(dirname "${BASH_SOURCE[0]}")/_compose.sh"
cd "${repo_root}"

./script/build.sh test

rc=0
# shellcheck disable=SC2016
rs_compose_run test ro \
  -e RS_SRC=/src/mask_compare \
  -e RS_WS=/tmp/rs_ws \
  -e CARGO_NET_OFFLINE=true \
  -- 'exec bats --print-output-on-failure "$@" "${RS_SRC}/test/bats/unit"' \
  "$@" || rc=$?

rs_tools_bats() {
  local suite="$1"
  shift
  docker run --rm \
    -v "${repo_root}:/src/mask_compare:ro" \
    -e RS_SRC=/src/mask_compare \
    "$@" \
    "test-tools:$(cat .base/.version)" \
    bats --print-output-on-failure "${bats_args[@]}" "/src/mask_compare/${suite}"
}
bats_args=("$@")

rs_tools_bats test/bats/repo || rc=$?

docker_host="$(docker context inspect --format '{{.Endpoints.docker.Host}}')"
if [[ "${docker_host}" != unix://* ]]; then
  echo "test.sh: the image suite needs a unix-socket docker host, got ${docker_host}" >&2
  exit 1
fi
docker_sock="${docker_host#unix://}"
rs_env_generated() {
  sed -n "s/^$1=//p" .env.generated | tail -n 1
}
IMAGE_NAME="$(rs_env_generated IMAGE_NAME)" \
  DOCKER_HUB_USER="$(rs_env_generated DOCKER_HUB_USER)" \
  rs_tools_bats test/bats/image -v "${docker_sock}:/var/run/docker.sock" \
  -e IMAGE_NAME -e DOCKER_HUB_USER || rc=$?

exit "${rc}"
