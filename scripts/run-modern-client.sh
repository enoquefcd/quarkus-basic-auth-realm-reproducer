#!/usr/bin/env bash
# Runs the Apache HttpClient 4.5.5 demo client with full wire logging enabled.
# Same shape as run-legacy-client.sh, only the embedded HttpClient version differs.
#
# Usage: ./scripts/run-modern-client.sh [URL]

set -euo pipefail
URL="${1:-http://localhost:8082/hello}"

CLIENT_JAR="$(dirname "$0")/../modern-client/target/modern-client.jar"
if [[ ! -f "$CLIENT_JAR" ]]; then
  echo "Building modern client jar..." >&2
  (cd "$(dirname "$0")/../modern-client" && mvn -q package)
fi

exec java \
  -Dorg.apache.commons.logging.Log=org.apache.commons.logging.impl.SimpleLog \
  -Dorg.apache.commons.logging.simplelog.showdatetime=true \
  -Dorg.apache.commons.logging.simplelog.defaultlog=info \
  -Dorg.apache.commons.logging.simplelog.log.org.apache.http=info \
  -Dorg.apache.commons.logging.simplelog.log.org.apache.http.wire=debug \
  -Dorg.apache.commons.logging.simplelog.log.org.apache.http.headers=debug \
  -jar "$CLIENT_JAR" "$URL"
