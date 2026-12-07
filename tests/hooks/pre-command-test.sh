#!/bin/bash
# Runs .buildkite/hooks/pre-command against a stub agent and checks what it
# registers with the redactor and how it fails. Usage: tests/hooks/pre-command-test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
hook="$root/.buildkite/hooks/pre-command"
fails=0
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

pem1=MIIEvAIBADANBgkqhkiG9w0BAQEFAASCBKYwggSiAgEAAoIBAQCU/ENfSz0sok+n
pem2=57bwYJhBfvhc6Bf9P60mut+cO0a+VkKvFgbhDEZQVa/S9oNl294DJmkBWOSQFyy7
escaped_key="-----BEGIN PRIVATE KEY-----\\n${pem1}\\n${pem2}\\n-----END PRIVATE KEY-----\\n"
key_json=$(printf '{\n  "type": "service_account",\n  "project_id": "redaction-canary-project",\n  "private_key": "%s",\n  "client_email": "canary@redaction-canary-project.iam.gserviceaccount.com"\n}\n' "$escaped_key")
key_b64=$(printf '%s' "$key_json" | base64 | tr -d '\n')
licence="eyJ2ZXJzaW9uIjogMCwgIm9yZyI6ICJjYW5hcnkifQ==.c2lnbmF0dXJl"

# run NAME=VALUE... ; sets out, rc and the registered values in reg[]
run() {
  local log; log=$(mktemp)
  out=$(env -i PATH="$here/stub-agent:/usr/bin:/bin" STUB_LOG="$log" "$@" bash "$hook" 2>&1); rc=$?
  reg=(); [ -s "$log" ] && while IFS= read -r l; do reg+=("$l"); done < "$log"
  rm -f "$log"
}
registered() { local v; for v in "${reg[@]}"; do [ "$v" = "$1" ] && return 0; done; return 1; }

# nothing set: exit 0, nothing registered
run
[ $rc -eq 0 ] || fail "unset credentials: exit $rc, want 0"
[ ${#reg[@]} -eq 0 ] || fail "unset credentials: ${#reg[@]} registrations, want 0"

# every populated name is registered, the GCP key also in its decoded forms
run GCP_CREDS="$key_b64" REDPANDA_LICENSE="$licence" AWS_ACCESS_KEY_ID=AKIACANARY0000000000 AWS_SECRET_ACCESS_KEY=canarysecretcanarysecretcanarysecret0000
[ $rc -eq 0 ] || fail "populated credentials: exit $rc, want 0: $out"
for v in "$key_b64" "$escaped_key" "$pem1" "$pem2" "$licence" AKIACANARY0000000000 canarysecretcanarysecretcanarysecret0000; do
  registered "$v" || fail "not registered: ${v:0:30}..."
done
[ ${#reg[@]} -eq 7 ] || fail "populated credentials: ${#reg[@]} registrations, want 7"
for v in "$key_b64" "$escaped_key" "$pem1" "$licence"; do
  case "$out" in *"$v"*) fail "the hook printed a registered value: ${v:0:30}..." ;; esac
done

# a failing redactor stops the job and prints no value
run STUB_FAIL=1 REDPANDA_LICENSE="$licence"
[ $rc -ne 0 ] || fail "redactor failure: exit 0, the step would run unmasked"
case "$out" in *"$licence"*) fail "the failure message printed the credential" ;; esac

# a GCP value without a private_key stops the job
run GCP_CREDS="$(printf 'not json' | base64)"
[ $rc -ne 0 ] || fail "undecodable GCP key: exit 0"

if [ $fails -eq 0 ]; then echo "pre-command hook: all checks passed"; else echo "pre-command hook: $fails check(s) failed"; exit 1; fi
