#!/usr/bin/env bats
# mask_compare #1, ROS layer, cycle 1: the repo carries its own names, not
# the template's (test-tools image, repo mounted read-only).
#
# Package and crate names are unique across the system:
# <module>_core / <module>_ros, here mask_compare_core / mask_compare_ros.
# The template's generic names must not remain anywhere in the repo, except
# in .base/ (subtree, never edited here) and doc/node-spec.md (the shared
# node spec, kept as the template has it). Untracked build output and local
# files (.git, target, log, .cargo-home, .claude, generated .env*,
# compose.yaml) are not part of the repo and are skipped.

setup() {
  load test_helper
}

# The template's names, built from parts so this file does not match itself.
OLD_NAMES=("node""_ros" "node""_core")

@test "no template package/crate name (node + _ros, node + _core) left in the repo" {
  local hits="" n
  for n in "${OLD_NAMES[@]}"; do
    hits+="$(cd "${RS_SRC}" && grep -rIn --exclude-dir=.git --exclude-dir=.base \
      --exclude-dir=target --exclude-dir=log --exclude-dir=.cargo-home \
      --exclude-dir=.claude --exclude='.env*' --exclude=compose.yaml \
      -e "\\b${n}\\b" . | grep -vE '^(\./)?doc/node-spec\.md:' || true)"$'\n'
  done
  hits="$(sed '/^$/d' <<<"${hits}")"
  echo "occurrences:"
  echo "${hits:-<none>}"
  [ -z "${hits}" ]
}

@test "no template example node files (config/schema/launch of the template node) left" {
  local f left=""
  for f in config/ros_node.param.yaml schema/ros_node.schema.json launch/ros_node.launch.xml \
    ros/share/config/ros_node.param.yaml; do
    [ ! -e "${RS_SRC}/${f}" ] && [ ! -L "${RS_SRC}/${f}" ] || left+="${f} "
  done
  echo "left: [${left}]"
  [ -z "${left}" ]
}

@test "setup.toml pins the image name to mask_compare" {
  run grep -c 'rule = "string:mask_compare"' "${RS_SRC}/setup.toml"
  echo "count=${output}"
  [ "${output}" -ge 1 ]
}

@test "main.yaml: image_name and archive_name_prefix are mask_compare" {
  local wf="${RS_SRC}/.github/workflows/main.yaml" images prefixes
  images="$(yq '[.jobs[].with.image_name | select(. != null)] | .[]' "${wf}")"
  prefixes="$(yq '[.jobs[].with.archive_name_prefix | select(. != null)] | .[]' "${wf}")"
  echo "image_name: [${images}] archive_name_prefix: [${prefixes}]"
  [ -n "${images}" ] && [ -n "${prefixes}" ]
  [ -z "$(grep -vx mask_compare <<<"${images}" || true)" ]
  [ -z "$(grep -vx mask_compare <<<"${prefixes}" || true)" ]
}

@test "no workflow publishes the template's rust-base image (no publish-rust-base job)" {
  local f jobs
  while IFS= read -r f; do
    jobs="$(yq '.jobs | keys | .[]' "${f}")"
    echo "${f}: ${jobs//$'\n'/ }"
    ! grep -qx publish-rust-base <<<"${jobs}" || return 1
  done < <(rs_workflow_files)
}
