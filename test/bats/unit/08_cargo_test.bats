#!/usr/bin/env bats

setup_file() {
  load test_helper
  local src rc=0
  src="$(rs_stage_src)"
  cargo test --workspace --locked --manifest-path "${src}/Cargo.toml" \
    >"${RS_WS}/cargo_test.log" 2>&1 || rc=$?
  echo "${rc}" >"${RS_WS}/cargo_test.status"
  rc=0
  cargo test -p mask_compare_core --locked --manifest-path "${src}/Cargo.toml" \
    >"${RS_WS}/core_test.log" 2>&1 || rc=$?
  echo "${rc}" >"${RS_WS}/core_test.status"
}

setup() {
  load test_helper
  LOG="${RS_WS}/cargo_test.log"
}

@test "cargo test --workspace --locked passes (offline)" {
  local rc
  rc="$(cat "${RS_WS}/cargo_test.status")"
  echo "exit=${rc}"
  [ "${rc}" -eq 0 ] || { tail -n 80 "${LOG}"; false; }
}

@test "cargo test ran mask_compare_ros library unit tests (more than 0 passed)" {
  local passed
  passed="$(awk '
    /^ *Running / { cur = ($0 ~ /unittests src\/lib\.rs/ && $0 ~ /\/mask_compare_ros-[0-9a-f]+\)/) }
    cur && /^test result:/ {
      for (i = 1; i <= NF; i++) if ($(i + 1) == "passed;") { print $i; exit }
    }
  ' "${LOG}")"
  echo "mask_compare_ros lib tests passed: [${passed}]"
  [ -n "${passed}" ] || { echo "no mask_compare_ros lib test result in the log:"; grep -E '^ *Running |^test result:' "${LOG}"; false; }
  [ "${passed}" -gt 0 ]
}

@test "cargo test ran mask_compare_core tests (more than 0 passed, none failed)" {
  local rc passed failed
  rc="$(cat "${RS_WS}/core_test.status")"
  read -r passed failed < <(awk '
    /^test result:/ {
      for (i = 1; i <= NF; i++) {
        if ($(i + 1) == "passed;") p += $i
        if ($(i + 1) == "failed;") f += $i
      }
    }
    END { print p + 0, f + 0 }
  ' "${RS_WS}/core_test.log")
  echo "# mask_compare_core: ${passed} passed, ${failed} failed (exit ${rc})" >&3
  [ "${rc}" -eq 0 ] || { tail -n 80 "${RS_WS}/core_test.log"; false; }
  [ "${failed}" -eq 0 ]
  [ "${passed}" -gt 0 ]
}

@test "cargo test ran every mask_compare_ros integration test file (ros/tests/*.rs, more than 0 passed each)" {
  local f name passed total=0 missing=()
  for f in "${RS_SRC}"/ros/tests/*.rs; do
    name="$(basename "${f}")"
    passed="$(awk -v want="tests/${name}" '
      /^ *Running / { cur = ($2 == want) }
      cur && /^test result:/ {
        for (i = 1; i <= NF; i++) if ($(i + 1) == "passed;") { print $i; exit }
      }
    ' "${LOG}")"
    echo "ros/tests/${name}: [${passed}] passed"
    if [ -z "${passed}" ] || [ "${passed}" -eq 0 ]; then
      missing+=("${name}")
    else
      total=$((total + passed))
    fi
  done
  echo "# mask_compare_ros integration tests: ${total} passed" >&3
  [ "${#missing[@]}" -eq 0 ] || { echo "no passing tests from: ${missing[*]}"; grep -E '^ *Running |^test result:' "${LOG}"; false; }
}
