#!/usr/bin/env bash
# End-to-end deterministic test.
#
# Runs both scenarios back-to-back:
#   1. Bug scenario   — `quarkus.http.auth.realm` UNSET → challenge is `basic`
#                       → legacy HttpClient 4.1.1 fails with ClientProtocolException
#   2. Fixed scenario — `quarkus.http.auth.realm=Application` set
#                       → challenge is `basic realm="Application"`
#                       → legacy HttpClient 4.1.1 retries with Authorization, gets 200 OK
#
# The script kills any pre-existing process on port 8082, builds whatever needs
# building, runs both scenarios, captures wire logs into `captured-logs/`, and
# stops the server when it finishes.

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"

PORT=8082
URL="http://localhost:${PORT}/hello"
SERVER_JAR="target/quarkus-app/quarkus-run.jar"
PID_FILE="/tmp/quarkus-server.pid"
LOG_DIR="captured-logs"
mkdir -p "$LOG_DIR"

stop_server() {
  if [[ -f "$PID_FILE" ]]; then
    kill -9 "$(cat "$PID_FILE")" 2>/dev/null || true
    rm -f "$PID_FILE"
  fi
  pkill -9 -f "quarkus-run.jar" 2>/dev/null || true
  sleep 1
}

start_server() {
  local log_file="$1"
  java -jar "$SERVER_JAR" > "$log_file" 2>&1 &
  echo $! > "$PID_FILE"
  echo "  server PID $(cat "$PID_FILE")"
  echo "  waiting for ready..."
  for i in $(seq 1 30); do
    if curl -s -o /dev/null --connect-timeout 2 -w "%{http_code}" "$URL" 2>/dev/null | grep -qE "^[2-5]"; then
      echo "  ready"
      return 0
    fi
    sleep 1
  done
  echo "  FAIL: server did not become ready in 30s. Log tail:"
  tail -20 "$log_file"
  return 1
}

ensure_built() {
  if [[ ! -f "$SERVER_JAR" ]]; then
    echo "Building Quarkus server..."
    mvn -q -B -DskipTests package
  fi
  if [[ ! -f "legacy-client/target/legacy-client.jar" ]]; then
    echo "Building legacy client (HttpClient 4.1.1)..."
    (cd legacy-client && mvn -q -B package)
  fi
  if [[ ! -f "modern-client/target/modern-client.jar" ]]; then
    echo "Building modern client (HttpClient 4.5.5)..."
    (cd modern-client && mvn -q -B package)
  fi
}

run_clients() {
  local label="$1"        # bug | fixed
  local legacy_log="$LOG_DIR/legacy-client-${label}.log"
  local modern_log="$LOG_DIR/modern-client-${label}.log"

  echo
  echo "  legacy-client (HttpClient 4.1.1):"
  ./scripts/run-legacy-client.sh > "$legacy_log" 2>&1 || true
  grep -E "Authorization: Basic|RESULT|ERROR|www-authenticate" "$legacy_log" | sed 's/^/    /'
  echo
  echo "  modern-client (HttpClient 4.5.5):"
  ./scripts/run-modern-client.sh > "$modern_log" 2>&1 || true
  grep -E "Authorization: Basic|RESULT|ERROR|www-authenticate" "$modern_log" | sed 's/^/    /'
  echo
  echo "  (full wire logs -> $legacy_log, $modern_log)"
}

ensure_property() {
  local desired_state="$1"   # "unset" or "set"
  local prop_file="src/main/resources/application.properties"
  local current_state

  if grep -qE "^quarkus\.http\.auth\.realm=" "$prop_file"; then
    current_state="set"
  else
    current_state="unset"
  fi

  if [[ "$current_state" == "$desired_state" ]]; then
    return 0
  fi

  case "$desired_state" in
    unset)
      sed -i 's|^quarkus\.http\.auth\.realm=Application|# quarkus.http.auth.realm=Application|' "$prop_file"
      ;;
    set)
      sed -i 's|^# quarkus\.http\.auth\.realm=Application|quarkus.http.auth.realm=Application|' "$prop_file"
      ;;
  esac

  echo "Rebuilding server (realm property toggled to $desired_state)..."
  mvn -q -B -DskipTests package
}

cleanup() {
  stop_server
  # Restore the application.properties to its committed "bug" state (realm unset).
  ensure_property unset >/dev/null 2>&1 || true
}
trap cleanup EXIT

stop_server
ensure_built

echo
echo "============================================================"
echo "Scenario 1: BUG — quarkus.http.auth.realm UNSET"
echo "============================================================"
ensure_property unset
start_server "/tmp/quarkus-server-bug.log"
echo "  server WWW-Authenticate:"
curl -s -i "$URL" | grep -i '^www-authenticate' | sed 's/^/    /'
run_clients bug

stop_server

echo
echo "============================================================"
echo "Scenario 2: FIXED — quarkus.http.auth.realm=Application set"
echo "============================================================"
ensure_property set
start_server "/tmp/quarkus-server-fixed.log"
echo "  server WWW-Authenticate:"
curl -s -i "$URL" | grep -i '^www-authenticate' | sed 's/^/    /'
run_clients fixed

echo
echo "============================================================"
echo "Done. All four wire logs saved under $LOG_DIR/"
echo "============================================================"
echo
echo "Result matrix:"
for f in "$LOG_DIR"/legacy-client-*.log "$LOG_DIR"/modern-client-*.log; do
  result=$(grep -E "RESULT|ERROR" "$f" | tail -1 | sed 's/^/  /')
  printf "  %-30s %s\n" "$(basename "$f")" "$result"
done
