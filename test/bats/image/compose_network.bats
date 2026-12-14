#!/usr/bin/env bats

load test_helper

setup_file() {
  RS_GEN_DIR="${BATS_FILE_TMPDIR}/repo"
  export RS_GEN_DIR
  mkdir -p "${RS_GEN_DIR}"
  tar -C "${RS_SRC}" \
    --exclude=./.git --exclude=./target --exclude=./log \
    --exclude=./setup.local.toml --exclude=./compose.yaml \
    --exclude=./.env --exclude=./.env.generated --exclude=./.env.local \
    -cf - . | tar -C "${RS_GEN_DIR}" -xf -
  local rc=0
  (cd "${RS_GEN_DIR}" && ./script/setup.sh apply) >"${BATS_FILE_TMPDIR}/setup.log" 2>&1 || rc=$?
  echo "${rc}" >"${BATS_FILE_TMPDIR}/setup.status"
}

rs_compose_network_mode() {
  docker compose --project-directory "${RS_GEN_DIR}" \
    -f "${RS_GEN_DIR}/compose.yaml" \
    --env-file "${RS_GEN_DIR}/.env.generated" --profile test \
    config --format json |
    yq -p json -r ".services.\"$1\".network_mode"
}

@test "base setup.sh apply generates compose.yaml from setup.toml" {
  run cat "${BATS_FILE_TMPDIR}/setup.status"
  [ "${output}" = "0" ] || { tail -40 "${BATS_FILE_TMPDIR}/setup.log"; false; }
  [ -f "${RS_GEN_DIR}/compose.yaml" ]
}

@test "generated compose.yaml: test service network_mode is bridge" {
  run rs_compose_network_mode test
  echo "test network_mode=${output} want bridge"
  [ "${status}" -eq 0 ]
  [ "${output}" = "bridge" ]
}

@test "generated compose.yaml: devel service network_mode stays host" {
  run rs_compose_network_mode devel
  echo "devel network_mode=${output} want host"
  [ "${status}" -eq 0 ]
  [ "${output}" = "host" ]
}
