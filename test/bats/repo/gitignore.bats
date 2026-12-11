#!/usr/bin/env bats

setup() {
  load test_helper
}

@test "script/lint/__pycache__/x.pyc is ignored by git" {
  run git -c safe.directory='*' -C "${RS_SRC}" check-ignore -q --no-index script/lint/__pycache__/x.pyc
  echo "git check-ignore status: ${status}"
  [ "${status}" -eq 0 ]
}

@test "__pycache__ in any directory is ignored by git" {
  run git -c safe.directory='*' -C "${RS_SRC}" check-ignore -q --no-index test/bats/repo/__pycache__/comment_scan.cpython-312.pyc
  echo "git check-ignore status: ${status}"
  [ "${status}" -eq 0 ]
}
