#!/usr/bin/env bats

setup() {
  load test_helper
  MAIN_WORKFLOW="${RS_SRC}/.github/workflows/main.yaml"
}

GATE_STEPS='.jobs | to_entries | map(select((.value.name // .key) == "gate")) | .[0].value.steps // []'

gate_fmt_runs() {
  local i n run
  n="$(yq "${GATE_STEPS} | length" "${MAIN_WORKFLOW}")"
  for ((i = 0; i < n; i++)); do
    run="$(yq "${GATE_STEPS} | .[${i}].run // \"\"" "${MAIN_WORKFLOW}")"
    if grep -qF -- 'cargo fmt --all --check' <<<"${run}"; then
      printf '%s\n' "${run}"
    fi
  done
}

@test "main.yaml gate job has a step that runs cargo fmt --all --check" {
  run gate_fmt_runs
  echo "gate fmt steps: ${output:-<none>}"
  [ -n "${output}" ]
}

@test "main.yaml gate runs cargo fmt --all --check in the devel image, as just lint does" {
  run gate_fmt_runs
  echo "gate fmt steps: ${output:-<none>}"
  [ -n "${output}" ]
  grep -qw -- 'devel' <<<"${output}"
}
