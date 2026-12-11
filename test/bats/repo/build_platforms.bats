#!/usr/bin/env bats

setup() {
  load test_helper
}

BUILD_WORKER_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/build-worker\\.ya?ml@")))'

build_worker_jobs() {
  local f
  while IFS= read -r f; do
    yq "${BUILD_WORKER_SEL} | .[].key" "${f}" | sed "s|^|${f}:|"
  done < <(rs_workflow_files)
}

@test "a workflow job calls base's build-worker" {
  run build_worker_jobs
  echo "build-worker callers: ${output:-<none>}"
  [ -n "${output}" ]
}

@test "every build-worker call builds linux/amd64 and linux/arm64" {
  run build_worker_jobs
  [ -n "${output}" ]
  local f job platforms
  while IFS= read -r f; do
    while IFS= read -r job; do
      platforms="$(yq -o=json -I=0 \
        ".jobs.\"${job}\".with.platforms // \"\" | split(\",\") | map(trim) | map(select(. != \"\"))" "${f}")"
      echo "${f}: job ${job}: platforms=${platforms}"
      yq -e ".jobs.\"${job}\".with.platforms // \"\" | split(\",\") | map(trim)
             | (any_c(. == \"linux/amd64\") and any_c(. == \"linux/arm64\"))" "${f}"
    done < <(yq "${BUILD_WORKER_SEL} | .[].key" "${f}")
  done < <(rs_workflow_files)
}
