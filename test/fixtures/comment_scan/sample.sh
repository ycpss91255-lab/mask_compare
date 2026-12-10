#!/usr/bin/env bash
# explanation
set -eu
# shellcheck disable=SC2016
echo '$HOME # not a comment'
# shellcheck disable=SC2016 # reason
n="${#1}" args=$# x="a # b"
echo "${n%#*}" a#b "${args}" "${x}"
cat <<'EOF'
# heredoc body is data
EOF
echo done # trailing
