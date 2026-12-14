#!/usr/bin/env bats

setup() {
  load test_helper
  RS_IMAGE_HELPER="${RS_SRC}/test/bats/image/test_helper.bash"
}

rs_spec_tag_with() {
  run env -u IMAGE_NAME -u DOCKER_HUB_USER "$@" RS_SRC="${RS_SRC}" \
    bash -c 'source "$1" && rs_spec_tag x' _ "${RS_IMAGE_HELPER}"
}

rs_test_sh_image_call() {
  awk '
    /rs_tools_bats test\/bats\/image/ { on = 1 }
    on { print; if ($0 !~ /\\$/) exit }
  ' "${RS_SRC}/script/local/test.sh"
}

@test "two repos with different IMAGE_NAME get different spec image tags" {
  rs_spec_tag_with DOCKER_HUB_USER=someone IMAGE_NAME=alpha
  echo "alpha: status=${status} output=${output}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "someone/alpha:spec-x" ]

  rs_spec_tag_with DOCKER_HUB_USER=someone IMAGE_NAME=beta
  echo "beta: status=${status} output=${output}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "someone/beta:spec-x" ]
}

@test "without DOCKER_HUB_USER the spec image tag uses local" {
  rs_spec_tag_with IMAGE_NAME=alpha
  echo "status=${status} output=${output}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "local/alpha:spec-x" ]
}

@test "without IMAGE_NAME the spec image tag fails and names IMAGE_NAME" {
  rs_spec_tag_with DOCKER_HUB_USER=someone
  echo "status=${status} output=${output}"
  [ "${status}" -ne 0 ]
  [[ "${output}" != *:spec-x* ]]
  [[ "${output}" == *IMAGE_NAME* ]]
}

@test "test.sh passes IMAGE_NAME and DOCKER_HUB_USER to the image suite" {
  local call
  call="$(rs_test_sh_image_call)"
  echo "image suite call: ${call}"
  [ -n "${call}" ]
  grep -Eq -- '-e "?IMAGE_NAME([="]|$|[[:space:]])' <<<"${call}"
  grep -Eq -- '-e "?DOCKER_HUB_USER([="]|$|[[:space:]])' <<<"${call}"
}

@test "the image specs and test.sh no longer spell a fixed spec repo name" {
  run grep -rnE 'mask_compare-spec|RS_SPEC_REPO' \
    "${RS_SRC}/test/bats/image" "${RS_SRC}/script/local/test.sh"
  echo "${output}"
  [ "${status}" -eq 1 ]
}
