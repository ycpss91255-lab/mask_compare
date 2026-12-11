#!/usr/bin/env bats

setup() {
  load test_helper
  MAIN_WORKFLOW="${RS_SRC}/.github/workflows/main.yaml"
}

GATE_STEPS='.jobs | to_entries | map(select((.value.name // .key) == "gate")) | .[0].value.steps // []'

gate_clippy_runs() {
  local i n run
  n="$(yq "${GATE_STEPS} | length" "${MAIN_WORKFLOW}")"
  for ((i = 0; i < n; i++)); do
    run="$(yq "${GATE_STEPS} | .[${i}].run // \"\"" "${MAIN_WORKFLOW}")"
    if grep -qF -- 'cargo clippy --workspace --all-targets --locked -- -D warnings' <<<"${run}"; then
      printf '%s\n' "${run}"
    fi
  done
}

@test "main.yaml gate job has a step that runs cargo clippy --workspace --all-targets --locked -- -D warnings" {
  run gate_clippy_runs
  echo "gate clippy steps: ${output:-<none>}"
  [ -n "${output}" ]
}

@test "main.yaml gate runs cargo clippy -D warnings in the devel image, as just lint does" {
  run gate_clippy_runs
  echo "gate clippy steps: ${output:-<none>}"
  [ -n "${output}" ]
  grep -qw -- 'devel' <<<"${output}"
}
