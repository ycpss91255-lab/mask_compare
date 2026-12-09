#!/usr/bin/env bash
# `just build`: build the devel image, then cargo build the workspace in it.
# Extra args go to cargo build, e.g. `just build --release`.
set -euo pipefail
# shellcheck source=script/local/_compose.sh
source "$(dirname "${BASH_SOURCE[0]}")/_compose.sh"
cd "${repo_root}"

./script/build.sh devel
rs_compose_run devel rw -- 'cargo build --workspace --locked "$@"' "$@"
