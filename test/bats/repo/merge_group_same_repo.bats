#!/usr/bin/env bats
# ros_node-rs#1: the build must run in the merge queue. base's
# build-worker skips its build on a merge_group run unless the caller
# passes `merge_group_same_repo: 'true'` (its default is 'false'). Until
# base ships a reusable trust check (ycpss91255-lab/base#2592), one job,
# `merge-group-trust`, is the single place that value comes from: today
# it states 'true' outright, and every build-worker call reads it through
# `needs`, so switching to base's check later changes one job only.

setup() {
  load test_helper
}

MAIN="${RS_SRC}/.github/workflows/main.yaml"
TRUST_JOB='merge-group-trust'
WANT_EXPR="\${{ needs.${TRUST_JOB}.outputs.same_repo }}"
BUILD_WORKER_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/build-worker\\.ya?ml@")))'

# Collapse whitespace inside ${{ ... }} so `${{needs.x}}` == `${{ needs.x }}`.
norm_expr() {
  sed -E 's/\$\{\{[[:space:]]*/${{ /g; s/[[:space:]]*\}\}/ }}/g; s/^[[:space:]]+//; s/[[:space:]]+$//'
}

@test "(a) main.yaml has a '${TRUST_JOB}' job" {
  run yq -e ".jobs | has(\"${TRUST_JOB}\")" "${MAIN}"
  echo "jobs: $(yq '.jobs | keys | join(" ")' "${MAIN}")"
  [ "${status}" -eq 0 ]
}

@test "(a) '${TRUST_JOB}' declares outputs.same_repo" {
  run yq ".jobs.\"${TRUST_JOB}\".outputs.same_repo // \"\"" "${MAIN}"
  echo "outputs.same_repo=[${output:-<missing>}]"
  [ -n "${output}" ]
}

@test "(a) '${TRUST_JOB}' points at ycpss91255-lab/base#2592 (comment or text)" {
  # Every comment and string in the job, plus the comment on its key.
  run yq "[.jobs.\"${TRUST_JOB}\" | key | head_comment]
          + [.jobs.\"${TRUST_JOB}\" | .. | (head_comment, line_comment, foot_comment)]
          + [.jobs.\"${TRUST_JOB}\" | .. | key | select(. != null) | (head_comment, line_comment)]
          + [.jobs.\"${TRUST_JOB}\" | .. | select(tag == \"!!str\")]
          | map(select(. != \"\")) | .[]" "${MAIN}"
  echo "${output:-<no comments/text>}"
  [ "${status}" -eq 0 ]
  grep -Eq 'ycpss91255-lab/base#2592|github\.com/ycpss91255-lab/base/issues/2592' <<<"${output}"
}

@test "(a) every merge_group_same_repo in the workflows comes from '${TRUST_JOB}'" {
  local f vals v n=0
  while IFS= read -r f; do
    vals="$(yq '.. | select(tag == "!!map" and has("merge_group_same_repo")) | .merge_group_same_repo' "${f}")"
    while IFS= read -r v; do
      [ -n "${v}" ] || continue
      n=$((n + 1))
      v="$(norm_expr <<<"${v}")"
      echo "${f}: merge_group_same_repo=[${v}]"
      [ "${v}" = "${WANT_EXPR}" ]
    done <<<"${vals}"
  done < <(rs_workflow_files)
  echo "merge_group_same_repo inputs found: ${n}"
  [ "${n}" -gt 0 ]
}

@test "(b) every build-worker call needs '${TRUST_JOB}'" {
  local calls c needs
  calls="$(yq "${BUILD_WORKER_SEL} | .[].key" "${MAIN}")"
  [ -n "${calls}" ]
  for c in ${calls}; do
    # `needs:` may be a string or a list.
    needs="$(yq ".jobs.\"${c}\".needs // [] | ((select(tag == \"!!str\") | [.]), select(tag == \"!!seq\")) | .[]" "${MAIN}")"
    echo "${c}: needs=[${needs//$'\n'/ }]"
    grep -qx "${TRUST_JOB}" <<<"${needs}"
  done
}

@test "(b) every build-worker call passes merge_group_same_repo: ${WANT_EXPR}" {
  local calls c v
  calls="$(yq "${BUILD_WORKER_SEL} | .[].key" "${MAIN}")"
  [ -n "${calls}" ]
  for c in ${calls}; do
    v="$(yq ".jobs.\"${c}\".with.merge_group_same_repo // \"\"" "${MAIN}" | norm_expr)"
    echo "${c}: merge_group_same_repo=[${v:-<missing>}] want [${WANT_EXPR}]"
    [ "${v}" = "${WANT_EXPR}" ]
  done
}

@test "(c) when main.yaml listens to merge_group, '${TRUST_JOB}' outputs same_repo 'true'" {
  # Checked on the job's outputs.same_repo as a literal: the one value the
  # build-worker calls read, fully visible to a YAML parser. A value
  # produced by a step would need its shell (echo/printf, quoting, the
  # step's `if:`) parsed to be sure, which yq cannot do.
  local events v
  events="$(yq '.on | ((select(tag == "!!str") | .), (select(tag == "!!seq") | .[]), (select(tag == "!!map") | keys | .[]))' "${MAIN}")"
  echo "events: ${events//$'\n'/ }"
  if ! grep -qx merge_group <<<"${events}"; then
    skip "main.yaml does not listen to merge_group"
  fi
  v="$(yq ".jobs.\"${TRUST_JOB}\".outputs.same_repo // \"\"" "${MAIN}" | norm_expr)"
  echo "outputs.same_repo=[${v:-<missing>}]"
  [[ "${v}" == "true" || "${v}" == "\${{ 'true' }}" ]]
}
