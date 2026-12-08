#!/usr/bin/env bash
# Shared by test.sh / lint.sh / build.sh: run a bash snippet in a compose
# service of this repo, with the repo mounted at /src/mask_compare and the
# ROS environment and then the interface packages (/opt/interfaces/install,
# built from interfaces.repos) sourced.
#
#   rs_compose_run <service> <ro|rw> [docker run opts...] -- <snippet> [args...]
#
# <args> reach <snippet> as "$@" (no re-quoting). ro mounts read-only and
# points CARGO_TARGET_DIR at /tmp/target (target/ cannot live on the
# mount); rw is for `just build`, whose cargo output lands in <repo>/target/.

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

rs_compose_run() {
  local service="$1" mode="$2"
  shift 2
  local -a opts=()
  while (($# > 0)) && [[ "$1" != -- ]]; do
    opts+=("$1")
    shift
  done
  shift # --
  local snippet="$1"
  shift
  if [[ "${mode}" == ro ]]; then
    opts=(-e CARGO_TARGET_DIR=/tmp/target "${opts[@]}")
  fi
  # compose needs the values build.sh (re)wrote to .env.generated
  # (IMAGE_NAME, PRIVILEGED, ...); base wrappers source the same file.
  # --profile test makes the `test` service runnable; it is inert for devel.
  docker compose --env-file "${repo_root}/.env.generated" --profile test \
    run --rm -T --no-deps \
    -v "${repo_root}:/src/mask_compare:${mode}" \
    -w /src/mask_compare \
    "${opts[@]}" \
    "${service}" \
    bash -c 'source "/opt/ros/${ROS_DISTRO}/setup.bash" && source /opt/interfaces/install/setup.bash && '"${snippet}" \
    bash "$@"
}
