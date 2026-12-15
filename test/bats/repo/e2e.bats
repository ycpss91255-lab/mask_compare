#!/usr/bin/env bats

setup() {
  load test_helper
}

@test "e2e is a top-level recipe defined in justfile.local" {
  grep -Eq '^e2e[[:space:]]*:' "${RS_SRC}/script/local/justfile.local"
  rs_just_recipes | grep -Fx e2e
}

@test "e2e has a scenario input" {
  [ -s "${RS_SRC}/example/scenario.json" ]
}

@test "e2e has expected results" {
  [ -s "${RS_SRC}/example/expected.json" ]
}

compare_results() {
  local actual="${BATS_TEST_TMPDIR}/actual.json"
  cat >"${actual}" <<JSON
{
  "ready": true,
  "results": [
    {"request_id": "normal", "comparisons": [{
      "centroid_dx": $1, "centroid_dy": 0.0, "centroid_distance": 3.0,
      "boundary_hausdorff": 3.0, "boundary_gap": 2.0,
      "non_overlap_pixels": 8, "overlap_pixels": 0, "a_pixels": 4, "b_pixels": 4
    }]}
  ],
  "statuses": [
    {"request_id": "normal", "step": "mask_compare", "state": "STARTED", "detail": ""},
    {"request_id": "normal", "step": "mask_compare", "state": "DONE", "detail": ""},
    {"request_id": "skipped", "step": "mask_compare", "state": "STARTED", "detail": ""},
    {"request_id": "skipped", "step": "mask_compare", "state": "FAILED", "detail": "input 'reference' missing"}
  ]
}
JSON
  run timeout --kill-after=2 10 python3 "${RS_SRC}/script/local/e2e_compare.py" \
    "${actual}" "${RS_SRC}/example/expected.json"
  echo "${output}"
}

@test "e2e comparison fails on a wrong centroid_dx" {
  compare_results 9.0
  [ "${status}" -ne 0 ]
  [ "${lines[-1]}" = "E2E FAIL" ]
}

@test "e2e comparison passes on matching results and statuses" {
  compare_results 3.0
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = "E2E PASS" ]
}

@test "e2e parameters match the node defaults" {
  cmp "${RS_SRC}/example/mask_compare.param.yaml" "${RS_SRC}/config/mask_compare.param.yaml"
}

@test "e2e bounds colcon build with timeout and kill-after" {
  grep -Eq '^timeout .*--kill-after[= ]+[^ ]+ [^ ]+ colcon build ' "${RS_SRC}/script/local/e2e_node.sh"
}

check_driver_failure() {
  cd "${BATS_TEST_TMPDIR}" || return 1
  mkdir -p script/local bin core ros config schema launch
  touch Cargo.toml Cargo.lock
  cp "${RS_SRC}"/script/local/e2e{,_node}.sh script/local/
  printf '#!/bin/sh\nexit 0\n' >script/build.sh
  cat >script/local/_compose.sh <<'SH'
repo_root="$PWD"
rs_compose_run() {
  bash script/local/e2e_node.sh
}
SH
  printf '#!/bin/sh\nmkdir install && touch install/setup.bash\n' >bin/colcon
  printf '#!/bin/sh\necho node-diagnostic && touch started\n' >bin/ros2
  cat >bin/python3 <<'SH'
#!/bin/sh
while [ ! -f started ]; do sleep 0.01; done
exit "$DRIVER_RC"
SH
  chmod +x bin/* script/build.sh
  run timeout --kill-after=2 10 env PATH="$PWD/bin:$PATH" DRIVER_RC="$1" TMPDIR="$PWD" bash script/local/e2e.sh
  echo "${output}"
  [ "${status}" -ne 0 ]
  [[ "${lines[0]}" == *mc_tools.py*"$2"* ]]
  [ "${lines[1]}" = node-diagnostic ]
  [ "${lines[-1]}" = "E2E FAIL" ]
}

@test "e2e reports driver timeout and node diagnostics before failing" {
  check_driver_failure 124 逾時
}

@test "e2e reports driver failure and node diagnostics before failing" {
  check_driver_failure 2 失敗
}
