RS_SRC="${RS_SRC:-$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)}"
RS_TEST_TOOLS_IMAGE="${RS_TEST_TOOLS_IMAGE:-test-tools:$(cat "${RS_SRC}/.base/.version")}"
export RS_SRC RS_TEST_TOOLS_IMAGE

rs_spec_tag() {
  if [[ -z "${IMAGE_NAME:-}" ]]; then
    echo "rs_spec_tag: IMAGE_NAME is not set; run the image suite through script/local/test.sh, which reads it from .env.generated" >&2
    return 1
  fi
  printf '%s/%s:spec-%s\n' "${DOCKER_HUB_USER:-local}" "${IMAGE_NAME}" "$1"
}

rs_setup_build_args() {
  yq -p toml -o tsv '.build.args[] | [.key, .value]' "${RS_SRC}/setup.toml" |
    while IFS=$'\t' read -r k v; do
      printf -- '--build-arg\n%s=%s\n' "${k}" "${v}"
    done
}

rs_build_stage() {
  local stage="$1" tag="$2"
  shift 2
  local -a args=()
  mapfile -t args < <(rs_setup_build_args)
  docker buildx build --load --progress plain \
    --target "${stage}" -t "${tag}" \
    --build-arg "TEST_TOOLS_IMAGE=${RS_TEST_TOOLS_IMAGE}" \
    "${args[@]}" "$@" \
    "${RS_SRC}"
}

rs_build_once() {
  local stage="$1" tag="$2"
  shift 2
  local key="${BATS_FILE_TMPDIR}/${tag//[^A-Za-z0-9_.-]/_}"
  if [[ ! -f "${key}.status" ]]; then
    local rc=0
    rs_build_stage "${stage}" "${tag}" "$@" >"${key}.log" 2>&1 || rc=$?
    echo "${rc}" >"${key}.status"
  fi
}

rs_build_status() { cat "${BATS_FILE_TMPDIR}/${1//[^A-Za-z0-9_.-]/_}.status"; }
rs_build_log() { cat "${BATS_FILE_TMPDIR}/${1//[^A-Za-z0-9_.-]/_}.log"; }

rs_in() {
  local image="$1"
  shift
  local -a opts=()
  while (($# > 0)) && [[ "$1" != -- ]]; do
    opts+=("$1")
    shift
  done
  shift
  docker run --rm --entrypoint /bin/bash "${opts[@]}" "${image}" -c \
    'if [ -n "${ROS_DISTRO:-}" ] && [ -f "/opt/ros/${ROS_DISTRO}/setup.bash" ]; then source "/opt/ros/${ROS_DISTRO}/setup.bash"; fi; '"$1"
}

rs_cargo_probe() {
  # shellcheck disable=SC2016
  rs_in "$1" --user 4242:4242 -e HOME=/tmp -e CARGO_NET_OFFLINE=false -- '
    if ls "${CARGO_HOME}"/registry/cache/*/itoa-1.0.11.crate >/dev/null 2>&1; then
      echo "itoa 1.0.11 is pre-fetched in the image: pick another probe crate"; exit 2
    fi
    d="$(mktemp -d)" && mkdir -p "${d}/src" &&
    printf "[package]\nname = \"probe\"\nversion = \"0.0.0\"\nedition = \"2021\"\n\n[dependencies]\nitoa = \"=1.0.11\"\n" >"${d}/Cargo.toml" &&
    echo "fn main() { let _ = itoa::Buffer::new(); }" >"${d}/src/main.rs" &&
    cargo -v fetch --manifest-path "${d}/Cargo.toml" &&
    cargo -v fetch --manifest-path "${d}/Cargo.toml" &&
    CARGO_TARGET_DIR="${d}/target" cargo -v build --manifest-path "${d}/Cargo.toml" &&
    for f in .package-cache .package-cache-mutate .global-cache; do
      if [ -w "${CARGO_HOME}/${f}" ]; then echo "writable: ${f}"; else echo "NOT writable: ${f}"; fi
    done'
}
