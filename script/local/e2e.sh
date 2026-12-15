#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_compose.sh"
cd "${repo_root}"

if ! build_log="$(./script/build.sh test 2>&1)"; then
  echo "${build_log}" >&2
  echo 'E2E FAIL'
  exit 1
fi

if ! output="$(rs_compose_run test ro -e CARGO_NET_OFFLINE=true -- 'exec bash script/local/e2e_node.sh')"; then
  echo "${output}"
  [[ "${output}" == *'E2E FAIL' ]] || echo 'E2E FAIL'
  exit 1
fi
echo "${output}"
