#!/usr/bin/env bats

setup() {
  load test_helper
}

gate_workflows() {
  local f
  while IFS= read -r f; do
    if yq -e '.jobs | to_entries | map(select((.value.name // .key) == "gate")) | length > 0' \
      "${f}" >/dev/null 2>&1; then
      echo "${f}"
    fi
  done < <(rs_workflow_files)
}

@test "workflow files exist and parse as YAML" {
  run rs_workflow_files
  echo "${output}"
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e '.jobs' "${f}" >/dev/null
  done
}

@test "a workflow defines a job whose check name is 'gate'" {
  run gate_workflows
  echo "workflows with a gate job: ${output:-<none>}"
  [ -n "${output}" ]
}

@test "the gate job reports a check named exactly 'gate' (no reusable call, no matrix)" {
  run gate_workflows
  echo "workflows with a gate job: ${output:-<none>}"
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e '.jobs | to_entries | map(select((.value.name // .key) == "gate")) | .[0].value
           | (has("uses") | not) and (has("strategy") | not)' "${f}"
  done
}

@test "the workflow with the gate job listens to merge_group" {
  run gate_workflows
  echo "workflows with a gate job: ${output:-<none>}"
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e '.on | (
             (tag == "!!str" and . == "merge_group") or
             (tag == "!!seq" and any_c(. == "merge_group")) or
             (tag == "!!map" and has("merge_group"))
           )' "${f}"
  done
}

@test "the gate job runs on pull_request too" {
  run gate_workflows
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e '.on | (
             (tag == "!!str" and . == "pull_request") or
             (tag == "!!seq" and any_c(. == "pull_request")) or
             (tag == "!!map" and has("pull_request"))
           )' "${f}"
  done
}
