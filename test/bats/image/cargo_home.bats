#!/usr/bin/env bats

load test_helper

DEVEL_TAG="${RS_SPEC_REPO}:devel-foreign-host"

setup_file() {
  rs_build_once devel "${DEVEL_TAG}" \
    --build-arg USER_NAME=hostperson --build-arg USER_GROUP=hostperson \
    --build-arg USER_UID=4321 --build-arg USER_GID=4321
}

cargo_home_stat() {
  # shellcheck disable=SC2016
  rs_in "$1" -- 'stat -c "%U %a" "${CARGO_HOME}/'"$2"'"'
}

as_4242() {
  rs_in "$1" --user 4242:4242 -e HOME=/tmp -- "$2"
}

@test "devel: ENV CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=fallback" {
  run docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "${DEVEL_TAG}"
  echo "${output}" | grep -i cargo || true
  [ "${status}" -eq 0 ]
  grep -qx 'CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=fallback' <<<"${output}"
}

check_top_owned_755() {
  run cargo_home_stat "$1" .
  echo "CARGO_HOME: ${output}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "root 755" ]
}

# shellcheck disable=SC2016
TOP_WRITES='
  # { ...; } 2>/dev/null: a failed redirection is reported by the shell,
  # before a 2>/dev/null on the command itself applies.
  { touch "${CARGO_HOME}/spec-4242"; } 2>/dev/null && echo "created file at top"
  { echo "[net]" >"${CARGO_HOME}/config.toml"; } 2>/dev/null && echo "created config.toml"
  { mv "${CARGO_HOME}/bin" "${CARGO_HOME}/bin.spec"; } 2>/dev/null && echo "renamed bin"
  { mv "${CARGO_HOME}/env" "${CARGO_HOME}/env.spec"; } 2>/dev/null && echo "renamed env"
  true'

check_top_closed() {
  run as_4242 "$1" "${TOP_WRITES}"
  echo "uid 4242 at CARGO_HOME top: ${output:-<nothing allowed>}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "devel: CARGO_HOME is root-owned, mode 755" { check_top_owned_755 "${DEVEL_TAG}"; }
@test "devel: any uid cannot add files, config.toml, or rename bin/env at CARGO_HOME top" { check_top_closed "${DEVEL_TAG}"; }

check_bin_closed() {
  run cargo_home_stat "$1" bin
  echo "bin: ${output}"
  [ "${status}" -eq 0 ]
  [[ "${output}" =~ ^root\ [0-7]?[0-7][0145][0145]$ ]]
  # shellcheck disable=SC2016
  run as_4242 "$1" '
    { touch "${CARGO_HOME}/bin/spec-4242"; } 2>/dev/null && echo "created file in bin"
    # symlinks always show 777; their targets are checked as regular files
    find "${CARGO_HOME}/bin" -mindepth 1 ! -type l \( -perm -o+w -o -perm -g+w \) -printf "group/other-writable: %p\n"
    find "${CARGO_HOME}/bin" -mindepth 1 ! -user root -printf "not root-owned: %p\n"
    true'
  echo "uid 4242 in bin/: ${output:-<nothing allowed>}"
  [ -z "${output}" ]
}

check_env_closed() {
  # shellcheck disable=SC2016
  run as_4242 "$1" '
    [ -e "${CARGO_HOME}/env" ] || { echo "no env file"; exit 0; }
    [ -w "${CARGO_HOME}/env" ] && echo "env is writable"
    { echo "# spec" >>"${CARGO_HOME}/env"; } 2>/dev/null && echo "appended to env"
    true'
  echo "uid 4242 on env: ${output:-<nothing allowed>}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "devel: CARGO_HOME/bin is root-owned and not writable by other uids" { check_bin_closed "${DEVEL_TAG}"; }
@test "devel: CARGO_HOME/env is not writable by other uids" { check_env_closed "${DEVEL_TAG}"; }

check_cache_dirs_open() {
  # shellcheck disable=SC2016
  run as_4242 "$1" '
    for d in registry git; do
      mkdir -p "${CARGO_HOME}/${d}/spec-4242" && touch "${CARGO_HOME}/${d}/spec-4242/probe" ||
        echo "cannot write ${d}/"
    done'
  echo "${output:-<registry/ and git/ writable>}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "devel: any uid can write under CARGO_HOME/registry and CARGO_HOME/git" { check_cache_dirs_open "${DEVEL_TAG}"; }

check_cargo_clean() {
  run rs_cargo_probe "$1"
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -z "$(grep -E '^(warning:|NOT writable:)' <<<"${output}" || true)" ]
}

@test "devel: any uid can cargo fetch + build a new crate with no cargo warnings (locks, .global-cache)" { check_cargo_clean "${DEVEL_TAG}"; }
