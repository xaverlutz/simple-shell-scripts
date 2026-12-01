#!/usr/bin/env bats
#
# Tests for send_location.sh
#
#   bats tests/
#
# A fake curl answers for OpenStreetMap and a fake xcrun stands in for the
# Simulator, so nothing touches the network or a real device.

bats_require_minimum_version 1.5.0

setup() {
  command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
  command -v python3 >/dev/null 2>&1 || skip "python3 not installed"

  SCRIPT="$BATS_TEST_DIRNAME/../send_location.sh"
  TMP="$(mktemp -d)"
  export NO_COLOR=1
  export CURL_LOG="$TMP/curl.log" XCRUN_LOG="$TMP/xcrun.log"
  export FAKE_RESPONSE="$TMP/response.json" FAKE_SIMS="$TMP/sims.json"

  mkdir -p "$TMP/bin"
  # Logs every argument on its own line, then answers with FAKE_RESPONSE,
  # or fails like `curl -f` would when FAKE_CURL_FAIL is set.
  cat > "$TMP/bin/curl" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" > "$CURL_LOG"
if [ -n "${FAKE_CURL_FAIL:-}" ]; then
  echo "curl: (28) Operation timed out after 15000 milliseconds" >&2
  exit 28
fi
cat "$FAKE_RESPONSE"
EOF
  cat > "$TMP/bin/xcrun" <<'EOF'
#!/bin/bash
case "$1 $2" in
  "simctl list") cat "$FAKE_SIMS" ;;
  "simctl location") echo "$*" >> "$XCRUN_LOG" ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$TMP/bin/curl" "$TMP/bin/xcrun"
  export PATH="$TMP/bin:$PATH"

  UDID="F1B2C3D4-1234-5678-9ABC-DEF012345678"
  booted_sims "iPhone 17"
  respond "48.8534951" "2.3483915" "Paris, Île-de-France, France"
}

teardown() {
  rm -rf "$TMP"
}

# One booted simulator named $1, as `simctl list devices booted -j` shows it.
booted_sims() {
  python3 -c 'import json, sys; print(json.dumps({"devices": {"iOS-26": [
      {"udid": sys.argv[1], "name": sys.argv[2], "state": "Booted"}]}}))' \
    "$UDID" "$1" > "$FAKE_SIMS"
}

# A Nominatim answer with these lat, lon and display name.
respond() {
  python3 -c 'import json, sys; print(json.dumps([
      {"lat": sys.argv[1], "lon": sys.argv[2], "display_name": sys.argv[3]}]))' \
    "$1" "$2" "$3" > "$FAKE_RESPONSE"
}

# Fails when $1 holds an ESC, BEL or 8-bit CSI. With NO_COLOR the script has
# no escapes of its own. Positive on purpose: bats ignores a `! cmd` line
# unless it is the test's last.
no_escape() {
  [[ "$1" != *$'\033'* && "$1" != *$'\007'* && "$1" != *$'\302\233'* ]] || false
}

# --- Core behaviour --------------------------------------------------------

@test "sets the location on every booted simulator" {
  run "$SCRIPT" "Paris"
  [ "$status" -eq 0 ]
  grep -qx "simctl location $UDID set 48.8534951,2.3483915" "$XCRUN_LOG"
  [[ "$output" == *"Paris, Île-de-France, France"* ]] || false
}

@test "sets the location on one simulator by name" {
  run "$SCRIPT" "Paris" "iPhone 17"
  [ "$status" -eq 0 ]
  grep -qx "simctl location $UDID set 48.8534951,2.3483915" "$XCRUN_LOG"
}

@test "--clear clears the location without looking anything up" {
  run "$SCRIPT" --clear
  [ "$status" -eq 0 ]
  grep -qx "simctl location $UDID clear" "$XCRUN_LOG"
  [ ! -e "$CURL_LOG" ]
}

# --- The request -----------------------------------------------------------

@test "sends the whole city as one URL-encoded query parameter" {
  # Spaces used to be the only thing encoded, so "&format=xml" became a
  # parameter of its own.
  run "$SCRIPT" "Paris&format=xml#x"
  [ "$status" -eq 0 ]
  grep -qx -- "--data-urlencode" "$CURL_LOG"
  grep -qx -- "q=Paris&format=xml#x" "$CURL_LOG"
  grep -qx -- "https://nominatim.openstreetmap.org/search" "$CURL_LOG"
}

@test "only talks HTTPS and gives up after a timeout" {
  run "$SCRIPT" "Paris"
  [ "$status" -eq 0 ]
  grep -qx -- "=https" "$CURL_LOG"
  grep -qx -- "--max-time" "$CURL_LOG"
}

@test "reports a failed request instead of 'not found'" {
  FAKE_CURL_FAIL=1 run "$SCRIPT" "Paris"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Could not reach OpenStreetMap"*"timed out"* ]] || false
  [ ! -e "$XCRUN_LOG" ]
}

@test "says so when the city is not found" {
  echo "[]" > "$FAKE_RESPONSE"
  run "$SCRIPT" "Nowhereville"
  [ "$status" -eq 1 ]
  [[ "$output" == *"City 'Nowhereville' not found"* ]] || false
}

# --- Untrusted answers -----------------------------------------------------

@test "strips escape sequences from the place name OpenStreetMap returns" {
  # Anyone can edit OSM names; JSON's \u001b decodes to a real ESC.
  respond "48.85" "2.35" $'Paris\033]52;c;ZWNobyBwd25lZA==\007\302\233Evil'

  run "$SCRIPT" "Paris"
  [ "$status" -eq 0 ]
  no_escape "$output"
  [[ "$output" == *"Paris]52;c;ZWNobyBwd25lZA==Evil"* ]] || false
}

@test "strips escape sequences from simulator names" {
  booted_sims $'iPhone\033[2J 17'

  run "$SCRIPT" --list
  [ "$status" -eq 0 ]
  no_escape "$output"
  [[ "$output" == *"iPhone[2J 17"* ]] || false
}

@test "refuses coordinates that aren't numbers" {
  respond "48.85 --help" "2.35" "Paris"

  run "$SCRIPT" "Paris"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Could not extract coordinates"* ]] || false
  [ ! -e "$XCRUN_LOG" ]
}

@test "refuses coordinates out of range" {
  respond "123.4" "2.35" "Paris"

  run "$SCRIPT" "Paris"
  [ "$status" -eq 1 ]
  [ ! -e "$XCRUN_LOG" ]
}

@test "accepts negative coordinates" {
  respond "-33.8688" "-151.2093" "Sydney"

  run "$SCRIPT" "Sydney"
  [ "$status" -eq 0 ]
  grep -qx "simctl location $UDID set -33.8688,-151.2093" "$XCRUN_LOG"
}

# --- Arguments -------------------------------------------------------------

@test "rejects an unknown option" {
  run "$SCRIPT" --bogus
  [ "$status" -eq 1 ]
  [[ "$output" == *"Unknown option"* ]] || false
}

@test "--help prints usage" {
  run "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"USAGE"* ]] || false
}

@test "--list exits 0 when simulators are booted" {
  # A trailing `[ ] && ...` used to make it exit 1 whenever any was booted.
  run "$SCRIPT" --list
  [ "$status" -eq 0 ]
  [[ "$output" == *"iPhone 17"*"$UDID"* ]] || false
}
