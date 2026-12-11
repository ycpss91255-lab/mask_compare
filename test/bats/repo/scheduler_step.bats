#!/usr/bin/env bats
# mask_compare #15: the CONTINUOUS pairing capacity comes from
# StepNode::input_buffer() (pipeline_scheduler_step v0.1.2), so the node no
# longer reads undeclared parameters.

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
