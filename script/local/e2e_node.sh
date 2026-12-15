#!/usr/bin/env bash
set -eo pipefail
src="$PWD"
ws="$(mktemp -d)"
mkdir "${ws}/src"
cp -a Cargo.toml Cargo.lock core ros config schema launch "${ws}/src/"
cd "${ws}"
timeout --kill-after=10 600 colcon build --base-paths src --packages-up-to mask_compare_ros >build.log 2>&1 || {
  tail -60 build.log >&2
  exit 1
}
source install/setup.bash
export ROS_DOMAIN_ID=7 ROS_LOCALHOST_ONLY=1
timeout --signal=INT --kill-after=5 100 ros2 run mask_compare_ros mask_compare \
  --ros-args -r __ns:=/e2e --params-file "${src}/example/mask_compare.param.yaml" >node.log 2>&1 &
node=$!
trap 'kill -INT "${node}" 2>/dev/null || true; wait "${node}" || true' EXIT
timeout --kill-after=5 90 python3 "${src}/test/fixtures/mc_tools.py" \
  "${src}/example/scenario.json" >actual.json || {
  rc=$?
  case "${rc}" in
    124|137) echo "mc_tools.py 逾時或遭強制終止（結束碼 ${rc}）" >&2 ;;
    *) echo "mc_tools.py 執行失敗（結束碼 ${rc}）" >&2 ;;
  esac
  tail -40 node.log >&2
  echo "E2E FAIL"
  exit "${rc}"
}
timeout --kill-after=2 10 python3 "${src}/script/local/e2e_compare.py" \
  actual.json "${src}/example/expected.json" || {
  tail -40 node.log >&2
  exit 1
}
