#!/usr/bin/env bats
# mask_compare #1, ROS layer, cycle 1: the node mask_compare under its own
# names, end to end (build, install, endpoints).
#
# Structure under test (set by the repo lead):
#   - ROS package and ros crate mask_compare_ros (ros/package.xml,
#     ros/Cargo.toml), built with colcon (colcon-ros-cargo); core crate
#     mask_compare_core.
#   - executable mask_compare: the bin target of the ros crate
#     (ros/src/main.rs), runnable as `ros2 run mask_compare_ros mask_compare`;
#     node name mask_compare.
#   - ports: inputs target, reference (vision_interfaces/msg/
#     SegmentationResult), output result (vision_interfaces/msg/
#     MaskComparisonArray). Topic names come from the mandatory parameters
#     topics.input.target, topics.input.reference, topics.output.result
#     (defaults ~/input/<port>, ~/output/<port> in the repo param file only).
#   - config/mask_compare.param.yaml, schema/mask_compare.schema.json and
#     launch/mask_compare.launch.xml live at the repo root and are installed
#     to share/mask_compare_ros/{config,schema,launch}/.
#
# What the node computes is not checked here (later cycles). Build, node
# start/stop and topic helpers: node_helper.bash.

TOPIC_PARAMS=(topics.input.target topics.input.reference topics.output.result)

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 140
  REPO_CONFIG="${RS_SRC}/config/mask_compare.param.yaml"
  SCHEMA="${RS_SRC}/schema/mask_compare.schema.json"
}

teardown() {
  node_teardown
}

# param_get <file> <dotted.name>: the value under /** ros__parameters.
param_get() {
  python3 -c '
import sys, yaml
v = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
for k in sys.argv[2].split("."):
    v = v[k]
print(v)
' "$1" "$2"
}

# Temp param files are named case_<n>.param.yaml: param_schema.sh prints the
# file path, so a parameter name in the file name would satisfy the "names
# the field" checks by itself.

# param_drop <in> <out> <dotted.name>: copy a param file without one
# parameter; parent maps left empty are removed too (rcl's YAML parser
# rejects an empty map).
param_drop() {
  python3 -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
root = d["/**"]["ros__parameters"]
*path, last = sys.argv[3].split(".")
chain = [root]
for k in path:
    chain.append(chain[-1][k])
del chain[-1][last]
for parent, k in reversed(list(zip(chain, path))):
    if parent[k]:
        break
    del parent[k]
yaml.safe_dump(d, open(sys.argv[2], "w"))
' "$@"
}

# --- build and install -------------------------------------------------------

@test "colcon builds the repo: ROS package mask_compare_ros with executables mask_compare and node_ready" {
  require_build
  run ros2 pkg executables mask_compare_ros
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -qx 'mask_compare_ros mask_compare' <<<"${output}"
  grep -qx 'mask_compare_ros node_ready' <<<"${output}"
}

@test "mask_compare is the bin target of the ros crate mask_compare_ros (ros/src/main.rs)" {
  local meta
  meta="$(rs_cargo_metadata)"
  python3 -c '
import json, os, sys
meta = json.load(sys.stdin)
want = os.path.realpath(os.path.join(sys.argv[1], "ros", "src", "main.rs"))
for p in meta["packages"]:
    if p["name"] != "mask_compare_ros":
        continue
    for t in p["targets"]:
        if t["name"] == "mask_compare" and "bin" in t["kind"]:
            got = os.path.realpath(t["src_path"])
            if got != want:
                sys.exit("mask_compare bin src_path %s, want %s" % (got, want))
            sys.exit(0)
    sys.exit("mask_compare_ros has no bin target mask_compare: %s"
             % [(t["name"], t["kind"]) for t in p["targets"]])
sys.exit("no package mask_compare_ros: %s" % sorted(p["name"] for p in meta["packages"]
         if p["id"] in meta["workspace_members"]))
' "$(rs_stage_src)" <<<"${meta}"
}

@test "the ros crate mask_compare_ros depends on the core crate mask_compare_core" {
  run bash -c "cargo tree --manifest-path '$(rs_stage_src)/Cargo.toml' -p mask_compare_ros \
    --edges normal --depth 1 --prefix none --format '{p}' | awk '{print \$1}'"
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -qx mask_compare_core <<<"${output}"
}

@test "config, schema and launch files are installed to share/mask_compare_ros" {
  require_build
  local share f
  share="$(share_dir)"
  echo "share=${share}"
  [ -n "${share}" ] || { echo "ros2 pkg prefix --share mask_compare_ros found nothing"; false; }
  for f in config/mask_compare.param.yaml schema/mask_compare.schema.json launch/mask_compare.launch.xml; do
    [[ -f "${share}/${f}" ]] || { echo "missing ${share}/${f}"; return 1; }
    cmp -s "${share}/${f}" "${RS_SRC}/${f}" || { echo "${f} differs from the repo copy"; return 1; }
  done
}

# --- running node ------------------------------------------------------------

@test "ros2 launch (namespace /t): /t/mask_compare subscribes input/target and input/reference, publishes output/result" {
  start_launch
  wait_for_endpoints
  echo "subscribers: ${SUBS}"
  echo "publishers:  ${PUBS}"
  [ "${SUBS}" = "$(printf '%s\n' "${REFERENCE_TOPIC}" "${TARGET_TOPIC}" | sort)" ]
  [ "${PUBS}" = "${OUT_TOPIC}" ]
}

@test "endpoint types: inputs SegmentationResult, output MaskComparisonArray" {
  start_run --params-file "$(repo_params)"
  wait_for_endpoints
  local t
  t="$(topic_type Subscribers "${TARGET_TOPIC}" "${INFO}")"
  echo "target: [${t}]"
  [ "${t}" = "${SEG_TYPE}" ]
  t="$(topic_type Subscribers "${REFERENCE_TOPIC}" "${INFO}")"
  echo "reference: [${t}]"
  [ "${t}" = "${SEG_TYPE}" ]
  t="$(topic_type Publishers "${OUT_TOPIC}" "${INFO}")"
  echo "result: [${t}]"
  [ "${t}" = "${OUT_TYPE}" ]
}

@test "ros2 run without a param file: exits non-zero and logs a missing parameter" {
  require_build
  local params names
  params="$(repo_params)"
  # Every parameter the repo file sets (dotted names); the log must name one.
  names="$(python3 -c '
import sys, yaml
def walk(d, pre):
    for k, v in d.items():
        if isinstance(v, dict):
            yield from walk(v, pre + k + ".")
        else:
            yield pre + k
for n in walk(yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"], ""):
    print(n)
' "${params}")"
  run timeout --signal=INT --kill-after=5 30 ros2 run mask_compare_ros mask_compare --ros-args -r __ns:=/t
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "node did not exit by itself (timeout: exit ${status})"; false; }
  grep -qFf <(printf '%s\n' "${names}") <<<"${output}" ||
    { echo "log names none of: ${names}"; false; }
}

@test "ros2 run with a param file lacking a topics.* parameter: fails naming it" {
  require_build
  local params p f
  params="$(repo_params)"
  for p in "${TOPIC_PARAMS[@]}"; do
    f="${BATS_TEST_TMPDIR}/case_$((++CASE_N)).param.yaml"
    param_drop "${params}" "${f}" "${p}"
    run timeout --signal=INT --kill-after=5 30 ros2 run mask_compare_ros mask_compare \
      --ros-args -r __ns:=/t --params-file "${f}"
    echo "without ${p}: exit=${status}"
    echo "${output}"
    [ "${status}" -ne 0 ] || return 1
    [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "node did not exit by itself (timeout: exit ${status})"; return 1; }
    grep -qF "${p}" <<<"${output}" || { echo "log does not name ${p}"; return 1; }
  done
}

# --- repo param file vs schema (gate) -----------------------------------------
# In this suite, not test/bats/repo: param_schema.sh needs PyYAML and
# jsonschema, which the devel-test image has and the test-tools image lacks.

@test "repo root has config/mask_compare.param.yaml and schema/mask_compare.schema.json" {
  [ -f "${REPO_CONFIG}" ] || { echo "missing config/mask_compare.param.yaml"; false; }
  [ -f "${SCHEMA}" ] || { echo "missing schema/mask_compare.schema.json"; false; }
}

@test "param_schema.sh --repo . passes on the repo root" {
  [ -f "${REPO_CONFIG}" ] || { echo "missing config/mask_compare.param.yaml"; false; }
  cd "${RS_SRC}"
  run script/lint/param_schema.sh --repo .
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "repo param file: topics.input.target/reference = ~/input/<port>, topics.output.result = ~/output/result" {
  local got
  for p in input.target input.reference output.result; do
    got="$(param_get "${REPO_CONFIG}" "topics.${p}")" || { echo "missing topics.${p}"; return 1; }
    echo "topics.${p}=[${got}]"
    [ "${got}" = "~/${p%%.*}/${p#*.}" ] || return 1
  done
}

@test "the schema requires every topics.* parameter" {
  [ -f "${REPO_CONFIG}" ] || { echo "missing config/mask_compare.param.yaml"; false; }
  local p f
  for p in "${TOPIC_PARAMS[@]}"; do
    f="${BATS_TEST_TMPDIR}/case_$((++CASE_N)).param.yaml"
    param_drop "${REPO_CONFIG}" "${f}" "${p}"
    run "${RS_SRC}/script/lint/param_schema.sh" "${f}" "${SCHEMA}"
    echo "without ${p}: exit=${status}"
    echo "${output}"
    [ "${status}" -eq 1 ] || return 1
    grep -q "${p##*.}" <<<"${output}" || { echo "does not name ${p##*.}"; return 1; }
  done
}
