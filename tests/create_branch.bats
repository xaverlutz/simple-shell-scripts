#!/usr/bin/env bats
#
# Tests for create_branch.sh
#
#   bats tests/
#
# Every test runs against a throwaway repo with a local bare "remote", so
# nothing touches the network or your real branches. A second clone stands in
# for a teammate pushing work the script should pull.

setup() {
  SCRIPT="$BATS_TEST_DIRNAME/../create_branch.sh"
  TMP="$(mktemp -d)"
  export GIT_CONFIG_GLOBAL="$TMP/gitconfig"
  export GIT_CONFIG_NOSYSTEM=1

  git config --global user.email "test@example.com"
  git config --global user.name "Test"
  git config --global init.defaultBranch main
  git config --global advice.detachedHead false
  git config --global pull.ff only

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

# Push a commit to $1 on the remote from a separate clone, as a teammate
# would. The branch is created on the remote if it doesn't exist yet.
push_from_elsewhere() {
  local branch="$1" subject="$2"
  [ -d "$TMP/other" ] || git clone -q "$TMP/remote.git" "$TMP/other"
  (
    cd "$TMP/other"
    git fetch -q origin
    if git show-ref --verify --quiet "refs/remotes/origin/$branch"; then
      git checkout -q -B "$branch" "origin/$branch"
    else
      git checkout -q -B "$branch" origin/main
    fi
    echo "$subject" >> work.txt
    git add . && git commit -qm "$subject"
    git push -q origin "$branch"
  )
}

branch_exists() {
  git show-ref --verify --quiet "refs/heads/$1"
}

# The opposite as its own check: bats doesn't fail a test on a `! cmd` line
# unless it is the test's last line.
branch_missing() {
  ! branch_exists "$1"
}

current_branch() {
  git rev-parse --abbrev-ref HEAD
}

subject_of() {
  git log -1 --format=%s "$1"
}

# --- Core behaviour --------------------------------------------------------

@test "creates the branch from main with the latest remote commits" {
  push_from_elsewhere main "teammate work"

  run "$SCRIPT" feature
  [ "$status" -eq 0 ]
  [ "$(current_branch)" = "feature" ]
  [ "$(subject_of feature)" = "teammate work" ]
  [ "$(subject_of main)" = "teammate work" ]
  [[ "$output" == *"created successfully"* ]] || false
}

@test "branches off main even when started on another branch" {
  git checkout -q -b other
  echo "local" > local.txt
  git add . && git commit -qm "local only"

  run "$SCRIPT" feature
  [ "$status" -eq 0 ]
  [ "$(current_branch)" = "feature" ]
  ! git merge-base --is-ancestor other feature
}

@test "uses the base branch given as the second argument" {
  push_from_elsewhere develop "develop work"

  # develop only exists on the remote; checkout picks up origin/develop.
  run "$SCRIPT" feature develop
  [ "$status" -eq 0 ]
  [ "$(current_branch)" = "feature" ]
  [ "$(subject_of feature)" = "develop work" ]
}

@test "creates an initial commit when given a message" {
  run "$SCRIPT" feature main "Start the feature"
  [ "$status" -eq 0 ]
  [ "$(current_branch)" = "feature" ]
  [ "$(subject_of feature)" = "Start the feature" ]
  [ "$(git rev-parse feature~1)" = "$(git rev-parse main)" ]
}

# --- --on-base-branch ------------------------------------------------------

@test "--on-base-branch branches off the current branch after pulling it" {
  git checkout -q -b topic
  git push -q -u origin topic
  push_from_elsewhere topic "topic work"

  run "$SCRIPT" --on-base-branch feature
  [ "$status" -eq 0 ]
  [ "$(current_branch)" = "feature" ]
  [ "$(subject_of feature)" = "topic work" ]
}

@test "--on-base-branch takes the commit message as the second argument" {
  git checkout -q -b topic
  git push -q -u origin topic

  run "$SCRIPT" --on-base-branch feature "Start the feature"
  [ "$status" -eq 0 ]
  [ "$(subject_of feature)" = "Start the feature" ]
  [ "$(git rev-parse feature~1)" = "$(git rev-parse topic)" ]
}

@test "--on-base-branch works on a branch that was never pushed" {
  git checkout -q -b local-topic
  echo "local" > local.txt
  git add . && git commit -qm "local topic work"

  run "$SCRIPT" --on-base-branch feature
  [ "$status" -eq 0 ]
  [ "$(current_branch)" = "feature" ]
  [ "$(subject_of feature)" = "local topic work" ]
  [[ "$output" == *"not on origin"* ]] || false
}

@test "--on-base-branch refuses to run on a detached HEAD" {
  git checkout -q --detach

  run "$SCRIPT" --on-base-branch feature
  [ "$status" -eq 1 ]
  branch_missing feature
  [[ "$output" == *"Not on a branch"* ]] || false
}

# --- Regressions -----------------------------------------------------------

@test "refuses a branch name that already exists" {
  git branch feature

  run "$SCRIPT" feature
  [ "$status" -eq 1 ]
  [ "$(current_branch)" = "main" ]
  [[ "$output" == *"already exists"* ]] || false
}

@test "creates a branch whose name is part of an existing one" {
  # The old check grepped `git branch -l` for the name, so an existing
  # feature-login blocked creating feature.
  git branch feature-login

  run "$SCRIPT" feature
  [ "$status" -eq 0 ]
  [ "$(current_branch)" = "feature" ]
}

@test "treats dots in the name literally when checking for an existing branch" {
  git branch fix-1x2

  run "$SCRIPT" fix-1.2
  [ "$status" -eq 0 ]
  branch_exists fix-1.2
}

@test "stops without creating a branch when the base branch doesn't exist" {
  # The old script ignored the failed checkout and branched off whatever
  # was checked out, then reported success.
  run "$SCRIPT" feature nope
  [ "$status" -eq 1 ]
  branch_missing feature
  [ "$(current_branch)" = "main" ]
  [[ "$output" != *"created successfully"* ]] || false
}

@test "stops when the base branch can't be fast-forwarded" {
  push_from_elsewhere main "teammate work"
  echo "mine" > mine.txt
  git add . && git commit -qm "diverging local work"

  run "$SCRIPT" feature
  [ "$status" -eq 1 ]
  branch_missing feature
  [[ "$output" != *"is up to date"* ]] || false
}

@test "stops on a diverged base branch without merging, and switches back" {
  git checkout -q -b topic
  git checkout -q main
  push_from_elsewhere main "teammate work"
  echo "mine" > mine.txt
  git add . && git commit -qm "diverging local work"
  git checkout -q topic
  # A merge-style pull would leave main half merged; --ff-only must not.
  git config --global pull.ff false

  run "$SCRIPT" feature
  [ "$status" -eq 1 ]
  branch_missing feature
  [ "$(current_branch)" = "topic" ]
  [ "$(subject_of main)" = "diverging local work" ]
  [ ! -e .git/MERGE_HEAD ]
  [[ "$output" == *"Switched back to 'topic'"* ]] || false
}

@test "a base that names a folder, not a branch, leaves local edits alone" {
  # Without `--`, git checkout took 'src' as a path and threw the edit away.
  git checkout -q -b topic
  mkdir src && echo "a" > src/f
  git add . && git commit -qm "add src"
  echo "unsaved" >> src/f

  run "$SCRIPT" feature src
  [ "$status" -eq 1 ]
  branch_missing feature
  [ "$(current_branch)" = "topic" ]
  grep -q "unsaved" src/f
}

@test "rejects an unknown option instead of passing it to git" {
  # `-f` reached `git checkout -f` and discarded local changes.
  echo "unsaved" >> README.md

  run "$SCRIPT" feature -f
  [ "$status" -eq 1 ]
  branch_missing feature
  grep -q "unsaved" README.md
  [[ "$output" == *"Unknown option: -f"* ]] || false
}

@test "rejects an invalid branch name before touching anything" {
  git checkout -q -b topic

  run "$SCRIPT" "bad..name"
  [ "$status" -eq 1 ]
  [ "$(current_branch)" = "topic" ]
  [[ "$output" == *"not a valid branch name"* ]] || false
}

@test "works in a repo without an origin remote" {
  git remote remove origin

  run "$SCRIPT" feature
  [ "$status" -eq 0 ]
  [ "$(current_branch)" = "feature" ]
  [[ "$output" == *"No 'origin' remote"* ]] || false
}

@test "carries on with the local base when origin can't be reached" {
  git remote set-url origin "$TMP/gone.git"

  run "$SCRIPT" feature
  [ "$status" -eq 0 ]
  [ "$(current_branch)" = "feature" ]
  [[ "$output" == *"Could not fetch origin"* ]] || false
  [[ "$output" != *"Pulling"* ]] || false
}

@test "reports a failed initial commit but keeps the branch" {
  printf '#!/bin/sh\nexit 1\n' > .git/hooks/commit-msg
  chmod +x .git/hooks/commit-msg

  run "$SCRIPT" feature main "Start the feature"
  [ "$status" -eq 1 ]
  branch_exists feature
  [ "$(current_branch)" = "feature" ]
  [[ "$output" == *"initial commit failed"* ]] || false
  [[ "$output" != *"created successfully"* ]] || false
}

# --- Help and environment --------------------------------------------------

@test "prints usage and creates nothing without a branch name" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]] || false
  [ "$(git branch --format='%(refname:short)')" = "main" ]
}

@test "--help prints usage even with other arguments" {
  run "$SCRIPT" feature --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]] || false
  branch_missing feature
}

@test "errors when run outside a git repository" {
  cd "$TMP"
  run "$SCRIPT" feature
  [ "$status" -eq 1 ]
  [[ "$output" == *"Not inside a git repository"* ]] || false
}

# --- Terminal safety -------------------------------------------------------

# Names someone else controls, with an OSC "set window title" sequence, a
# BEL, and an 8-bit CSI in them.
ESC_NAME=$'evil\033]0;PWNED\007\302\233name'

# Fails when $1 holds an ESC, BEL or 8-bit CSI other than the script's own
# color codes (ESC "[" digits "m"). A positive check on purpose: bats does
# not fail a test on a `! cmd` line unless it is the last one.
no_foreign_escape() {
  local stripped
  stripped=$(printf '%s' "$1" | LC_ALL=C sed -E $'s/\033\\[[0-9;]*m//g')
  [[ "$stripped" != *$'\033'* && "$stripped" != *$'\007'* && "$stripped" != *$'\302\233'* ]] || false
}

@test "a pulled file name can't send escape sequences to the terminal" {
  # git prints the name quoted, as the text "\033]0;..."; echo -e used to
  # turn that text back into real escape bytes.
  [ -d "$TMP/other" ] || git clone -q "$TMP/remote.git" "$TMP/other"
  (
    cd "$TMP/other"
    touch "$ESC_NAME"
    git add . && git commit -qm "add a file"
    git push -q origin main
  )

  run "$SCRIPT" my-feature
  [ "$status" -eq 0 ]
  no_foreign_escape "$output"
  [[ "$output" == *"evil"* ]] || false
}

@test "git_log strips control characters but keeps the text around them" {
  # Covers what git passes through unquoted, like "remote:" lines and
  # commit subjects. Load just the color variables and helpers.
  eval "$(sed -n '/^BOLD=/,/^}/p' "$SCRIPT")"

  run git_log "$ESC_NAME"$'\tcafé'
  [ "$status" -eq 0 ]
  no_foreign_escape "$output"
  [[ "$output" == *"evil]0;PWNEDname café"* ]] || false
}
