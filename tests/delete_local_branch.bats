#!/usr/bin/env bats
#
# Tests for delete_local_branch.sh
#
#   bats tests/
#
# Every test runs against a throwaway repo with a local bare "remote", so
# nothing touches the network or your real branches.

setup() {
  SCRIPT="$BATS_TEST_DIRNAME/../delete_local_branch.sh"
  TMP="$(mktemp -d)"
  export GIT_CONFIG_GLOBAL="$TMP/gitconfig"
  export GIT_CONFIG_NOSYSTEM=1
  export NO_COLOR=1

  git config --global user.email "test@example.com"
  git config --global user.name "Test"
  git config --global init.defaultBranch main
  git config --global advice.detachedHead false

  git init -q --bare "$TMP/remote.git"
  git clone -q "$TMP/remote.git" "$TMP/work"
  cd "$TMP/work"

  echo "initial" > README.md
  git add . && git commit -qm "initial commit"
  git push -q -u origin main
}

teardown() {
  cd /
  rm -rf "$TMP"
}

# Create a branch, push it, then delete it on the remote so its upstream is
# "gone". $2, if given, is a commit subject making the branch unmerged.
make_gone_branch() {
  local name="$1" subject="${2:-}"
  git checkout -q -b "$name"
  if [ -n "$subject" ]; then
    echo "$name" > "$name.txt"
    git add . && git commit -qm "$subject"
  fi
  git push -q -u origin "$name"
  git checkout -q main
  git push -q origin --delete "$name"
}

# Create a purely local branch with no upstream at all.
make_local_branch() {
  local name="$1" subject="${2:-work in progress}"
  git checkout -q -b "$name"
  echo "$name" > "$name.txt"
  git add . && git commit -qm "$subject"
  git checkout -q main
}

branch_exists() {
  git show-ref --verify --quiet "refs/heads/$1"
}

# The opposite as its own check: bats doesn't fail a test on a `! cmd` line
# unless it is the test's last line.
branch_missing() {
  ! branch_exists "$1"
}

# --- Regressions -----------------------------------------------------------

@test "keeps a local branch whose commit message contains 'origin'" {
  # The old pipeline grepped for "origin" across the whole `git branch -vv`
  # line, so a commit subject mentioning origin got the branch force-deleted.
  make_local_branch "wip-local" "fix origin remote url"

  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 0 ]
  branch_exists "wip-local"
}

@test "keeps local branches that never had an upstream" {
  make_local_branch "scratch"

  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 0 ]
  branch_exists "scratch"
  [[ "$output" == *"No stale branches found"* ]] || false
}

@test "deletes a gone branch whose name is a prefix of a live remote branch" {
  # Old code matched remote names as regex substrings, so a live origin/feature
  # masked a gone origin/feature-2.
  git checkout -q -b feature
  git push -q -u origin feature
  git checkout -q main
  make_gone_branch "feature-2"

  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 0 ]
  branch_missing "feature-2"
  branch_exists "feature"
}

@test "never passes the '*' current-branch marker to git branch" {
  make_gone_branch "stale"
  make_local_branch "current-work"
  git checkout -q current-work

  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 0 ]
  [[ "$output" != *"branch '*' not found"* ]] || false
  branch_exists "current-work"
}

# --- Core behaviour --------------------------------------------------------

@test "deletes a branch whose upstream is gone" {
  make_gone_branch "stale"

  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 0 ]
  branch_missing "stale"
  [[ "$output" == *"Stale branches deleted"* ]] || false
}

@test "reports success when there is nothing to delete" {
  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"No stale branches found"* ]] || false
}

@test "skips the current branch even when its upstream is gone" {
  make_gone_branch "stale" "some work"
  git checkout -q stale

  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 0 ]
  branch_exists "stale"
  [[ "$output" == *"current branch"* ]] || false
}

@test "deletes several stale branches in one run" {
  make_gone_branch "stale-1"
  make_gone_branch "stale-2"
  make_gone_branch "stale-3"

  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 0 ]
  branch_missing "stale-1"
  branch_missing "stale-2"
  branch_missing "stale-3"
}

@test "handles branch names containing slashes" {
  make_gone_branch "feature/JIRA-123"

  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 0 ]
  branch_missing "feature/JIRA-123"
}

# --- Unmerged work ---------------------------------------------------------

@test "keeps an unmerged branch and exits non-zero" {
  make_gone_branch "unmerged" "unpushed work"

  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 1 ]
  branch_exists "unmerged"
  [[ "$output" == *"not fully merged"* ]] || false
}

@test "--force deletes an unmerged branch" {
  make_gone_branch "unmerged" "unpushed work"

  run "$SCRIPT" --no-fetch --yes --force
  [ "$status" -eq 0 ]
  branch_missing "unmerged"
}

# --- Flags -----------------------------------------------------------------

@test "--dry-run lists branches without deleting them" {
  make_gone_branch "stale"

  run "$SCRIPT" --no-fetch --dry-run
  [ "$status" -eq 0 ]
  branch_exists "stale"
  [[ "$output" == *"stale"* ]] || false
  [[ "$output" == *"Dry run"* ]] || false
}

@test "refuses to delete non-interactively without --yes" {
  make_gone_branch "stale"

  run "$SCRIPT" --no-fetch </dev/null
  [ "$status" -eq 1 ]
  branch_exists "stale"
  [[ "$output" == *"--yes"* ]] || false
}

@test "--help exits 0 and prints usage" {
  run "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]] || false
  [[ "$output" == *"--dry-run"* ]] || false
}

@test "rejects unknown arguments" {
  run "$SCRIPT" --bogus
  [ "$status" -eq 1 ]
  [[ "$output" == *"Unknown argument"* ]] || false
}

@test "--remote only considers the named remote" {
  git init -q --bare "$TMP/other.git"
  git remote add upstream "$TMP/other.git"
  make_gone_branch "stale-origin"

  # stale-origin tracks origin, so checking upstream should leave it alone.
  run "$SCRIPT" --no-fetch --yes --remote upstream
  [ "$status" -eq 0 ]
  branch_exists "stale-origin"
}

@test "errors on an unknown remote" {
  run "$SCRIPT" --no-fetch --yes --remote nope
  [ "$status" -eq 1 ]
  [[ "$output" == *"does not exist"* ]] || false
}

# --- Environment -----------------------------------------------------------

@test "errors when run outside a git repository" {
  cd "$TMP"
  run "$SCRIPT" --no-fetch --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"Not inside a git repository"* ]] || false
}

@test "emits no ANSI escapes when output is not a terminal" {
  make_gone_branch "stale"

  run "$SCRIPT" --no-fetch --yes
  [[ "$output" != *$'\033['* ]] || false
}

# --- Terminal safety -------------------------------------------------------

# Git refuses ASCII control characters in branch names, but lets through
# UTF-8 bytes like the 8-bit CSI (\302\233), which some terminals act on.
C1_BRANCH=$'evil\302\2332J'

# Fails when $1 holds an ESC, BEL or 8-bit CSI. NO_COLOR is set, so the
# script prints no escapes of its own. A positive check on purpose: bats
# does not fail a test on a `! cmd` line unless it is the last one.
no_escape() {
  [[ "$1" != *$'\033'* && "$1" != *$'\007'* && "$1" != *$'\302\233'* ]] || false
}

@test "a branch name someone pushed can't send escape sequences to the terminal" {
  # Someone else deletes it on the remote, so fetch --prune prints it too.
  git checkout -q -b "$C1_BRANCH"
  git push -q -u origin "$C1_BRANCH"
  git checkout -q main
  git clone -q "$TMP/remote.git" "$TMP/other"
  git -C "$TMP/other" push -q origin --delete "$C1_BRANCH"

  run "$SCRIPT" --yes
  [ "$status" -eq 0 ]
  no_escape "$output"
  [[ "$output" == *"evil2J"* ]] || false
  branch_missing "$C1_BRANCH"
}

@test "git_log strips control characters but keeps the text around them" {
  # Covers what git passes through as it is, like "remote:" lines. Load
  # just the color variables and helpers.
  eval "$(sed -n '/^BOLD=""/,/^git_log()/p' "$SCRIPT")"

  run git_log $'remote: \033]0;PWNED\007\302\233x\tcafé'
  [ "$status" -eq 0 ]
  no_escape "$output"
  [[ "$output" == *"remote: ]0;PWNEDx café"* ]] || false
}
