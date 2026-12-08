#!/bin/sh
# Checks the structure of doc/node-spec.md (ros_node-rs#2).
# Run: docker run --rm -v "$PWD":/w -w /w alpine:3.20 sh test/sh/node_spec_doc_test.sh
# POSIX sh + busybox grep/awk only.

DOC="${DOC:-doc/node-spec.md}"
failures=0

fail() {
	echo "FAIL: $*"
	failures=$((failures + 1))
}

# Print the body of section "## <title>" (lines after the heading up to the
# next "## " heading), each prefixed with its line number in the document.
section() {
	awk -v want="## $1" '
		/^## / { insec = ($0 == want); next }
		insec { print NR ":" $0 }
	' "$DOC"
}

has_heading() {
	grep -qxF "## $1" "$DOC"
}

# --- 1. file exists -------------------------------------------------------
if [ ! -f "$DOC" ]; then
	fail "$DOC does not exist"
	echo "FAILED: $failures check(s) failed"
	exit 1
fi

# --- 2 & 3. required sections, each with a 我們不同的地方 line -------------
SECTIONS='topic 命名
topic 名稱覆蓋
node 名稱
參數
參數分層
QoS
單位與座標
log
錯誤處理
生命週期
就緒與健康檢查
核心與外層
目錄結構'

echo "$SECTIONS" | {
	n=0
	while IFS= read -r title; do
		if ! has_heading "$title"; then
			echo "FAIL: missing heading '## $title'"
			n=$((n + 1))
			continue
		fi
		if ! section "$title" | cut -d: -f2- | grep -q '^\*\*我們不同的地方\*\*'; then
			echo "FAIL: section '## $title' has no line starting with '**我們不同的地方**'"
			n=$((n + 1))
		fi
	done
	exit "$n"
}
failures=$((failures + $?))

# --- 4. external references -----------------------------------------------
has_heading '採用的外部規範' || fail "missing heading '## 採用的外部規範'"

for url in \
	'https://autowarefoundation.github.io/autoware-documentation/main/contributing/coding-guidelines/ros-nodes/' \
	'https://design.ros2.org/articles/topic_and_service_names.html' \
	'https://ros.org/reps/rep-0144.html' \
	'https://ros.org/reps/rep-0103.html' \
	'https://ros.org/reps/rep-0105.html' \
	'https://ros.org/reps/rep-2003.html' \
	'https://ros.org/reps/rep-2004.html'; do
	grep -qF "$url" "$DOC" || fail "missing link $url"
done

# --- 5. topic override layers mentioned in order ---------------------------
OVR='topic 名稱覆蓋'
if has_heading "$OVR"; then
	body=$(section "$OVR")
	prev=0
	prev_tok=''
	# token|grep mode|pattern
	for spec in \
		'~/input/<port>|F|~/input/<port>' \
		'topics.input.<port>|F|topics.input.<port>' \
		'--ros-args -p|F|--ros-args -p' \
		'-r|E|(^|[^-[:alnum:]_])-r([^-[:alnum:]_]|$)' \
		'接線公告|F|接線公告'; do
		tok=${spec%%|*}
		rest=${spec#*|}
		mode=${rest%%|*}
		pat=${rest#*|}
		ln=$(printf '%s\n' "$body" | while IFS= read -r l; do
			num=${l%%:*}
			txt=${l#*:}
			[ "$num" -gt "$prev" ] || continue
			if printf '%s\n' "$txt" | grep -q"$mode" -e "$pat"; then
				echo "$num"
				break
			fi
		done)
		if [ -z "$ln" ]; then
			if [ -n "$prev_tok" ]; then
				fail "section '## $OVR' does not mention '$tok' after '$prev_tok' (line $prev)"
			else
				fail "section '## $OVR' does not mention '$tok'"
			fi
			break
		fi
		prev=$ln
		prev_tok=$tok
	done
else
	fail "cannot check override order: missing heading '## $OVR'"
fi

# --- 6. lifecycle section has a YYYY-MM-DD date ----------------------------
LC='生命週期'
if has_heading "$LC"; then
	section "$LC" | cut -d: -f2- | grep -qE '(^|[^0-9])[0-9]{4}-[0-9]{2}-[0-9]{2}([^0-9]|$)' ||
		fail "section '## $LC' has no YYYY-MM-DD date (rclrs lifecycle check date)"
else
	fail "cannot check lifecycle date: missing heading '## $LC'"
fi

# --- 7. StepCommand / StepStatus marked out of scope -----------------------
for sym in StepCommand StepStatus; do
	grep -qF "$sym" "$DOC" || { fail "$sym not mentioned"; continue; }
	grep -F "$sym" "$DOC" | grep -qF '不在本規範範圍' ||
		fail "$sym not marked out of scope (no line with both '$sym' and '不在本規範範圍')"
done

# --- 8. -p beats -r; remap only applies while the param keeps its default ---
# Decision recorded on ros_node-rs#2 (Q1, Q2).
if has_heading "$OVR"; then
	ovr_body=$(section "$OVR" | cut -d: -f2-)
	printf '%s\n' "$ovr_body" |
		grep -E '(^|[^-[:alnum:]_])-p([^-[:alnum:]_]|$)' |
		grep -E '(^|[^-[:alnum:]_])-r([^-[:alnum:]_]|$)' |
		grep -qF '優先' ||
		fail "section '## $OVR' has no line with '-p', '-r' and '優先' (-p takes precedence over -r)"
	printf '%s\n' "$ovr_body" | grep -iF 'remap' | grep -F '~/input/<port>' |
		grep -qF '預設' ||
		fail "section '## $OVR' has no line saying remap only applies while the param keeps its default '~/input/<port>' (needs 'remap', '~/input/<port>', '預設' on one line)"
	if printf '%s\n' "$ovr_body" | grep -qF '待確認'; then
		fail "section '## $OVR' still says 待確認 (the -p/-r precedence is decided)"
	fi
else
	fail "cannot check -p/-r precedence: missing heading '## $OVR'"
fi

# --- 9. param file example carries the topic default ~/input/ ---------------
PRM='參數'
if has_heading "$PRM"; then
	section "$PRM" | cut -d: -f2- |
		awk '/^[[:space:]]*```ya?ml/ { inblk = 1; next } /^[[:space:]]*```/ { inblk = 0 } inblk' |
		grep -qF '~/input/' ||
		fail "section '## $PRM': no yaml example containing '~/input/' (topics.input.<port> default lives in the param file)"
else
	fail "cannot check param example: missing heading '## $PRM'"
fi

# --- 10. 待確認 has no open item (Q6 decided on ros_node-rs#1) -------------
# The section may stay (e.g. saying nothing is open) or go, but it must not
# list any item.
TBD='待確認'
if has_heading "$TBD"; then
	items=$(section "$TBD" | cut -d: -f2- | grep -E '^[[:space:]]*([0-9]+\.|[-*+])[[:space:]]')
	n_items=$(printf '%s\n' "$items" | grep -c .)
	[ "$n_items" -eq 0 ] ||
		fail "section '## $TBD' should list no open item (Q6 is decided), has $n_items: $items"
fi

# --- 11. readiness section records the Q6 decision --------------------------
RDY='就緒與健康檢查'
if has_heading "$RDY"; then
	rdy_body=$(section "$RDY" | cut -d: -f2-)
	for kw in node_ready ROS_NODE_READY_DIR PID; do
		printf '%s\n' "$rdy_body" | grep -qF "$kw" ||
			fail "section '## $RDY' does not mention '$kw' (Q6 decision)"
	done
	for kw in 尚未決定 待確認; do
		if printf '%s\n' "$rdy_body" | grep -qF "$kw"; then
			fail "section '## $RDY' still says '$kw' (Q6 is decided)"
		fi
	done
else
	fail "cannot check readiness decision: missing heading '## $RDY'"
fi

# --- 12. healthcheck example sources ROS before node_ready -------------------
# node_ready links ROS shared libraries: an exec-form healthcheck
# ["CMD", "node_ready", ...] has no ROS environment and fails (exit 127).
if has_heading "$RDY"; then
	hc=$(section "$RDY" | cut -d: -f2- |
		awk '/^[[:space:]]*```toml/ { inblk = 1; next } /^[[:space:]]*```/ { inblk = 0 } inblk' |
		grep -E '^[[:space:]]*test[[:space:]]*=')
	if [ -z "$hc" ]; then
		fail "section '## $RDY' has no toml healthcheck example with a 'test =' line"
	else
		hc_fails=$(printf '%s\n' "$hc" | while IFS= read -r l; do
			printf '%s\n' "$l" | grep -qF 'node_ready' ||
				echo "FAIL: section '## $RDY': healthcheck 'test =' line does not run node_ready: $l"
			printf '%s\n' "$l" | grep -qF 'source /opt/ros/humble/setup.bash' ||
				echo "FAIL: section '## $RDY': healthcheck 'test =' line does not source /opt/ros/humble/setup.bash: $l"
			if printf '%s\n' "$l" | grep -qE '\[[[:space:]]*"CMD"[[:space:]]*,[[:space:]]*"[^"]*node_ready"'; then
				echo "FAIL: section '## $RDY': healthcheck execs node_ready directly (no ROS environment): $l"
			fi
		done)
		if [ -n "$hc_fails" ]; then
			printf '%s\n' "$hc_fails"
			failures=$((failures + $(printf '%s\n' "$hc_fails" | grep -c .)))
		fi
	fi
fi

# --- result -----------------------------------------------------------------
if [ "$failures" -ne 0 ]; then
	echo "FAILED: $failures check(s) failed"
	exit 1
fi
echo "PASS"
exit 0
