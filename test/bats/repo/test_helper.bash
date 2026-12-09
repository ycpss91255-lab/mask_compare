# Shared helpers for the repo-meta specs (justfile recipes, CI workflow).
# These need no ROS image: they run in the light test-tools image
# (bats + just + yq), with the repo bind-mounted read-only at RS_SRC.

RS_SRC="${RS_SRC:-$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)}"
export RS_SRC

# Top-level (non-module) recipe names of the repo justfile, one per line.
rs_just_recipes() {
  just --justfile "${RS_SRC}/justfile" --working-directory "${RS_SRC}" --summary |
    tr ' ' '\n' | grep -v '::' | sed '/^$/d'
}

# Workflow files under .github/workflows, one path per line.
rs_workflow_files() {
  find "${RS_SRC}/.github/workflows" -maxdepth 1 -type f \
    \( -name '*.yaml' -o -name '*.yml' \) | sort
}
