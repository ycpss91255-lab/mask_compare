#!/usr/bin/env bats

setup() {
  load test_helper
}

@test "ros/src does not call use_undeclared_parameters" {
  [ -d "${RS_SRC}/ros/src" ] || { echo "missing ros/src"; false; }
  local hits
  hits="$(grep -rn 'use_undeclared_parameters' "${RS_SRC}/ros/src" || true)"
  echo "calls: [${hits}]"
  [ -z "${hits}" ]
}
