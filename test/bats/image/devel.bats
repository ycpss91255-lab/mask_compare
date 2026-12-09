#!/usr/bin/env bats
# ros_node-rs#1 shared image: devel follows base's convention -- its user
# is the one the build is handed (USER_NAME / USER_UID / USER_GID build
# args, which base's build fills from the host account). devel is local
# only and never published; rust-base is what consumers FROM. Building
# with a made-up host account (hostperson / 4321) stands in for any host:
# the image user must be exactly that account. CARGO_HOME (with the
# pre-fetched crates) must still be usable by any uid.

load test_helper

DEVEL_TAG="${RS_SPEC_REPO}:devel-foreign-host"
HOST_USER=hostperson
HOST_UID=4321
HOST_GID=4321

setup_file() {
  rs_build_once devel "${DEVEL_TAG}" \
    --build-arg USER_NAME="${HOST_USER}" --build-arg USER_GROUP="${HOST_USER}" \
    --build-arg USER_UID="${HOST_UID}" --build-arg USER_GID="${HOST_GID}"
}

@test "devel builds with a foreign host user's build args" {
  run rs_build_status "${DEVEL_TAG}"
  [ "${output}" = "0" ] || { rs_build_log "${DEVEL_TAG}" | tail -40; false; }
}

@test "devel image user is the USER_NAME it was built with (id -un)" {
  run docker run --rm --entrypoint id "${DEVEL_TAG}" -un
  echo "id -un=${output} want ${HOST_USER}"
  [ "${output}" = "${HOST_USER}" ]
}

@test "devel image user has the USER_UID it was built with (id -u)" {
  run docker run --rm --entrypoint id "${DEVEL_TAG}" -u
  echo "id -u=${output} want ${HOST_UID}"
  [ "${output}" = "${HOST_UID}" ]
}

@test "devel image user has the USER_GID it was built with (id -g)" {
  run docker run --rm --entrypoint id "${DEVEL_TAG}" -g
  echo "id -g=${output} want ${HOST_GID}"
  [ "${output}" = "${HOST_GID}" ]
}

@test "devel HOME is /home/<USER_NAME> (env and passwd entry)" {
  # shellcheck disable=SC2016 # expanded in the container
  run docker run --rm --entrypoint bash "${DEVEL_TAG}" -c \
    'echo "env=${HOME}"; echo "passwd=$(getent passwd "$(id -un)" | cut -d: -f6)"'
  echo "${output} want /home/${HOST_USER}"
  [ "${status}" -eq 0 ]
  grep -qx "env=/home/${HOST_USER}" <<<"${output}"
  grep -qx "passwd=/home/${HOST_USER}" <<<"${output}"
}

@test "devel: any uid can write the Cargo registry under CARGO_HOME" {
  # shellcheck disable=SC2016 # expanded in the container
  run rs_in "${DEVEL_TAG}" --user 4242:4242 -e HOME=/tmp -- '
    echo "CARGO_HOME=${CARGO_HOME:-<unset>}"; [ -n "${CARGO_HOME:-}" ] &&
    mkdir -p "${CARGO_HOME}/registry/spec-4242" &&
    touch "${CARGO_HOME}/registry/spec-4242/probe"'
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "devel: any uid can cargo fetch + build a crate not yet in the registry" {
  # A crate the image did not pre-fetch, so cargo must WRITE the registry
  # (download into registry/cache, unpack into registry/src) as a uid that
  # is not the image user. Needs network to crates.io. (An offline build
  # of a pre-fetched crate only reads the registry, so it proves nothing.)
  # shellcheck disable=SC2016 # expanded in the container
  run rs_in "${DEVEL_TAG}" --user 4242:4242 -e HOME=/tmp -e CARGO_NET_OFFLINE=false -- '
    if ls "${CARGO_HOME}"/registry/cache/*/itoa-1.0.11.crate >/dev/null 2>&1; then
      echo "itoa 1.0.11 is pre-fetched in the image: pick another probe crate"; exit 2
    fi
    d="$(mktemp -d)" && mkdir -p "${d}/src" &&
    printf "[package]\nname = \"probe\"\nversion = \"0.0.0\"\nedition = \"2021\"\n\n[dependencies]\nitoa = \"=1.0.11\"\n" >"${d}/Cargo.toml" &&
    echo "fn main() { let _ = itoa::Buffer::new(); }" >"${d}/src/main.rs" &&
    cargo fetch --manifest-path "${d}/Cargo.toml" &&
    CARGO_TARGET_DIR="${d}/target" cargo build --manifest-path "${d}/Cargo.toml"'
  echo "${output}"
  [ "${status}" -eq 0 ]
}
