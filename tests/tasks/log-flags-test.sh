#!/bin/bash
# The CI lanes run the task files with their defaults, so a default that turns
# masking off or verbosity on is a default that prints credentials into the
# job log. Each check names the flag and the files it must not appear in.
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 1
fails=0
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
hit() { grep -nE "$1" "${@:2}" 2>/dev/null; }

rpk_verbose='(rpk|RPK_PATH\}\})[^#]* (-v+|--verbose)([^A-Za-z0-9_-]|$)'
curl_verbose='curl[^#]* (-[A-Za-z]*v[A-Za-z]*|--verbose)([^A-Za-z0-9_-]|$)'

# Every line of the known-bad fixture must hit its pattern, or the checks
# below pass on a tree they cannot read.
while IFS= read -r line; do
  case $line in
    rpk:*) pat=$rpk_verbose ;;
    curl:*) pat=$curl_verbose ;;
    *) continue ;;
  esac
  grep -qE "$pat" <<<"${line#*: }" || fail "pattern misses a known-bad line: $line"
done < tests/tasks/testdata/log-flags-bad.txt

# Ansible masking is on unless a local run turns it off on the command line.
if out=$(hit 'redpanda_broker_no_log=false' .tasks/*.yml Taskfile.yml); then fail "a task file turns broker masking off by default:"$'\n'"$out"; fi
if ! grep -qE "^  REDPANDA_BROKER_NO_LOG: '\{\{\.REDPANDA_BROKER_NO_LOG \| default \"true\"\}\}'" Taskfile.yml; then fail "REDPANDA_BROKER_NO_LOG has no default of true in Taskfile.yml"; fi

# rpk's -v logs every request it makes; off unless RPK_DEBUG=true. An rpk
# call is spelled rpk, {{.RPK_PATH}} or a remote command inside ssh quotes, so
# the check keys on the flag itself: -v, -vv or --verbose after rpk on the
# line, whatever follows it, is a hit; the derived {{.RPK_V}} is the only allowed spelling.
if out=$(hit "$rpk_verbose" .tasks/*.yml Taskfile.yml); then fail "an rpk invocation is verbose by default:"$'\n'"$out"; fi
if ! grep -qE "^  RPK_V: '\{\{if eq \.RPK_DEBUG \"true\"\}\}-v\{\{end\}\}'" Taskfile.yml; then fail "RPK_V is not derived from RPK_DEBUG in Taskfile.yml"; fi
if ! grep -qE "^  RPK_DEBUG: '\{\{\.RPK_DEBUG \| default \"false\"\}\}'" Taskfile.yml; then fail "RPK_DEBUG has no default of false in Taskfile.yml"; fi

# curl -v prints the TLS handshake and every header; off unless HTTP_DEBUG=true.
# The flag may sit inside a short-option cluster (-sv) or be spelled --verbose.
if out=$(hit "$curl_verbose" .tasks/*.yml Taskfile.yml); then fail "a curl probe is verbose by default:"$'\n'"$out"; fi
if ! grep -qE "^  CURL_V: '\{\{if eq \.HTTP_DEBUG \"true\"\}\}-v\{\{end\}\}'" Taskfile.yml; then fail "CURL_V is not derived from HTTP_DEBUG in Taskfile.yml"; fi
if ! grep -qE "^  HTTP_DEBUG: '\{\{\.HTTP_DEBUG \| default \"false\"\}\}'" Taskfile.yml; then fail "HTTP_DEBUG has no default of false in Taskfile.yml"; fi

# The task files must still parse with the new variables.
task --list-all >/dev/null 2>&1 || fail "task --list-all failed"

if [ $fails -eq 0 ]; then echo "log flags: all checks passed"; else echo "log flags: $fails check(s) failed"; exit 1; fi
