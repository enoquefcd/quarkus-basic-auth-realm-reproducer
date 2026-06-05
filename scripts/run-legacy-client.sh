#!/usr/bin/env bash
# Runs the Apache HttpClient 4.1.1 demo client with full wire logging enabled.
# Wire log + headers go to stdout so the captured output can be diffed.
#
# Usage: ./scripts/run-legacy-client.sh [URL]

set -euo pipefail
URL="${1:-http://localhost:8082/hello}"

CLIENT_JAR="$(dirname "$0")/../legacy-client/target/legacy-client.jar"
if [[ ! -f "$CLIENT_JAR" ]]; then
  echo "Building legacy client jar..." >&2
  (cd "$(dirname "$0")/../legacy-client" && mvn -q package)
fi

# Apache HttpClient 4.1.x uses commons-logging. Wire it to SimpleLog at DEBUG
# for the http.wire and http.headers categories.
exec java \
  -Dorg.apache.commons.logging.Log=org.apache.commons.logging.impl.SimpleLog \
  -Dorg.apache.commons.logging.simplelog.showdatetime=true \
  -Dorg.apache.commons.logging.simplelog.defaultlog=info \
  -Dorg.apache.commons.logging.simplelog.log.org.apache.http=info \
  -Dorg.apache.commons.logging.simplelog.log.org.apache.http.wire=debug \
  -Dorg.apache.commons.logging.simplelog.log.org.apache.http.headers=debug \
  -jar "$CLIENT_JAR" "$URL"
