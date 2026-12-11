#!/usr/bin/env bats

setup() {
  load test_helper
  scanner="${BATS_TEST_DIRNAME}/comment_scan.py"
  scope="${BATS_TEST_DIRNAME}/comment_scope.txt"
  fixtures="${RS_SRC}/test/fixtures/comment_scan"
}

scan_fixtures() {
  local names
  mapfile -t names < <(cd "${fixtures}" && ls -A)
  run python3 -I "${scanner}" "${fixtures}" "$1" "${names[@]}"
  echo "${output}"
}

@test "comment scanner: rust flags //, ///, //!, /* */ and skips strings, chars, SPDX" {
  scan_fixtures rust
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf 'sample.rs:%s\n' 2 3 10 11)" ]
}

@test "comment scanner: shell keeps shebang and bare shellcheck directives, skips quotes, nested \$() and backticks, \${#}, heredocs" {
  scan_fixtures shell
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf 'sample.sh:%s\n' 2 6 12 16)" ]
}

@test "comment scanner: python flags comments and docstrings, keeps shebang, noqa, type" {
  scan_fixtures python
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf 'sample.py:%s\n' 2 7 8)" ]
}

@test "comment scanner: Dockerfile keeps parser directives, bare hadolint ignore and arch-literal-lint allow-begin/end" {
  scan_fixtures docker
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf 'Dockerfile.sample:%s\n' 2 6 10)" ]
}

@test "comment scanner: yaml, toml, justfile, ignore files; keeps template markers and version tag of SHA-pinned uses" {
  scan_fixtures config
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf '%s\n' .dockerignore:3 justfile.sample:1 justfile.sample:3 sample.toml:1 sample.toml:3 sample.yaml:1 sample.yaml:4 sample.yaml:7 sample.yaml:8)" ]
}

@test "comment scanner: xml, msg" {
  scan_fixtures markup
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf '%s\n' sample.msg:1 sample.msg:3 sample.xml:2)" ]
}

@test "comment scope: every entry exists in the repo" {
  run python3 -I "${scanner}" "${RS_SRC}" --missing "${scope}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "comment scope: no comments in the cleared paths" {
  run python3 -I "${scanner}" "${RS_SRC}" --scope "${scope}"
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}
