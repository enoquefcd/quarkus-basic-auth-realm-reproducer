#!/usr/bin/env bash
# Isolates "casing" vs "realm" by hitting four hand-crafted endpoints in the
# same Quarkus server. Each endpoint emits the exact WWW-Authenticate header
# named after its path:
#
#   /challenge/lowercase-no-realm         -> "basic"
#   /challenge/capitalized-no-realm       -> "Basic"
#   /challenge/lowercase-with-realm       -> 'basic realm="App"'
#   /challenge/capitalized-with-realm     -> 'Basic realm="App"'
#
# Both clients (HttpClient 4.1.1 and 4.5.5) are run against each. Prints a matrix.
#
# Requires the server to be running on http://localhost:8082 (use scripts/run-end-to-end.sh
# or `java -jar target/quarkus-app/quarkus-run.jar` in another shell).

set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"

PORT=8082
BASE="http://localhost:${PORT}/challenge"
LOG_DIR="captured-logs/variations"
mkdir -p "$LOG_DIR"

[[ -f legacy-client/target/legacy-client.jar ]] || (cd legacy-client && mvn -q -B package)
[[ -f modern-client/target/modern-client.jar ]] || (cd modern-client && mvn -q -B package)

# Cold check: server reachable?
if ! curl -s -o /dev/null --connect-timeout 2 "$BASE/lowercase-no-realm"; then
  echo "Server not reachable at $BASE/lowercase-no-realm." >&2
  echo "Start it first: java -jar target/quarkus-app/quarkus-run.jar" >&2
  exit 1
fi

run_against() {
  local label="$1"
  local url="$BASE/$label"
  echo
  echo "------------------------------------------------------------"
  echo "  Variation: $label"
  echo "------------------------------------------------------------"

  local actual
  actual=$(curl -s -i "$url" | tr -d '\r' | grep -iE '^www-authenticate:' || true)
  echo "  server sends: $actual"

  echo
  echo "  legacy-client (HttpClient 4.1.1):"
  java -jar legacy-client/target/legacy-client.jar "$url" > "$LOG_DIR/legacy-${label}.log" 2>&1 || true
  grep -E "^\[client\]" "$LOG_DIR/legacy-${label}.log" | sed 's/^/    /'

  echo
  echo "  modern-client (HttpClient 4.5.5):"
  java -jar modern-client/target/modern-client.jar "$url" > "$LOG_DIR/modern-${label}.log" 2>&1 || true
  grep -E "^\[client\]" "$LOG_DIR/modern-${label}.log" | sed 's/^/    /'
}

run_against lowercase-no-realm
run_against capitalized-no-realm
run_against lowercase-with-realm
run_against capitalized-with-realm

echo
echo "============================================================"
echo "Result matrix"
echo "============================================================"
printf "%-25s | %-22s | %s\n" "Variation" "Legacy 4.1.1" "Modern 4.5.5"
printf "%-25s + %-22s + %s\n" "-------------------------" "----------------------" "----------------------"
for v in lowercase-no-realm capitalized-no-realm lowercase-with-realm capitalized-with-realm; do
  legacy=$(grep -E "^\[client\] (RESULT|ERROR)" "$LOG_DIR/legacy-$v.log" | tail -1 | sed 's/^\[client\] //' || echo "?")
  modern=$(grep -E "^\[client\] (RESULT|ERROR)" "$LOG_DIR/modern-$v.log" | tail -1 | sed 's/^\[client\] //' || echo "?")
  printf "%-25s | %-22s | %s\n" "$v" "$legacy" "$modern"
done
