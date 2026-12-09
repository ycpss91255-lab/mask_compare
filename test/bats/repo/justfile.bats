#!/usr/bin/env bats
# Issue #1 (first slice): the repo exposes `just test`, `just lint` and
# `just build` as top-level recipes (not only the `docker::build` module
# recipe that base ships).

setup() {
  load test_helper
}

@test "just can parse the repo justfile" {
  run just --justfile "${RS_SRC}/justfile" --working-directory "${RS_SRC}" --summary
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "justfile has a top-level 'test' recipe" {
  run rs_just_recipes
  echo "recipes: ${output}"
  [[ $'\n'"${output}"$'\n' == *$'\n'test$'\n'* ]]
}

@test "justfile has a top-level 'lint' recipe" {
  run rs_just_recipes
  echo "recipes: ${output}"
  [[ $'\n'"${output}"$'\n' == *$'\n'lint$'\n'* ]]
}

@test "justfile has a top-level 'build' recipe" {
  run rs_just_recipes
  echo "recipes: ${output}"
  [[ $'\n'"${output}"$'\n' == *$'\n'build$'\n'* ]]
}
