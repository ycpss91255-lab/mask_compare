#!/usr/bin/env bats

setup() {
  load test_helper
  DF="${RS_SRC}/Dockerfile"
  MAIN="${RS_SRC}/.github/workflows/main.yaml"
  WORKER_DIR="${RS_SRC}/.base/script/ci/build_worker"
}

BUILD_WORKER_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/build-worker\\.ya?ml@")))'
TOOLCHAIN_STAGES=(sys interfaces rust-base devel-base devel devel-test builder)

stage_parents() {
  awk 'toupper($1) == "FROM" {
         n = 2; while ($n ~ /^--/) n++
         if (toupper($(n + 1)) == "AS") print $(n + 2), $n
       }' "$1"
}

stage_chain() {
  local df="$1" s="$2" stages
  stages="$(stage_parents "${df}")"
  while awk -v s="${s}" '$1 == s {f = 1} END {exit !f}' <<<"${stages}"; do
    echo "${s}"
    s="$(awk -v s="${s}" '$1 == s {print $2}' <<<"${stages}")"
  done
}

stage_root() {
  local df="$1" s="$2" stages
  stages="$(stage_parents "${df}")"
  while awk -v s="${s}" '$1 == s {f = 1} END {exit !f}' <<<"${stages}"; do
    s="$(awk -v s="${s}" '$1 == s {print $2}' <<<"${stages}")"
  done
  echo "${s}"
}

stage_body() {
  awk -v s="$2" '
    /^[[:space:]]*#/ { next }
    {
      line = cont $0
      if (sub(/\\[[:space:]]*$/, "", line)) { cont = line " "; next }
      cont = ""
      if (toupper($1) == "FROM") { n = 2; while ($n ~ /^--/) n++; cur = (toupper($(n + 1)) == "AS") ? $(n + 2) : ""; next }
      if (cur == s) print line
    }' "$1"
}

chain_body() {
  local df="$1" s
  while read -r s; do
    stage_body "${df}" "${s}"
  done < <(stage_chain "${df}" "$2")
}

global_arg_default() {
  awk -v k="$2" '
    toupper($1) == "FROM" { exit }
    toupper($1) == "ARG" {
      a = $2; sub(/^[^=]*=/, "", a)
      split($2, kv, "=")
      if (kv[1] == k && $2 ~ /=/) { gsub(/"/, "", a); print a; exit }
    }' "$1"
}

check_runtime_layout() {
  local df="$1" roster chain s root
  roster="$(DOCKERFILE="${df}" bash "${WORKER_DIR}/stage_names.sh")" || return 1
  grep -qx runtime <<<"${roster}" || { echo "${df}: no runtime stage"; return 1; }
  grep -qx runtime-test <<<"${roster}" || { echo "${df}: no runtime-test stage"; return 1; }
  chain="$(stage_chain "${df}" runtime)"
  echo "runtime chain: ${chain//$'\n'/ <- }"
  for s in "${TOOLCHAIN_STAGES[@]}"; do
    if grep -qx "${s}" <<<"${chain}"; then
      echo "${df}: runtime is built on ${s}"
      return 1
    fi
  done
  root="$(stage_root "${df}" runtime)"
  echo "runtime root image: ${root}"
  [ "${root}" = '${RUNTIME_IMAGE}' ] || { echo "${df}: runtime chain does not start FROM \${RUNTIME_IMAGE}"; return 1; }
  chain_body "${df}" runtime | grep -qE '^COPY .*--from=builder ' ||
    { echo "${df}: runtime does not COPY --from=builder"; return 1; }
  [ "$(awk '$1 == "runtime-test" {print $2}' <<<"$(stage_parents "${df}")")" = runtime ] ||
    { echo "${df}: runtime-test is not FROM runtime"; return 1; }
  stage_body "${df}" runtime-test | grep -qE '^COPY .*test/bats/smoke/runtime-test/' ||
    { echo "${df}: runtime-test does not COPY test/bats/smoke/runtime-test/"; return 1; }
  stage_body "${df}" runtime-test | grep -qE '^COPY .*test/package_names\.sh .*/smoke_test/' ||
    { echo "${df}: runtime-test does not COPY test/package_names.sh into /smoke_test/"; return 1; }
  stage_body "${df}" runtime-test | grep -qE '^RUN .*bats ' ||
    { echo "${df}: runtime-test does not RUN bats"; return 1; }
}

fixture() {
  local f="${BATS_TEST_TMPDIR}/$1.Dockerfile"
  shift
  printf '%s\n' 'ARG RUNTIME_IMAGE="ros:humble-ros-core"' 'FROM ubuntu AS sys' 'FROM sys AS rust-base' \
    'FROM rust-base AS devel-base' 'FROM devel-base AS builder' 'FROM builder AS devel' "$@" >"${f}"
  echo "${f}"
}

GOOD_RUNTIME=('FROM ${RUNTIME_IMAGE} AS runtime-base' 'FROM runtime-base AS runtime' 'COPY --from=builder /build_ws/install /opt/app/install')
GOOD_TEST=('FROM runtime AS runtime-test' 'COPY test/bats/smoke/runtime-test/ /smoke_test/' 'COPY test/package_names.sh /smoke_test/' 'RUN bats /smoke_test/')

setup_build_arg() {
  yq -p toml -o yaml "[.build.args[] | select(.key == \"$1\") | .value] | .[0] // \"\"" "${RS_SRC}/setup.toml"
}

job_build_arg() {
  yq ".jobs.\"$1\".with.build_args // \"\" | split(\"\\n\") | map(trim)
      | map(select(test(\"^$2=\"))) | map(sub(\"^$2=\"; \"\")) | .[0] // \"\"" "${MAIN}"
}

@test "Dockerfile has runtime and runtime-test stages; runtime starts FROM \${RUNTIME_IMAGE}, off the toolchain stages" {
  run check_runtime_layout "${DF}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "the runtime layout check accepts runtime-base FROM \${RUNTIME_IMAGE}" {
  run check_runtime_layout "$(fixture good "${GOOD_RUNTIME[@]}" "${GOOD_TEST[@]}")"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "the runtime layout check rejects broken layouts" {
  local name
  declare -A cases=(
    [no_runtime_test]='FROM ${RUNTIME_IMAGE} AS runtime|COPY --from=builder /i /opt/app/install'
    [runtime_from_devel]='FROM devel AS runtime|COPY --from=builder /i /opt/app/install'
    [runtime_from_rust_base]='FROM rust-base AS runtime|COPY --from=builder /i /opt/app/install'
    [runtime_from_builder]='FROM builder AS runtime'
    [runtime_from_base_image]='FROM ${BASE_IMAGE} AS runtime|COPY --from=builder /i /opt/app/install'
    [runtime_without_install]='FROM ${RUNTIME_IMAGE} AS runtime'
    [test_not_from_runtime]='FROM ${RUNTIME_IMAGE} AS runtime|COPY --from=builder /i /opt/app/install|FROM ubuntu AS runtime-test|COPY test/bats/smoke/runtime-test/ /smoke_test/|COPY test/package_names.sh /smoke_test/|RUN bats /smoke_test/'
    [test_without_suite]='FROM ${RUNTIME_IMAGE} AS runtime|COPY --from=builder /i /opt/app/install|FROM runtime AS runtime-test|COPY test/package_names.sh /smoke_test/|RUN bats /smoke_test/'
    [test_without_names]='FROM ${RUNTIME_IMAGE} AS runtime|COPY --from=builder /i /opt/app/install|FROM runtime AS runtime-test|COPY test/bats/smoke/runtime-test/ /smoke_test/|RUN bats /smoke_test/'
    [test_without_bats]='FROM ${RUNTIME_IMAGE} AS runtime|COPY --from=builder /i /opt/app/install|FROM runtime AS runtime-test|COPY test/bats/smoke/runtime-test/ /smoke_test/|COPY test/package_names.sh /smoke_test/|RUN true'
    [only_commented]='# FROM ${RUNTIME_IMAGE} AS runtime|# FROM runtime AS runtime-test'
  )
  for name in "${!cases[@]}"; do
    IFS='|' read -r -a lines <<<"${cases[${name}]}"
    [[ "${name}" == runtime_* ]] && lines+=("${GOOD_TEST[@]}")
    run check_runtime_layout "$(fixture "${name}" "${lines[@]}")"
    echo "${name}: ${output}"
    [ "${status}" -ne 0 ] || { echo "${name}: accepted"; return 1; }
  done
}

@test "Dockerfile declares ARG RUNTIME_IMAGE before the first FROM, defaulting to a ros:<distro>-ros-core image" {
  run global_arg_default "${DF}" RUNTIME_IMAGE
  echo "RUNTIME_IMAGE default: ${output:-<none>}"
  [ "${status}" -eq 0 ]
  [[ "${output}" =~ ^ros:[a-z]+-ros-core$ ]]
}

@test "setup.toml builds runtime from the Humble ros-core image" {
  local base rt
  base="$(setup_build_arg BASE_IMAGE)"
  rt="$(setup_build_arg RUNTIME_IMAGE)"
  echo "setup.toml BASE_IMAGE=${base} -> RUNTIME_IMAGE=${rt:-<none>}"
  [ "${rt}" = "ros:humble-ros-core" ]
}

@test "every build-worker call builds runtime from the Humble ros-core image" {
  local job base rt n=0
  while IFS= read -r job; do
    n=$((n + 1))
    base="$(job_build_arg "${job}" BASE_IMAGE)"
    rt="$(job_build_arg "${job}" RUNTIME_IMAGE)"
    echo "job ${job}: BASE_IMAGE=${base} -> RUNTIME_IMAGE=${rt:-<none>}"
    [ "${rt}" = "ros:humble-ros-core" ]
  done < <(yq "${BUILD_WORKER_SEL} | .[].key" "${MAIN}")
  [ "${n}" -gt 0 ]
}

@test "every build-worker call builds and tests runtime-test" {
  local job req got n=0
  while IFS= read -r job; do
    n=$((n + 1))
    req="$(yq ".jobs.\"${job}\".with.build_runtime // \"\"" "${MAIN}")"
    got="$(DOCKERFILE="${DF}" BUILD_RUNTIME="${req}" bash "${WORKER_DIR}/runtime_stages.sh")" || return 1
    echo "job ${job}: build_runtime=[${req}] -> ${got}"
    [ "${got}" = true ] || return 1
  done < <(yq "${BUILD_WORKER_SEL} | .[].key" "${MAIN}")
  [ "${n}" -gt 0 ]
}

@test "README explains the runtime image and that RUNTIME_IMAGE and BASE_IMAGE change together" {
  run grep -nE 'RUNTIME_IMAGE.*BASE_IMAGE|BASE_IMAGE.*RUNTIME_IMAGE' "${RS_SRC}/README.md"
  echo "${output:-<no line naming both>}"
  [ "${status}" -eq 0 ]
  run grep -nE 'runtime-test' "${RS_SRC}/README.md"
  echo "${output:-<no runtime-test>}"
  [ "${status}" -eq 0 ]
}
