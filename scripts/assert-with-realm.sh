#!/usr/bin/env bash
# Asserts the fixed behaviour after enabling `quarkus.http.auth.realm=Application`:
# WWW-Authenticate is `basic realm="Application"`.
#
# Usage: ./scripts/assert-with-realm.sh [URL]
#   URL defaults to http://localhost:8082/hello

set -euo pipefail
URL="${1:-http://localhost:8082/hello}"

header=$(curl -s -i "$URL" | tr -d '\r' | grep -i '^www-authenticate:' || true)

if [[ -z "$header" ]]; then
  echo "FAIL: no WWW-Authenticate header in response to anonymous GET $URL"
  curl -s -i "$URL" | head -20
  exit 1
fi

echo "Got: $header"

# Look for `realm="..."` presence (case-insensitive on header name, exact realm).
if echo "$header" | grep -Fq 'realm="Application"'; then
  echo "PASS: server emits conformant challenge with realm=\"Application\""
  exit 0
else
  echo "FAIL: expected challenge with realm=\"Application\""
  exit 2
fi
