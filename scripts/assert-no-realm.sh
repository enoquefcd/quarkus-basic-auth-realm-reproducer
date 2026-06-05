#!/usr/bin/env bash
# Asserts the current (bug) behaviour: WWW-Authenticate is the bare scheme `basic`
# with no realm parameter.
#
# Usage: ./scripts/assert-no-realm.sh [URL]
#   URL defaults to http://localhost:8080/hello

set -euo pipefail
URL="${1:-http://localhost:8082/hello}"

header=$(curl -s -i "$URL" | tr -d '\r' | grep -i '^www-authenticate:' || true)

if [[ -z "$header" ]]; then
  echo "FAIL: no WWW-Authenticate header in response to anonymous GET $URL"
  curl -s -i "$URL" | head -20
  exit 1
fi

echo "Got: $header"

# Match "www-authenticate: basic" exactly — no realm, no other params.
if [[ "$(echo "$header" | tr -d ' ')" == "www-authenticate:basic" ]]; then
  echo "PASS: server emits bare \`basic\` challenge (bug reproduced)"
  exit 0
else
  echo "UNEXPECTED: header is not the bare \`basic\` scheme."
  echo "If you see \`basic realm=\"...\"\`, the realm is configured."
  exit 2
fi
