#!/usr/bin/env bats
# Runs the POSIX sh spec checks of issue #2 in the gate (test-tools image,
# repo mounted read-only). Each script runs from the repo root, prints
# PASS / FAIL lines and exits non-zero on failure; see the scripts for
# what they check.
#   test/sh/node_spec_doc_test.sh      doc/node-spec.md structure
#   test/sh/param_default_lint_test.sh script/lint/param_no_default.sh

setup() {
  load test_helper
}

run_spec() {
  cd "${RS_SRC}" || return 1
  run sh "test/sh/$1"
  echo "exit=${status}"
  echo "${output}"
}

@test "doc/node-spec.md covers every #2 spec item (test/sh/node_spec_doc_test.sh)" {
  run_spec node_spec_doc_test.sh
  [ "${status}" -eq 0 ]
}

@test "param default lint passes its fixtures (test/sh/param_default_lint_test.sh)" {
  run_spec param_default_lint_test.sh
  [ "${status}" -eq 0 ]
}
