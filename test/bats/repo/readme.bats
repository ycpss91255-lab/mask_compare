#!/usr/bin/env bats

setup() {
  load test_helper
  README="${RS_SRC}/README.md"
  MT="${RS_SRC}/module.toml"
  PARAMS="${RS_SRC}/config/mask_compare.param.yaml"
  QOS_FIELDS=(reliability durability history depth)
}

port_types() {
  yq -p toml -oy '(.inputs + .outputs)[] | .port + " " + .type' "${MT}"
}

param_leaves() {
  yq '.["/**"].ros__parameters | .. | select(tag != "!!map") | path | .[2:] | join(".")' "${PARAMS}"
}

lines_with() {
  local recs w
  recs="$(cat "${README}")"
  for w in "$@"; do
    recs="$(grep -F -- "${w}" <<<"${recs}" || true)"
  done
  [[ -z "${recs}" ]] || echo "${recs}"
}

@test "README lists every module.toml port with its full type on one line" {
  local pairs port type missing=""
  pairs="$(port_types)"
  [ -n "${pairs}" ]
  while read -r port type; do
    [ -n "$(lines_with "\`${port}\`" "${type}")" ] || missing+=" ${port}(${type})"
  done <<<"${pairs}"
  echo "ports: [${pairs//$'\n'/; }] missing:${missing}"
  [ -z "${missing}" ]
}

@test "README names every leaf parameter of the param file outside qos.* in full" {
  local leaves p missing=""
  leaves="$(param_leaves | grep -v '^qos\.')"
  [ -n "${leaves}" ]
  for p in ${leaves}; do
    grep -qF -- "\`${p}\`" "${README}" || missing+=" ${p}"
  done
  echo "missing:${missing}"
  [ -z "${missing}" ]
}

@test "README covers the qos.* leaves with a qos.<direction>.<port>.<field> name and every field" {
  local f missing=""
  [ "$(param_leaves | grep -c '^qos\.')" -gt 0 ]
  grep -qE '`qos\.<[^>`]+>\.<[^>`]+>\.' "${README}" || missing+=" qos.<direction>.<port>.<field>"
  for f in "${QOS_FIELDS[@]}"; do
    param_leaves | grep -qE "^qos\.[^.]+\.[^.]+\.${f}\$" || { echo "param file has no qos.*.${f}"; false; }
    grep -qF -- "\`${f}\`" "${README}" || grep -qE "\`qos\.[^\`]*\.${f}\`" "${README}" || missing+=" ${f}"
  done
  echo "missing:${missing}"
  [ -z "${missing}" ]
}

@test "README explains the ONCE and CONTINUOUS modes" {
  local m missing=""
  for m in ONCE CONTINUOUS STOP; do
    grep -qF -- "${m}" "${README}" || missing+=" ${m}"
  done
  echo "missing:${missing}"
  [ -z "${missing}" ]
}

@test "README: masks of different sizes are not a failure at the node (published, overlap -1)" {
  local bad good
  bad="$(lines_with 尺寸不同 FAILED)"
  good="$(lines_with 尺寸不同 -1)"
  echo "size-mismatch lines with FAILED: [${bad}]"
  echo "size-mismatch lines with -1: [${good}]"
  [ -z "${bad}" ]
  [ -n "${good}" ]
}

@test "README: a FAILED detail names target or reference" {
  local found
  found="$(lines_with FAILED "\`target\`" "\`reference\`")"
  echo "FAILED lines naming target and reference: [${found}]"
  [ -n "${found}" ]
}

@test "README: skipped instances are listed in the DONE detail (done_with)" {
  local found
  found="$(lines_with DONE 跳過 done_with)"
  echo "DONE lines with 跳過 and done_with: [${found}]"
  [ -n "${found}" ]
}

@test "README has no outdated pending-decision or not-yet-connected wording" {
  local stale
  stale="$(grep -nE '待[^。]*定案|尚未接上' "${README}" || true)"
  echo "outdated lines: [${stale}]"
  [ -z "${stale}" ]
}
