#!/usr/bin/env bash
# `just test`: everything runs in Docker, nothing is built on the host.
#   1. build the devel-test image (ROS 2 Humble + Rust + bats, base build.sh)
#   2. test/bats/unit/ in that image, repo mounted read-only; the specs
#      stage the workspace and build fixtures in a scratch dir in the
#      container. Cargo runs offline: the image pre-fetched the crates.
#   3. test/bats/repo/ (justfile, CI workflow) in the test-tools image.
#   4. test/bats/image/ in the test-tools image with the host Docker
#      socket: the specs build the devel stage (with a foreign host user)
#      and inspect it. Images are tagged
#      mask_compare-spec:* locally, never pushed. One spec needs network
#      (crates.io).
# Extra args are passed to bats, e.g. `just test --filter gate`.
set -euo pipefail
# shellcheck source=script/local/_compose.sh
source "$(dirname "${BASH_SOURCE[0]}")/_compose.sh"
cd "${repo_root}"

./script/build.sh test

rc=0
# shellcheck disable=SC2016 # expanded in the container, not here
rs_compose_run test ro \
  -e RS_SRC=/src/mask_compare \
  -e RS_WS=/tmp/rs_ws \
  -e CARGO_NET_OFFLINE=true \
  -- 'exec bats --print-output-on-failure "$@" "${RS_SRC}/test/bats/unit"' \
  "$@" || rc=$?

# The test-tools image (build.sh tags it with the base version) runs the
# repo and image suites: rs_tools_bats <suite dir> [docker run opts...]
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

# The image specs drive the host daemon: mount the socket of the active
# docker context (DOCKER_HOST, rootless, ...), not a fixed path.
docker_host="$(docker context inspect --format '{{.Endpoints.docker.Host}}')"
if [[ "${docker_host}" != unix://* ]]; then
  echo "test.sh: the image suite needs a unix-socket docker host, got ${docker_host}" >&2
  exit 1
fi
docker_sock="${docker_host#unix://}"
rs_tools_bats test/bats/image -v "${docker_sock}:/var/run/docker.sock" || rc=$?

exit "${rc}"
