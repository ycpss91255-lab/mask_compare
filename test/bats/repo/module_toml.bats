#!/usr/bin/env bats
# mask_compare #1, ROS layer, cycle 3: module.toml at the repo root, the
# module's declaration for the pipeline scheduler (pipeline_scheduler
# doc/contract.md chapter 2). Test-tools image (yq), repo mounted
# read-only. The contract's parse rules are checked by hand here, not with
# the scheduler's contract crate (no cross-repo build dependency):
#
#   - keys: [module].name; [[inputs]] / [[outputs]] with port and type;
#     optional [request_params].keys. No unknown keys anywhere.
#   - names are non-empty; a type is <pkg>/msg/<Type> (three non-empty
#     parts, the middle one `msg`); port names are unique across inputs
#     and outputs.
#
# mask_compare: name mask_compare (= node name = executable); inputs
# target and reference (vision_interfaces/msg/SegmentationResult); output
# result (vision_interfaces/msg/MaskComparisonArray); reads no request
# parameter, so [request_params] is left out. Each port has its topic
# parameter topics.<input|output>.<port> in config/mask_compare.param.yaml,
# and no other port has one.

setup() {
  load test_helper
  MT="${RS_SRC}/module.toml"
  PARAMS="${RS_SRC}/config/mask_compare.param.yaml"
  SEG=vision_interfaces/msg/SegmentationResult
  CMP=vision_interfaces/msg/MaskComparisonArray
}

# mt <yq expression>: evaluate on module.toml (TOML in, YAML out).
mt() {
  yq -p toml -oy "$1" "${MT}"
}

# Port names of a section (inputs or outputs), one per line, in file order.
ports() {
  mt "(.$1 // []) | .[] | .port"
}

# require_mt: fail with a clear message unless module.toml exists.
require_mt() {
  [ -f "${MT}" ] || { echo "missing module.toml at the repo root"; return 1; }
}

@test "module.toml exists at the repo root and parses as TOML" {
  require_mt
  run yq -p toml -oy . "${MT}"
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "top-level keys: module, inputs, outputs only (no [request_params], nothing unknown)" {
  require_mt
  local keys
  keys="$(mt 'keys | .[]' | sort)"
  echo "top-level keys: [${keys//$'\n'/ }]"
  [ "${keys}" = "$(printf '%s\n' inputs module outputs)" ]
}

@test "[module] has only name, and name is mask_compare" {
  require_mt
  local keys name
  keys="$(mt '.module | keys | .[]')"
  name="$(mt '.module.name')"
  echo "[module] keys: [${keys//$'\n'/ }] name: [${name}]"
  [ "${keys}" = name ]
  [ "${name}" = mask_compare ]
}

@test "the module name is the executable (node) name mask_compare of ros/Cargo.toml" {
  require_mt
  local name bins
  name="$(mt '.module.name')"
  bins="$(yq -p toml -oy '(.bin // []) | .[] | .name' "${RS_SRC}/ros/Cargo.toml")"
  echo "module name [${name}] bin targets [${bins//$'\n'/ }]"
  grep -qxF "${name}" <<<"${bins}"
}

@test "the module name is the node name: every <node> name in the launch file and NODE_NAME in ros/src/main.rs" {
  require_mt
  local name launch_names node_name
  name="$(mt '.module.name')"
  # name="..." of each <node ...> element (attributes on its first line).
  launch_names="$(grep -oE '<node [^>]*' "${RS_SRC}/launch/mask_compare.launch.xml" |
    grep -oE ' name="[^"]*"' | sed -E 's/^ name="(.*)"$/\1/')"
  node_name="$(sed -nE 's/^const NODE_NAME: &str = "([^"]*)";$/\1/p' "${RS_SRC}/ros/src/main.rs")"
  echo "module name [${name}] launch <node> names [${launch_names//$'\n'/ }] NODE_NAME [${node_name}]"
  [ -n "${launch_names}" ] || { echo "no <node name=...> in the launch file"; return 1; }
  [ -z "$(grep -vxF "${name}" <<<"${launch_names}" || true)" ] || { echo "a launch <node> name differs"; return 1; }
  [ "${node_name}" = "${name}" ]
}

@test "inputs: exactly target and reference, both vision_interfaces/msg/SegmentationResult" {
  require_mt
  local got t
  got="$(ports inputs | sort)"
  echo "input ports: [${got//$'\n'/ }]"
  [ "${got}" = "$(printf '%s\n' reference target)" ]
  for p in target reference; do
    t="$(mt ".inputs[] | select(.port == \"${p}\") | .type")"
    echo "${p}: [${t}]"
    [ "${t}" = "${SEG}" ] || return 1
  done
}

@test "outputs: exactly result, vision_interfaces/msg/MaskComparisonArray" {
  require_mt
  local got t
  got="$(ports outputs)"
  t="$(mt '.outputs[] | select(.port == "result") | .type')"
  echo "output ports: [${got//$'\n'/ }] result type: [${t}]"
  [ "${got}" = result ]
  [ "${t}" = "${CMP}" ]
}

@test "every port entry has exactly port and type, both non-empty strings" {
  require_mt
  local sec n i keys port type
  for sec in inputs outputs; do
    n="$(mt "(.${sec} // []) | length")"
    [ "${n}" -gt 0 ] || { echo "no ${sec}"; return 1; }
    for ((i = 0; i < n; i++)); do
      keys="$(mt ".${sec}[${i}] | keys | .[]" | sort)"
      port="$(mt ".${sec}[${i}].port | select(tag == \"!!str\")")"
      type="$(mt ".${sec}[${i}].type | select(tag == \"!!str\")")"
      echo "${sec}[${i}]: keys [${keys//$'\n'/ }] port [${port}] type [${type}]"
      [ "${keys}" = "$(printf '%s\n' port type)" ] || return 1
      [ -n "${port}" ] && [ -n "${type}" ] || return 1
    done
  done
}

@test "every type is <pkg>/msg/<Type>" {
  require_mt
  local types bad
  types="$(mt '((.inputs // []) + (.outputs // [])) | .[] | .type')"
  echo "types: [${types//$'\n'/ }]"
  [ -n "${types}" ]
  bad="$(grep -vxE '[^/[:space:]]+/msg/[^/[:space:]]+' <<<"${types}" || true)"
  [ -z "${bad}" ] || { echo "not <pkg>/msg/<Type>: ${bad}"; false; }
}

@test "port names are unique across inputs and outputs" {
  require_mt
  local all dup
  all="$( { ports inputs; ports outputs; } )"
  dup="$(sort <<<"${all}" | uniq -d)"
  echo "ports: [${all//$'\n'/ }] duplicates: [${dup}]"
  [ -z "${dup}" ]
}

@test "each port has its topics.<input|output>.<port> and qos.<input|output>.<port> parameters in the repo param file, and no other port does" {
  require_mt
  [ -f "${PARAMS}" ] || { echo "missing config/mask_compare.param.yaml"; false; }
  local group dir sec want got
  for group in topics qos; do
    for dir in input output; do
      sec="${dir}s"
      want="$(ports "${sec}" | sort)"
      got="$(yq ".\"/**\".ros__parameters.${group}.${dir} // {} | keys | .[]" "${PARAMS}" | sort)"
      echo "${sec} in module.toml: [${want//$'\n'/ }] ${group}.${dir}.* in the param file: [${got//$'\n'/ }]"
      [ "${got}" = "${want}" ] || return 1
    done
  done
}
