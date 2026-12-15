#!/usr/bin/env bats

load test_helper

source "${RS_SRC}/test/package_names.sh"

RUNTIME_TAG="$(rs_spec_tag runtime)"
RUNTIME_TEST_TAG="$(rs_spec_tag runtime-test)"

setup_file() {
  rs_build_once runtime "${RUNTIME_TAG}"
  rs_build_once runtime-test "${RUNTIME_TEST_TAG}"
}

repo_source_hashes() {
  (cd "${RS_SRC}" && find Cargo.toml Cargo.lock core ros -type f \( -name '*.rs' -o -name Cargo.toml -o -name Cargo.lock \) -print0 |
    xargs -0 sha256sum | awk '{print $1}' | sort -u)
}

@test "runtime stage builds" {
  run rs_build_status "${RUNTIME_TAG}"
  [ "${output}" = "0" ] || { rs_build_log "${RUNTIME_TAG}" | tail -40; false; }
}

@test "runtime-test stage builds: the runtime smoke suite passes inside the runtime image" {
  run rs_build_status "${RUNTIME_TEST_TAG}"
  [ "${output}" = "0" ] || { rs_build_log "${RUNTIME_TEST_TAG}" | tail -80; false; }
}

@test "runtime image's ENTRYPOINT sets up the ROS package: docker run <image> ros2 pkg executables lists mask_compare and node_ready" {
  run timeout --kill-after=10 120 docker run --rm "${RUNTIME_TAG}" ros2 pkg executables "${PKG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -qx "${PKG} mask_compare" <<<"${output}"
  grep -qx "${PKG} node_ready" <<<"${output}"
}

@test "runtime image has no cargo, rustc or rustup, and no Rust toolchain directories" {
  run rs_in "${RUNTIME_TAG}" -- '
    for b in cargo rustc rustup; do command -v "${b}" >/dev/null && echo "found ${b}: $(command -v "${b}")"; done
    for d in /opt/rust /usr/local/cargo /usr/local/rustup "${CARGO_HOME:-/nonexistent}" "${RUSTUP_HOME:-/nonexistent}"; do
      [ -e "${d}" ] && echo "found ${d}"
    done
    true'
  echo "${output:-<no Rust toolchain>}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "runtime image has no copy of this repo's source (Rust files, manifests, crates named PKG or CORE)" {
  local hashes
  hashes="$(repo_source_hashes)"
  [ -n "${hashes}" ]
  run rs_in "${RUNTIME_TAG}" -e "HASHES=${hashes//$'\n'/ }" -e "PKG=${PKG}" -e "CORE=${CORE}" -- '
    find / -xdev -type f \( -name "*.rs" -o -name Cargo.toml -o -name Cargo.lock \) -print0 2>/dev/null |
      xargs -0 -r sha256sum | while read -r h f; do
        case " ${HASHES} " in *" ${h} "*) echo "repo file copy: ${f}" ;; esac
      done
    find / -xdev -type f -name Cargo.toml -print0 2>/dev/null |
      xargs -0 -r grep -lE "^name *= *\"(${PKG}|${CORE})\"" 2>/dev/null | sed "s/^/repo crate manifest: /"
    true'
  echo "${output:-<no repo source>}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

run_smoke_check_after() {
  local check="$1" setup="$2"
  [ "$(rs_build_status "${RUNTIME_TEST_TAG}")" = 0 ]
  run rs_in "${RUNTIME_TEST_TAG}" -- "
    set -e
    ${setup}
    exec bats --tap --filter ${check} /smoke_test/"
  echo "Smoke exit=${status}"
  echo "${output}"
}

smoke_rejects_missing_lib() {
  local check="$1" lib="$2"
  run_smoke_check_after "${check}" "rm \"/opt/ros/\${ROS_DISTRO}/lib/${lib}\""
  echo "Removed ${lib} from the disposable container."
  [ "${status}" -eq 1 ]
  grep -E "^not ok [0-9]+ .*${check}" <<<"${output}"
  grep -F "${lib}" <<<"${output}"
}

@test "runtime-test: ros-env smoke check rejects a missing C library and names it" {
  smoke_rejects_missing_lib ros-env libstd_msgs__rosidl_typesupport_c.so
}

@test "runtime-test: node-ldd smoke check rejects a missing executable dependency and names it" {
  smoke_rejects_missing_lib node-ldd librcl_action.so
}

run_node_ldd_with_fixture() {
  run_smoke_check_after node-ldd "
    cd /opt/app/install/${PKG}/lib/${PKG}
    $1"
}

@test "runtime-test: node-ldd names the executable and missing symbol version even when ldd succeeds" {
  run_node_ldd_with_fixture '
    sed "s/GLIBC_2[.]34/GLIBC_2.99/g" mask_compare > newer_glibc
    chmod +x newer_glibc
    LC_ALL=C ldd ./newer_glibc 2>&1 | grep -q "GLIBC_2[.]99.*not found"'
  [ "${status}" -eq 1 ]
  grep -E '^not ok [0-9]+ .*node-ldd' <<<"${output}"
  grep -F 'newer_glibc' <<<"${output}"
  grep -F 'GLIBC_2.99' <<<"${output}"
}

run_node_ldd_with_script() {
  run_node_ldd_with_fixture "
    ${1:-}
    printf '%s\\n' '#!/bin/sh' 'exit 0' > helper.sh
    chmod +x helper.sh"
}

@test "runtime-test: node-ldd skips an executable shell script alongside ELF executables" {
  run_node_ldd_with_script
  [ "${status}" -eq 0 ]
  grep -E '^ok [0-9]+ .*node-ldd' <<<"${output}"
}

@test "runtime-test: node-ldd rejects a package with only an executable shell script" {
  run_node_ldd_with_script 'mv ./* /tmp/'
  [ "${status}" -eq 1 ]
  grep -E '^not ok [0-9]+ .*node-ldd' <<<"${output}"
  grep -F "no ELF executables under lib/${PKG}" <<<"${output}"
}
