#!/usr/bin/env bats
# Issue #1 (first slice): CI builds the same image as `just build`.
# base's build-worker does not read setup.toml; it only gets the build
# args passed in `with.build_args` (multi-line KEY=VALUE string). Without
# BASE_IMAGE there, CI builds FROM the Dockerfile default (ubuntu:24.04,
# not Humble) and the ROS 2 / Rust layers cannot install. So every
# build-worker call must pass BASE_IMAGE, with the same value as the
# `[[build.args]] key = "BASE_IMAGE"` entry in setup.toml.

setup() {
  load test_helper
}

BUILD_WORKER_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/build-worker\\.ya?ml@")))'

# BASE_IMAGE value from setup.toml [[build.args]].
setup_base_image() {
  yq -p toml -o yaml \
    '[.build.args[] | select(.key == "BASE_IMAGE") | .value] | .[0] // ""' \
    "${RS_SRC}/setup.toml"
}

# BASE_IMAGE values (one per line) in with.build_args of <job> in <file>.
job_base_images() {
  local f="$1" job="$2"
  yq ".jobs.\"${job}\".with.build_args // \"\" | split(\"\\n\") | map(trim)
      | map(select(test(\"^BASE_IMAGE=\"))) | map(sub(\"^BASE_IMAGE=\"; \"\")) | .[]" "${f}"
}

@test "setup.toml sets BASE_IMAGE in [[build.args]]" {
  run setup_base_image
  echo "setup.toml BASE_IMAGE=${output:-<unset>}"
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}

@test "every build-worker call passes BASE_IMAGE equal to setup.toml's" {
  local want f job got n
  want="$(setup_base_image)"
  [ -n "${want}" ]
  n=0
  while IFS= read -r f; do
    while IFS= read -r job; do
      n=$((n + 1))
      got="$(job_base_images "${f}" "${job}")"
      echo "${f}: job ${job}: BASE_IMAGE=${got:-<missing>} (setup.toml: ${want})"
      [ "$(grep -c . <<<"${got}")" -eq 1 ]
      [ "${got}" = "${want}" ]
    done < <(yq "${BUILD_WORKER_SEL} | .[].key" "${f}")
  done < <(rs_workflow_files)
  [ "${n}" -gt 0 ]
}
