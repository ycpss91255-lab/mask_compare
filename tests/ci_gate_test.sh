#!/bin/sh
# Checks the minimal CI gate workflow (POSIX sh + grep/sed/awk only).
#
# The required status check on main is named exactly "gate", so the workflow must:
#   (a) exist at .github/workflows/ci.yaml
#   (b) run on pull_request, merge_group and push (push branches include main)
#   (c) have a job with id "gate" (and, if it sets name:, the name is "gate")
#   (d) run "just test" in the gate job's steps
#   (e) not use a matrix in the gate job (a matrix changes the check name)
#
# Usage: sh tests/ci_gate_test.sh [workflow-file]
# Prints "FAIL: <reason>" per failed check and exits non-zero; prints PASS otherwise.
# Expects block-style YAML (flow lists like [a, b] are accepted for lists).

WF=${1:-.github/workflows/ci.yaml}
fails=0

fail() {
    echo "FAIL: $*"
    fails=$((fails + 1))
}

# Workflow without comment lines and trailing " # comments".
strip() {
    sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]]#.*$//' "$WF"
}

# stdin: a mapping block. Prints the body of key $1 at the block's shallowest
# indent. An inline value on the key's own line is printed as "INLINE:<value>".
body() {
    awk -v k="$1" '
        function ind(s) { match(s, /^ */); return RLENGTH }
        /^[[:space:]]*$/ { next }
        /^INLINE:/ { next }
        base == "" { base = ind($0) }
        in_k { if (ind($0) <= base) exit; print; next }
        ind($0) == base {
            line = substr($0, base + 1)
            if (line ~ ("^[\"\047]?" k "[\"\047]?[[:space:]]*:")) {
                in_k = 1
                rest = line
                sub(/^[^:]*:[[:space:]]*/, "", rest)
                if (rest != "") print "INLINE:" rest
            }
        }'
}

# stdin: a mapping block. Prints its keys at the shallowest indent.
keys() {
    awk '
        function ind(s) { match(s, /^ */); return RLENGTH }
        /^[[:space:]]*$/ { next }
        /^INLINE:/ { next }
        base == "" { base = ind($0) }
        ind($0) == base && $0 !~ /^[[:space:]]*-/ {
            l = substr($0, base + 1)
            sub(/[[:space:]]*:.*/, "", l)
            gsub(/["\047]/, "", l)
            print l
        }'
}

# stdin: output of body(). Prints scalar list items, from "INLINE:[a, b]",
# "INLINE:a" or block items "- a".
items() {
    sed -n -e 's/^INLINE:[[:space:]]*//p' -e 's/^[[:space:]]*-[[:space:]]*//p' |
        sed -e 's/[[:space:]]*$//' -e 's/^\[//' -e 's/\]$//' | tr ',' '\n' |
        sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e "s/^[\"']//" -e "s/[\"']\$//" |
        grep -v '^$'
}

# stdin: output of body(). Prints the inline scalar value, unquoted.
scalar() {
    sed -n 's/^INLINE:[[:space:]]*//p' | sed -e 's/[[:space:]]*$//' -e "s/^[\"']//" -e "s/[\"']\$//"
}

# (a) ------------------------------------------------------------------------
if [ ! -f "$WF" ]; then
    fail "(a) $WF does not exist"
    echo "FAIL: $fails check(s) failed"
    exit 1
fi

# (b) ------------------------------------------------------------------------
on=$(strip | body on)
if [ -z "$on" ]; then
    fail "(b) no top-level on: section"
else
    events=$( (printf '%s\n' "$on" | keys; printf '%s\n' "$on" | items) | sort -u)
    for ev in pull_request merge_group push; do
        printf '%s\n' "$events" | grep -qx "$ev" || fail "(b) on: does not include $ev"
    done
    branches=$(printf '%s\n' "$on" | body push | body branches | items)
    printf '%s\n' "$branches" | grep -qx main || fail "(b) on.push.branches does not include main"
fi

# (c) ------------------------------------------------------------------------
gate=$(strip | body jobs | body gate)
if [ -z "$gate" ]; then
    fail "(c) jobs: has no job with id gate"
else
    if printf '%s\n' "$gate" | keys | grep -qx name; then
        name=$(printf '%s\n' "$gate" | body name | scalar)
        [ "$name" = gate ] || fail "(c) jobs.gate.name is '$name', must be 'gate' (or unset)"
    fi

    # (d) --------------------------------------------------------------------
    steps=$(printf '%s\n' "$gate" | body steps)
    if [ -z "$steps" ]; then
        fail "(d) jobs.gate has no steps"
    elif ! printf '%s\n' "$steps" |
        grep -Eq "^[[:space:]]*(-[[:space:]]+)?run:[[:space:]]*[\"']?just test[\"']?[[:space:]]*\$"; then
        fail "(d) jobs.gate.steps has no 'run: just test'"
    fi

    # (e) --------------------------------------------------------------------
    if printf '%s\n' "$gate" | grep -Eq '^[[:space:]]*matrix[[:space:]]*:'; then
        fail "(e) jobs.gate uses a matrix (the check name must be exactly gate)"
    fi
fi

if [ "$fails" -ne 0 ]; then
    echo "FAIL: $fails check(s) failed"
    exit 1
fi
echo PASS
