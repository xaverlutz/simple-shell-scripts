#!/usr/bin/env bats
#
# Tests for xcode_disk.sh
#
#   bats tests/
#
# Every test runs with HOME pointed at a throwaway folder and a fake xcrun
# first on PATH, so your real DerivedData and simulators are never touched.

bats_require_minimum_version 1.5.0

setup() {
  SCRIPT="$BATS_TEST_DIRNAME/../xcode_disk.sh"
  TMP="$(mktemp -d)"
  export HOME="$TMP/home"
  export NO_COLOR=1
  DEV="$HOME/Library/Developer"
  mkdir -p "$HOME"

  # Fake xcrun: logs its arguments and answers from files the tests write.
  mkdir -p "$TMP/bin"
  export XCRUN_LOG="$TMP/xcrun.log"
  export FAKE_RUNTIMES="$TMP/runtimes.txt"
  export FAKE_UNAVAILABLE="$TMP/unavailable.txt"
  cat > "$TMP/bin/xcrun" <<'EOF'
#!/bin/bash
echo "$*" >> "$XCRUN_LOG"
case "$*" in
  "simctl runtime list")             cat "$FAKE_RUNTIMES" 2>/dev/null || exit 1 ;;
  "simctl list devices unavailable") cat "$FAKE_UNAVAILABLE" 2>/dev/null || true ;;
  "simctl delete unavailable")
    sed -n 's/.*(\([0-9A-F-]\{36\}\)).*/\1/p' "$FAKE_UNAVAILABLE" 2>/dev/null \
      | while read -r u; do rm -rf "$HOME/Library/Developer/CoreSimulator/Devices/$u"; done ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$TMP/bin/xcrun"
  export PATH="$TMP/bin:$PATH"
}

teardown() {
  cd /
  rm -rf "$TMP"
}

# A folder holding $2 KB of data (default 64).
make_entry() {
  mkdir -p "$1"
  head -c "$(( ${2:-64} * 1024 ))" /dev/zero > "$1/data"
}

# Backdate a folder and everything in its top two levels.
make_old() {
  find "$1" -maxdepth 2 -exec touch -t 202001010000 {} +
}

UDID_A="11111111-2222-3333-4444-555555555555"
UDID_B="AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"

# Two unavailable simulators, as simctl lists them, each with a device folder.
make_unavailable_sims() {
  cat > "$FAKE_UNAVAILABLE" <<EOF
== Devices ==
-- Unavailable: com.apple.CoreSimulator.SimRuntime.iOS-16-0 --
    iPhone 14 ($UDID_A) (Shutdown) (unavailable, runtime profile not found)
    iPad Air (5th generation) ($UDID_B) (Shutdown) (unavailable, runtime profile not found)
EOF
  make_entry "$DEV/CoreSimulator/Devices/$UDID_A"
  make_entry "$DEV/CoreSimulator/Devices/$UDID_B"
}

# --- Report ----------------------------------------------------------------

@test "reports every category, with a dash for missing folders" {
  make_entry "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab" 2048

  run "$SCRIPT"
  [ "$status" -eq 0 ]
  for c in derived device-support previews sim-caches caches archives simulators runtimes; do
    [[ "$output" == *"$c"* ]] || false
  done
  [[ "$output" =~ derived\ +2\.[0-9]\ MB ]] || false
  [[ "$output" =~ archives\ +-\  ]] || false
  [[ "$output" == *"Total"* ]] || false
}

@test "counts every DeviceSupport folder and both cache folders" {
  make_entry "$DEV/Xcode/iOS DeviceSupport/iPhone15,2 18.1" 1024
  make_entry "$DEV/Xcode/watchOS DeviceSupport/Watch7,1 11.0" 1024
  make_entry "$HOME/Library/Caches/com.apple.dt.Xcode/a" 1024
  make_entry "$HOME/Library/Caches/org.swift.swiftpm/b" 1024

  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" =~ device-support\ +2\.[0-9]\ MB ]] || false
  [[ "$output" =~ caches\ +2\.[0-9]\ MB ]] || false
}

@test "reads the runtimes' size from simctl and adds it to the total" {
  echo "Total Disk Images: 2 (3.0G)" > "$FAKE_RUNTIMES"

  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" =~ runtimes\ +3\.0\ GB ]] || false
  [[ "$output" =~ Total\ +3\.0\ GB ]] || false
}

@test "understands simctl's size units" {
  for pair in "512M:512.0 MB" "42.1G:42.1 GB" "1.5 TB:1.5 TB"; do
    echo "Total Disk Images: 1 (${pair%%:*})" > "$FAKE_RUNTIMES"
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"${pair#*:}  Simulator runtimes"* ]] || false
  done
}

@test "shows runtimes as unknown when simctl fails" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" =~ runtimes\ +\? ]] || false
  [[ "$output" == *"simctl unavailable"* ]] || false
}

@test "mentions how many simulators are unavailable" {
  make_unavailable_sims

  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 unavailable"* ]] || false
}

# --- List ------------------------------------------------------------------

@test "--list derived sorts by size and drops the DerivedData hash" {
  make_entry "$DEV/Xcode/DerivedData/Small-abcdefghijklmnopqrstuvwxyzab" 64
  make_entry "$DEV/Xcode/DerivedData/Big-bcdefghijklmnopqrstuvwxyzabc" 4096

  run "$SCRIPT" --list derived
  [ "$status" -eq 0 ]
  [[ "$output" == *"Big"* ]] && [[ "$output" == *"Small"* ]] || false
  [[ "$output" != *"abcdefghijklmnopqrstuvwxyzab"* ]] || false
  big_line=$(grep -n ' Big$' <<< "$output" | cut -d: -f1)
  small_line=$(grep -n ' Small$' <<< "$output" | cut -d: -f1)
  [ "$big_line" -lt "$small_line" ]
  [[ "$output" == *"in 2 entries"* ]] || false
}

@test "--list with --older-than leaves out recently used entries" {
  make_entry "$DEV/Xcode/DerivedData/Old-abcdefghijklmnopqrstuvwxyzab"
  make_entry "$DEV/Xcode/DerivedData/Fresh-bcdefghijklmnopqrstuvwxyzabc"
  make_old "$DEV/Xcode/DerivedData/Old-abcdefghijklmnopqrstuvwxyzab"

  run "$SCRIPT" --list derived --older-than 30
  [ "$status" -eq 0 ]
  [[ "$output" == *"Old"* ]] || false
  [[ "$output" != *"Fresh"* ]] || false
  [[ "$output" == *"in 1 entry"* ]] || false
}

@test "--list simulators shows the unavailable ones" {
  make_unavailable_sims

  run "$SCRIPT" --list simulators
  [ "$status" -eq 0 ]
  [[ "$output" == *"$UDID_A"* ]] && [[ "$output" == *"$UDID_B"* ]] || false
}

@test "--list of an empty category says so" {
  run "$SCRIPT" --list archives
  [ "$status" -eq 0 ]
  [[ "$output" == *"Nothing in archives"* ]] || false
}

# --- Clean -----------------------------------------------------------------

@test "--clean derived empties DerivedData and leaves the rest alone" {
  make_entry "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab"
  make_entry "$DEV/Xcode/Archives/2026-01-01/App.xcarchive"
  make_entry "$DEV/Xcode/iOS DeviceSupport/iPhone15,2 18.1"

  run "$SCRIPT" --clean derived --yes
  [ "$status" -eq 0 ]
  [ -d "$DEV/Xcode/DerivedData" ]
  [ -z "$(ls -A "$DEV/Xcode/DerivedData")" ]
  [ -d "$DEV/Xcode/Archives/2026-01-01/App.xcarchive" ]
  [ -d "$DEV/Xcode/iOS DeviceSupport/iPhone15,2 18.1" ]
  [[ "$output" == *"Freed about"* ]] || false
}

@test "--clean safe covers the safe categories but never archives" {
  make_entry "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab"
  make_entry "$DEV/Xcode/iOS DeviceSupport/iPhone15,2 18.1"
  make_entry "$DEV/Xcode/UserData/Previews/Simulator Devices"
  make_entry "$DEV/CoreSimulator/Caches/dyld"
  make_entry "$HOME/Library/Caches/org.swift.swiftpm/repositories"
  make_entry "$DEV/Xcode/Archives/2026-01-01/App.xcarchive"
  make_unavailable_sims

  run "$SCRIPT" --clean safe --yes
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$DEV/Xcode/DerivedData")" ]
  [ -z "$(ls -A "$DEV/Xcode/iOS DeviceSupport")" ]
  [ -z "$(ls -A "$DEV/Xcode/UserData/Previews")" ]
  [ -z "$(ls -A "$DEV/CoreSimulator/Caches")" ]
  [ -z "$(ls -A "$HOME/Library/Caches/org.swift.swiftpm")" ]
  [ -d "$DEV/Xcode/Archives/2026-01-01/App.xcarchive" ]
  # Simulators aren't in "safe" either.
  [ -d "$DEV/CoreSimulator/Devices/$UDID_A" ]
  ! grep -q "simctl delete" "$XCRUN_LOG"
}

@test "--clean archives deletes archives when named" {
  make_entry "$DEV/Xcode/Archives/2026-01-01/App.xcarchive"

  run "$SCRIPT" --clean archives --yes
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$DEV/Xcode/Archives")" ]
}

@test "--older-than only deletes entries untouched for that long" {
  make_entry "$DEV/Xcode/DerivedData/Old-abcdefghijklmnopqrstuvwxyzab"
  make_entry "$DEV/Xcode/DerivedData/Fresh-bcdefghijklmnopqrstuvwxyzabc"
  make_old "$DEV/Xcode/DerivedData/Old-abcdefghijklmnopqrstuvwxyzab"

  run "$SCRIPT" --clean derived --older-than 30 --yes
  [ "$status" -eq 0 ]
  [ ! -e "$DEV/Xcode/DerivedData/Old-abcdefghijklmnopqrstuvwxyzab" ]
  [ -d "$DEV/Xcode/DerivedData/Fresh-bcdefghijklmnopqrstuvwxyzabc" ]
}

@test "--older-than keeps a folder whose inside changed recently" {
  # An old folder with a freshly built file inside is still in use.
  make_entry "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab"
  make_old "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab"
  touch "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab/data"

  run "$SCRIPT" --clean derived --older-than 30 --yes
  [ "$status" -eq 0 ]
  [ -d "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab" ]
  [[ "$output" == *"Nothing to delete"* ]] || false
}

@test "--clean simulators deletes the unavailable ones through simctl" {
  make_unavailable_sims
  # du counts a block for each folder on ext4 but not on APFS, so measure
  # rather than hard-code 128 KB.
  kb_a=$(du -sk "$DEV/CoreSimulator/Devices/$UDID_A" | awk '{ print $1 }')
  kb_b=$(du -sk "$DEV/CoreSimulator/Devices/$UDID_B" | awk '{ print $1 }')

  run "$SCRIPT" --clean simulators --yes
  [ "$status" -eq 0 ]
  grep -qx "simctl delete unavailable" "$XCRUN_LOG"
  [ ! -e "$DEV/CoreSimulator/Devices/$UDID_A" ]
  [[ "$output" == *"Freed about $(( kb_a + kb_b )) KB"* ]] || false
}

@test "--clean simulators reports failure when simctl fails" {
  make_unavailable_sims
  sed -i.bak 's/"simctl delete unavailable")/"simctl delete unavailable") exit 1 ;; "never")/' "$TMP/bin/xcrun"

  run "$SCRIPT" --clean simulators --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"simctl delete unavailable failed"* ]] || false
  [ -d "$DEV/CoreSimulator/Devices/$UDID_A" ]
}

@test "removes a symlinked entry without emptying what it points to" {
  make_entry "$TMP/elsewhere"
  mkdir -p "$DEV/Xcode/DerivedData"
  ln -s "$TMP/elsewhere" "$DEV/Xcode/DerivedData/Linked"

  run "$SCRIPT" --clean derived --yes
  [ "$status" -eq 0 ]
  [ ! -L "$DEV/Xcode/DerivedData/Linked" ]
  [ -f "$TMP/elsewhere/data" ]
}

@test "says so when there is nothing to delete" {
  run "$SCRIPT" --clean safe --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Nothing to delete"* ]] || false
}

# --- Safety ----------------------------------------------------------------

@test "--dry-run lists entries and deletes nothing" {
  make_entry "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab"
  make_unavailable_sims

  run "$SCRIPT" --clean derived,simulators --dry-run
  [ "$status" -eq 0 ]
  [ -d "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab" ]
  [ -d "$DEV/CoreSimulator/Devices/$UDID_A" ]
  [[ "$output" == *"derived/App"* ]] || false
  [[ "$output" == *"simulators/$UDID_A"* ]] || false
  [[ "$output" == *"Nothing was deleted"* ]] || false
  ! grep -q "simctl delete" "$XCRUN_LOG"
}

@test "refuses to delete without --yes when there is no terminal" {
  make_entry "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab"

  run "$SCRIPT" --clean derived < /dev/null
  [ "$status" -eq 1 ]
  [ -d "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab" ]
  [[ "$output" == *"Refusing to delete"* ]] || false
}

@test "an unknown category stops before anything is deleted" {
  make_entry "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab"

  run "$SCRIPT" --clean derived,dervied --yes
  [ "$status" -eq 1 ]
  [ -d "$DEV/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab" ]
  [[ "$output" == *"Unknown category: dervied"* ]] || false
}

@test "runtimes can't be cleaned, with a pointer to where they can" {
  run "$SCRIPT" --clean runtimes --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"Xcode › Settings › Components"* ]] || false
}

@test "rejects a bad --older-than" {
  for v in abc 0 -5 3.5; do
    run "$SCRIPT" --clean derived --older-than "$v" --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"--older-than needs a number of days"* ]] || false
  done
}

@test "rejects --clean and --list together" {
  run "$SCRIPT" --clean derived --list derived
  [ "$status" -eq 1 ]
  [[ "$output" == *"not both"* ]] || false
}

@test "options that need a value say so" {
  run "$SCRIPT" --clean
  [ "$status" -eq 1 ]
  [[ "$output" == *"--clean requires a value"* ]] || false
}

@test "unknown arguments are reported on stderr, not stdout" {
  run --separate-stderr "$SCRIPT" --cleanup
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [[ "$stderr" == *"Unknown argument: --cleanup"* ]] || false
  [[ "$stderr" == *"Usage:"* ]] || false
}

# --- Help ------------------------------------------------------------------

@test "--help prints usage and the categories" {
  run "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]] || false
  [[ "$output" == *"device-support"* ]] || false
}

# --- Names from elsewhere --------------------------------------------------

# A folder name someone else picked (the project, scheme or package name),
# with an OSC "set window title" sequence, a BEL, and an 8-bit CSI in it.
ESC_NAME=$'Evil\033]0;PWNED\007\302\233name'

# Fails when $1 holds an ESC, BEL or 8-bit CSI. NO_COLOR is set, so the
# script prints no escapes of its own. A positive check on purpose: bats
# does not fail a test on a `! cmd` line unless it is the last one.
no_escape() {
  [[ "$1" != *$'\033'* && "$1" != *$'\007'* && "$1" != *$'\302\233'* ]] || false
}

@test "--list can't send escape sequences from a folder name to the terminal" {
  make_entry "$DEV/Xcode/DerivedData/${ESC_NAME}-abcdefghijklmnopqrstuvwxyzab"

  run "$SCRIPT" --list derived
  [ "$status" -eq 0 ]
  no_escape "$output"
  [[ "$output" == *"Evil]0;PWNEDname"* ]] || false
}

@test "--dry-run can't send escape sequences from a folder name to the terminal" {
  make_entry "$DEV/Xcode/Archives/$ESC_NAME"

  run "$SCRIPT" --clean archives --dry-run
  [ "$status" -eq 0 ]
  no_escape "$output"
  [[ "$output" == *"archives/Evil]0;PWNEDname"* ]] || false
}

@test "--list runs no code from a folder name with a newline and a tab" {
  # The list keeps "size<TAB>name" lines. A newline used to start a line of
  # its own, whose "size" went into $(( )), where bash runs $(...) found in
  # an array subscript.
  cd "$TMP"
  make_entry "$DEV/Xcode/DerivedData/a"$'\n''BASH_VERSINFO[$(echo ran >> marker)]'$'\t''b'

  run "$SCRIPT" --list derived
  [ "$status" -eq 0 ]
  [ ! -e "$TMP/marker" ]
  [[ "$output" == *"in 1 entry"* ]] || false
  [[ "$output" == *'a BASH_VERSINFO[$(echo ran >> marker)] b'* ]] || false
}
