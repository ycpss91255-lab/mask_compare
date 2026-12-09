#!/usr/bin/env bats
# Issue #1 (first slice) + ycpss91255-lab/.github#77: the required status
# check is named `gate`, and it is written down in the repo -- a workflow
# job whose check name is exactly `gate` -- and that workflow listens to
# `merge_group` so the merge queue can run it.
#
# Check name of a job = its `name:` if set, else its job id. A job that
# calls a reusable workflow (`uses:`) reports as "<name> / <inner job>"
# and a matrix job as "<name> (<values>)", so neither yields a check
# named exactly `gate`.

setup() {
  load test_helper
}

# Workflow files that define a job whose check name is exactly `gate`.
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
    # `on:` may be a string, a list or a map.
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
