#!/usr/bin/env bash
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

rs_compose_run() {
  local service="$1" mode="$2"
  shift 2
  local -a opts=()
  while (($# > 0)) && [[ "$1" != -- ]]; do
    opts+=("$1")
    shift
  done
  shift
  local snippet="$1"
  shift
  if [[ "${mode}" == ro ]]; then
    opts=(-e CARGO_TARGET_DIR=/tmp/target "${opts[@]}")
  fi
  docker compose --env-file "${repo_root}/.env.generated" --profile test \
    run --rm -T --no-deps \
    -v "${repo_root}:/src/mask_compare:${mode}" \
    -w /src/mask_compare \
    "${opts[@]}" \
    "${service}" \
    bash -c 'source "/opt/ros/${ROS_DISTRO}/setup.bash" && source /opt/interfaces/install/setup.bash && '"${snippet}" \
    bash "$@"
}
