#!/usr/bin/env bats

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 60
}

teardown() {
  stop_rosout
  node_teardown
}

start_node_with() {
  start_run --params-file "$(repo_params)" "$@"
  wait_for_endpoints
}

states() {
  q "[s['state'] for s in r['statuses'] if s['request_id'] == '$1']"
}

detail() {
  q "next((s['detail'] for s in r['statuses'] if s['request_id'] == '$1' and s['state'] == '$2'), None)"
}

results_for() {
  q "sum(1 for x in r['results'] if x['request_id'] == '$1')"
}

wait_status() {
  printf '{"wait_status": {"request_id": "%s", "state": "%s", "within": %s}}' "$1" "$2" "${3:-10}"
}

@test "ONCE, command first: STARTED, one result (every target x reference pair), DONE without detail" {
  start_node_with
  scenario "[$(cmd ONCE r1),
    $(send target r1 "$(dot 1 0 0)"),
    $(send reference r1 "$(dot 7 3 0)" "$(dot 8 3 3)"),
    $(wait_status r1 DONE)]"
  echo "${SCENARIO}"
  [ "$(states r1)" = "['STARTED', 'DONE']" ]
  [ "$(detail r1 DONE)" = "" ]
  [ "$(results_for r1)" = 1 ]
  [ "$(q 'r["results"][0]["pairs"]')" = "[[1, 7], [1, 8]]" ]
}

@test "ONCE, inputs first: the command still gets the request's result and DONE" {
  start_node_with
  scenario "[$(send target r2 "$(dot 1 0 0)"),
    $(send reference r2 "$(dot 7 3 0)"),
    {\"sleep\": 0.5},
    $(cmd ONCE r2),
    $(wait_status r2 DONE)]"
  echo "${SCENARIO}"
  [ "$(states r2)" = "['STARTED', 'DONE']" ]
  [ "$(results_for r2)" = 1 ]
  [ "$(q 'len(r["results"])')" = 1 ] || { echo "inputs before the command were also published on their own"; false; }
}

@test "ONCE with an invalid instance mask: the rest is published, DONE detail names target, the instance_id and rgb8" {
  start_node_with
  scenario "[$(cmd ONCE r3),
    $(send target r3 "$(dot 1 0 0)" "$(rgb8_instance 345)"),
    $(send reference r3 "$(dot 7 3 0)"),
    $(wait_status r3 DONE)]"
  echo "${SCENARIO}"
  [ "$(states r3)" = "['STARTED', 'DONE']" ]
  [ "$(q 'r["results"][0]["pairs"] if r["results"] else None')" = "[[1, 7]]" ]
  local d
  d="$(detail r3 DONE)"
  echo "DONE detail: [${d}]"
  for w in target 345 rgb8; do
    grep -qF "${w}" <<<"${d}" || { echo "detail lacks ${w}"; false; }
  done
}

@test "ONCE, reference without an object: FAILED naming reference, nothing published" {
  start_node_with
  scenario "[$(cmd ONCE r4),
    $(send target r4 "$(dot 1 0 0)"),
    $(send reference r4),
    $(wait_status r4 FAILED)]"
  echo "${SCENARIO}"
  [ "$(states r4)" = "['STARTED', 'FAILED']" ]
  grep -qF reference <<<"$(detail r4 FAILED)"
  [ "$(q 'len(r["results"])')" = 0 ]
}

@test "ONCE, every target instance invalid: FAILED naming target and listing the skipped instance" {
  start_node_with
  scenario "[$(cmd ONCE r5),
    $(send target r5 "$(rgb8_instance 345)"),
    $(send reference r5 "$(dot 7 3 0)"),
    $(wait_status r5 FAILED)]"
  echo "${SCENARIO}"
  [ "$(states r5)" = "['STARTED', 'FAILED']" ]
  local d
  d="$(detail r5 FAILED)"
  echo "FAILED detail: [${d}]"
  for w in target 345 rgb8; do
    grep -qF "${w}" <<<"${d}" || { echo "detail lacks ${w}"; false; }
  done
  [ "$(q 'len(r["results"])')" = 0 ]
}

@test "ONCE, the reference never comes within timeout_ms: FAILED naming the port reference, nothing published" {
  start_node_with
  scenario "[$(cmd ONCE r6 1000),
    $(send target r6 "$(dot 1 0 0)"),
    $(wait_status r6 FAILED 5)]"
  echo "${SCENARIO}"
  [ "$(states r6)" = "['STARTED', 'FAILED']" ]
  local d
  d="$(detail r6 FAILED)"
  echo "FAILED detail: [${d}]"
  grep -qF "'reference'" <<<"${d}" && grep -qF "did not arrive" <<<"${d}"
  [ "$(q 'len(r["results"])')" = 0 ]
}

cmd_skipping() {
  printf '{"command": {"mode": "ONCE", "request_id": "%s", "step": "mask_compare", "timeout_ms": 10000, "skipped_inputs": ["%s"]}}' "$1" "$2"
}

@test "ONCE with skipped_inputs [target]: FAILED at once naming only target, nothing published" {
  start_node_with
  scenario "[$(cmd_skipping s1 target),
    $(send reference s1 "$(dot 7 3 0)"),
    $(wait_status s1 FAILED 3)]"
  echo "${SCENARIO}"
  [ "$(states s1)" = "['STARTED', 'FAILED']" ]
  local d
  d="$(detail s1 FAILED)"
  echo "FAILED detail: [${d}]"
  grep -qw target <<<"${d}" || { echo "detail lacks target"; false; }
  ! grep -qw reference <<<"${d}" || { echo "detail names reference, which was not skipped"; false; }
  [ "$(q 'len(r["results"])')" = 0 ]
}

@test "ONCE with skipped_inputs [reference]: FAILED at once naming only reference, nothing published" {
  start_node_with
  scenario "[$(cmd_skipping s2 reference),
    $(send target s2 "$(dot 1 0 0)"),
    $(wait_status s2 FAILED 3)]"
  echo "${SCENARIO}"
  [ "$(states s2)" = "['STARTED', 'FAILED']" ]
  local d
  d="$(detail s2 FAILED)"
  echo "FAILED detail: [${d}]"
  grep -qw reference <<<"${d}" || { echo "detail lacks reference"; false; }
  ! grep -qw target <<<"${d}" || { echo "detail names target, which was not skipped"; false; }
  [ "$(q 'len(r["results"])')" = 0 ]
}

@test "two ONCE requests interleaved: each gets its own result and DONE" {
  start_node_with
  scenario "[$(cmd ONCE ra), $(cmd ONCE rb),
    $(send target rb "$(dot 2 1 1)"),
    $(send target ra "$(dot 1 0 0)"),
    $(send reference ra "$(dot 7 3 0)"),
    $(send reference rb "$(dot 8 3 3)"),
    $(wait_status ra DONE), $(wait_status rb DONE)]"
  echo "${SCENARIO}"
  [ "$(states ra)" = "['STARTED', 'DONE']" ]
  [ "$(states rb)" = "['STARTED', 'DONE']" ]
  [ "$(q "[x['pairs'] for x in r['results'] if x['request_id'] == 'ra']")" = "[[[1, 7]]]" ]
  [ "$(q "[x['pairs'] for x in r['results'] if x['request_id'] == 'rb']")" = "[[[2, 8]]]" ]
}

@test "no command: inputs alone publish nothing (control: a ONCE for them does)" {
  start_node_with
  scenario "[$(send target n1 "$(dot 1 0 0)"),
    $(send reference n1 "$(dot 7 3 0)")]" 3.0
  echo "${SCENARIO}"
  [ "$(q 'len(r["results"])')" = 0 ] || { echo "published without a command"; false; }
  [ "$(q 'len(r["statuses"])')" = 0 ]
  scenario "[$(cmd ONCE n2), $(send target n2 "$(dot 1 0 0)"),
    $(send reference n2 "$(dot 7 3 0)"), $(wait_status n2 DONE)]"
  [ "$(results_for n2)" = 1 ] || { echo "control failed: no result for a ONCE"; false; }
}

@test "a command for another step: no status, nothing published" {
  start_node_with
  scenario "[$(cmd ONCE o1 5000 other_step),
    $(send target o1 "$(dot 1 0 0)"),
    $(send reference o1 "$(dot 7 3 0)")]" 3.0
  echo "${SCENARIO}"
  [ "$(q 'len(r["statuses"])')" = 0 ]
  [ "$(q 'len(r["results"])')" = 0 ]
}

@test "pairing best_confidence: ONCE compares only the most confident object of each side" {
  start_node_with -p pairing:=best_confidence
  scenario "[$(cmd ONCE p1),
    $(send target p1 "$(dot 1 0 0 0.4)" "$(dot 2 1 1 0.8)"),
    $(send reference p1 "$(dot 7 3 0 0.3)" "$(dot 8 3 3 0.9)"),
    $(wait_status p1 DONE)]"
  echo "${SCENARIO}"
  [ "$(q 'r["results"][0]["pairs"] if r["results"] else None')" = "[[2, 8]]" ]
}

@test "metrics.boundary false: boundary fields are NaN, centroid and overlap are filled" {
  start_node_with -p metrics.boundary:=false
  scenario "[$(cmd ONCE m1),
    $(send target m1 "$(dot 1 0 0)"),
    $(send reference m1 "$(dot 7 3 0)"),
    $(wait_status m1 DONE)]"
  echo "${SCENARIO}"
  local c='r["results"][0]["comparisons"][0]'
  [ "$(q "(${c}['boundary_hausdorff'], ${c}['boundary_gap'])")" = "('nan', 'nan')" ]
  [ "$(q "${c}['centroid_distance']")" = 3.0 ]
  [ "$(q "(${c}['overlap_pixels'], ${c}['non_overlap_pixels'])")" = "(0, 2)" ]
}

@test "CONTINUOUS: STARTED, every completed request_id pair published, STOP gives DONE and then nothing" {
  start_node_with
  scenario "[$(cmd CONTINUOUS run1),
    $(send target c1 "$(dot 1 0 0)"),
    $(send reference c2 "$(dot 8 3 3)"),
    $(send reference c1 "$(dot 7 3 0)"),
    $(send target c2 "$(dot 2 1 1)"),
    {\"wait_results\": {\"count\": 2, \"within\": 10}},
    $(cmd STOP run1),
    $(wait_status run1 DONE),
    $(send target c3 "$(dot 1 0 0)"),
    $(send reference c3 "$(dot 7 3 0)")]" 3.0
  echo "${SCENARIO}"
  [ "$(states run1)" = "['STARTED', 'DONE']" ]
  [ "$(q "[x['pairs'] for x in r['results'] if x['request_id'] == 'c1']")" = "[[[1, 7]]]" ]
  [ "$(q "[x['pairs'] for x in r['results'] if x['request_id'] == 'c2']")" = "[[[2, 8]]]" ]
  [ "$(results_for c3)" = 0 ] || { echo "published after STOP"; false; }
}

@test "CONTINUOUS: a request without an object is not published and not reported, only logged as an ERROR naming the side; the next one still is" {
  start_rosout
  start_node_with
  scenario "[$(cmd CONTINUOUS run2),
    $(send target e1 "$(dot 1 0 0)"),
    $(send reference e1),
    $(send target e2 "$(dot 1 0 0)"),
    $(send reference e2 "$(dot 7 3 0)"),
    {\"wait_results\": {\"count\": 1, \"within\": 10}}]" 2.0
  echo "${SCENARIO}"
  [ "$(results_for e1)" = 0 ]
  [ "$(results_for e2)" = 1 ]
  [ "$(states run2)" = "['STARTED']" ] || { echo "the continuous run was reported as more than STARTED"; false; }
  [ "$(states e1)" = "[]" ]
  wait_record "${ROS_ERROR}" e1 reference
}

@test "a new CONTINUOUS clears what the earlier run kept: a half pair from run3 never pairs in run4" {
  start_node_with
  scenario "[$(cmd CONTINUOUS run3),
    $(send target h1 "$(dot 1 0 0)"),
    {\"sleep\": 0.5},
    $(cmd CONTINUOUS run4),
    $(wait_status run4 STARTED),
    $(send reference h1 "$(dot 7 3 0)"),
    $(send target h2 "$(dot 1 0 0)"),
    $(send reference h2 "$(dot 7 3 0)"),
    {\"wait_results\": {\"count\": 1, \"within\": 10}}]" 2.0
  echo "${SCENARIO}"
  [ "$(states run3)" = "['STARTED', 'DONE']" ]
  [ "$(results_for h1)" = 0 ] || { echo "the half pair kept from run3 was paired in run4"; false; }
  [ "$(results_for h2)" = 1 ] || { echo "control failed: run4 does not pair at all"; false; }
}

@test "Wiring for mask_compare moves target, reference and result; a ONCE runs on the new topics" {
  start_node_with
  SC_WIRING='[{"step": "mask_compare", "port": "target", "topic": "/w/target"},
    {"step": "mask_compare", "port": "reference", "topic": "/w/reference"},
    {"step": "mask_compare", "port": "result", "topic": "/w/result"}]'
  SC_TARGET=/w/target SC_REFERENCE=/w/reference SC_RESULT=/w/result
  scenario "[$(cmd ONCE w1),
    $(send target w1 "$(dot 1 0 0)"),
    $(send reference w1 "$(dot 7 3 0)"),
    $(wait_status w1 DONE)]"
  echo "${SCENARIO}"
  [ "$(results_for w1)" = 1 ]
  wait_for_endpoints
  echo "subscriptions: [${SUBS//$'\n'/ }] publications: [${PUBS}]"
  [ "${SUBS}" = "$(printf '%s\n' /w/reference /w/target)" ]
  [ "${PUBS}" = /w/result ]
}

@test "Wiring entries of other steps are ignored" {
  start_node_with
  SC_WIRING='[{"step": "seg_a", "port": "target", "topic": "/w/target"},
    {"step": "other", "port": "result", "topic": "/w/result"}]'
  scenario "[$(cmd ONCE w2),
    $(send target w2 "$(dot 1 0 0)"),
    $(send reference w2 "$(dot 7 3 0)"),
    $(wait_status w2 DONE)]"
  echo "${SCENARIO}"
  [ "$(results_for w2)" = 1 ]
  wait_for_endpoints
  [ "${SUBS}" = "$(printf '%s\n' "${REFERENCE_TOPIC}" "${TARGET_TOPIC}" | sort)" ]
  [ "${PUBS}" = "${OUT_TOPIC}" ]
}

@test "scheduler.wiring.enabled false: an announcement for mask_compare changes no topic" {
  start_node_with -p scheduler.wiring.enabled:=false
  SC_WIRING='[{"step": "mask_compare", "port": "target", "topic": "/w/target"},
    {"step": "mask_compare", "port": "result", "topic": "/w/result"}]'
  scenario "[$(cmd ONCE w3),
    $(send target w3 "$(dot 1 0 0)"),
    $(send reference w3 "$(dot 7 3 0)"),
    $(wait_status w3 DONE)]"
  echo "${SCENARIO}"
  [ "$(results_for w3)" = 1 ]
  wait_for_endpoints
  [ "${SUBS}" = "$(printf '%s\n' "${REFERENCE_TOPIC}" "${TARGET_TOPIC}" | sort)" ]
  [ "${PUBS}" = "${OUT_TOPIC}" ]
}
