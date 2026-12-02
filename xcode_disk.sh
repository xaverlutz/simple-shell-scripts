#!/usr/bin/env bash

# ---------------------------------------------------------------------------
# xcode_disk.sh — see what Xcode keeps on your disk, and clean it up
#
# Measures DerivedData, device support files, previews, caches, archives,
# simulators and simulator runtimes, then deletes the categories you name.
# Archives are never part of "safe": they hold the dSYMs needed to
# symbolicate crash reports from builds you shipped, so they are only
# deleted when asked for by name.
# ---------------------------------------------------------------------------

set -euo pipefail

SCRIPT_NAME=$(basename -- "$0")

# --- Colors ----------------------------------------------------------------
BOLD=""; DIM=""; GREEN=""; RED=""; YELLOW=""; CYAN=""; RESET=""
if { [ -t 1 ] || [ -t 2 ]; } && [ -z "${NO_COLOR:-}" ]; then
  BOLD=$'\033[1m'; DIM=$'\033[2m'
  GREEN=$'\033[0;32m'; RED=$'\033[0;31m'
  YELLOW=$'\033[0;33m'; CYAN=$'\033[0;36m'; RESET=$'\033[0m'
fi

log()     { printf '%s\n' "${BOLD}${CYAN}▶${RESET} $1"; }
success() { printf '%s\n' "${BOLD}${GREEN}✅ $1${RESET}"; }
error()   { printf '%s\n' "${BOLD}${RED}❌ $1${RESET}" >&2; }
warning() { printf '%s\n' "${BOLD}${YELLOW}⚠ $1${RESET}"; }
detail()  { printf '%s\n' "${DIM}  $1${RESET}"; }

# Folder names come from whoever named the project, scheme or package, so
# they can hold anything but "/". Tabs and newlines become spaces, so a name
# stays on one line of the list (whose lines are "size<TAB>name"), and other
# control characters are dropped, so no name can drive the terminal
# (retitle it, rewrite the screen, or set the clipboard via OSC 52).
clean_text() {
  local s="${1//[$'\t\n']/ }"
  s="${s//[[:cntrl:]]/}"
  # 8-bit controls (U+0080-U+009F, e.g. CSI): [[:cntrl:]] misses them
  # outside UTF-8 locales.
  s="${s//$'\302'[$'\200'-$'\237']/}"
  printf '%s' "$s"
}

# --- Categories ------------------------------------------------------------
DEV="$HOME/Library/Developer"
CACHES="$HOME/Library/Caches"

# The report's order. `--clean safe` expands to SAFE_CATEGORIES.
CATEGORIES="derived device-support previews sim-caches caches archives simulators runtimes"
SAFE_CATEGORIES="derived device-support previews sim-caches caches"

cat_note() {
  case "$1" in
    derived)        echo "DerivedData: build products and indexes" ;;
    device-support) echo "Symbols from your devices, copied again on connect" ;;
    previews)       echo "SwiftUI preview builds" ;;
    sim-caches)     echo "Simulator caches" ;;
    caches)         echo "Xcode and SwiftPM download caches" ;;
    archives)       echo "Your archives, needed to symbolicate shipped builds" ;;
    simulators)     echo "Simulator devices" ;;
    runtimes)       echo "Simulator runtimes, removed in Xcode › Settings › Components" ;;
  esac
}

# One folder per line.
cat_dirs() {
  case "$1" in
    derived)        echo "$DEV/Xcode/DerivedData" ;;
    device-support)
      local os
      for os in iOS watchOS tvOS visionOS; do
        echo "$DEV/Xcode/$os DeviceSupport"
      done ;;
    previews)       echo "$DEV/Xcode/UserData/Previews" ;;
    sim-caches)     echo "$DEV/CoreSimulator/Caches" ;;
    caches)         echo "$CACHES/com.apple.dt.Xcode"
                    echo "$CACHES/org.swift.swiftpm" ;;
    archives)       echo "$DEV/Xcode/Archives" ;;
    simulators)     echo "$DEV/CoreSimulator/Devices" ;;
  esac
}

plural() {
  if [ "$1" -eq 1 ]; then echo "$1 $2"; else echo "$1 $3"; fi
}

in_list() {
  case " $2 " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

# --- Options ---------------------------------------------------------------
CLEAN=""
LIST=""
OLDER_THAN=""
DRY_RUN=false
ASSUME_YES=false

show_help() {
  cat <<EOF

${BOLD}Usage:${RESET} ${SCRIPT_NAME} [OPTIONS]

  Show how much disk space Xcode, its caches and the iOS Simulator use,
  and clean up the categories you name.

${BOLD}OPTIONS:${RESET}
  -h, --help                Show this help message and exit
  -c, --clean <categories>  Delete the contents of these categories,
                            comma-separated; 'safe' means all that Xcode
                            recreates by itself (not archives)
  -l, --list <category>     Show the biggest entries of one category
      --older-than <days>   Only entries untouched for this many days
                            (with --clean or --list)
  -n, --dry-run             Show what --clean would delete, then exit
  -y, --yes                 Do not ask for confirmation

${BOLD}CATEGORIES:${RESET}
  derived          DerivedData                          (safe)
  device-support   iOS, watchOS, tvOS, visionOS support (safe)
  previews         SwiftUI preview builds               (safe)
  sim-caches       Simulator caches                     (safe)
  caches           Xcode and SwiftPM caches             (safe)
  archives         Xcode archives                       (only by name)
  simulators       Simulator devices; cleaning removes the unavailable ones
  runtimes         Simulator runtimes                   (report only)

${BOLD}EXAMPLES:${RESET}
  ${SCRIPT_NAME}
  ${SCRIPT_NAME} --list derived
  ${SCRIPT_NAME} --clean safe
  ${SCRIPT_NAME} --clean derived,simulators --dry-run
  ${SCRIPT_NAME} --clean archives --older-than 365

EOF
}

need_value() {
  [ "$2" -ge 2 ] || { error "$1 requires a value"; exit 1; }
}

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)    show_help; exit 0 ;;
    -c|--clean)   need_value "$1" $#; CLEAN="$2"; shift 2 ;;
    -l|--list)    need_value "$1" $#; LIST="$2"; shift 2 ;;
    --older-than) need_value "$1" $#; OLDER_THAN="$2"; shift 2 ;;
    -n|--dry-run) DRY_RUN=true; shift ;;
    -y|--yes)     ASSUME_YES=true; shift ;;
    *)
      error "Unknown argument: $1"
      show_help >&2
      exit 1 ;;
  esac
done

if [ -n "$CLEAN" ] && [ -n "$LIST" ]; then
  error "Use either --clean or --list, not both."
  exit 1
fi

if [ -n "$OLDER_THAN" ]; then
  case "$OLDER_THAN" in
    ''|*[!0-9]*|0) error "--older-than needs a number of days, e.g. --older-than 30"; exit 1 ;;
  esac
fi

# --- Measuring -------------------------------------------------------------
# Kilobytes used by a path, 0 if it doesn't exist. du still prints a total
# when some files are unreadable, so its exit status is ignored.
path_kb() {
  [ -e "$1" ] || [ -L "$1" ] || { echo 0; return; }
  { du -sk "$1" 2>/dev/null || true; } | awk 'END { print $1 + 0 }'
}

human() {
  awk -v k="$1" 'BEGIN {
    split("KB MB GB TB", u, " "); i = 1; v = k
    while (v >= 1024 && i < 4) { v /= 1024; i++ }
    if (i == 1) printf "%d %s", v, u[i]; else printf "%.1f %s", v, u[i]
  }'
}

# True when nothing in the top two levels of $1 changed in the last $2 days.
# The folder's own date alone misses builds that only touch files inside.
is_stale() {
  [ -z "$(find "$1" -maxdepth 2 -mtime "-$2" -print -quit 2>/dev/null)" ]
}

have_xcrun() { command -v xcrun >/dev/null 2>&1; }

# UDIDs of simulators whose runtime is gone, one per line.
unavailable_udids() {
  have_xcrun || return 0
  { xcrun simctl list devices unavailable 2>/dev/null || true; } \
    | sed -n 's/.*(\([0-9A-Fa-f-]\{36\}\)).*/\1/p'
}

# The runtimes' total in KB, from simctl's "Total Disk Images: 5 (42.1G)".
# Prints nothing when simctl can't tell.
runtimes_kb() {
  have_xcrun || return 0
  { xcrun simctl runtime list 2>/dev/null || true; } | awk '
    /Total Disk Images:/ && match($0, /\([0-9.]+ ?[KMGT]?B?\)/) {
      s = substr($0, RSTART + 1, RLENGTH - 2); gsub(/ /, "", s)
      sub(/B$/, "", s); unit = substr(s, length(s), 1)
      if (unit ~ /[KMGT]/) s = substr(s, 1, length(s) - 1); else unit = ""
      n = s + 0; f = 1 / 1024
      if (unit == "K") f = 1; else if (unit == "M") f = 1024
      else if (unit == "G") f = 1024 * 1024; else if (unit == "T") f = 1024 * 1024 * 1024
      printf "%d\n", n * f; exit
    }'
}

category_kb() {
  local total=0 d
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    total=$(( total + $(path_kb "$d") ))
  done <<< "$(cat_dirs "$1")"
  echo "$total"
}

# Entries of a folder category, NUL-separated, filtered by --older-than.
category_entries() {
  local d e
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    while IFS= read -r -d '' e; do
      if [ -n "$OLDER_THAN" ] && ! is_stale "$e" "$OLDER_THAN"; then
        continue
      fi
      printf '%s\0' "$e"
    done < <(find "$d" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
  done <<< "$(cat_dirs "$1")"
}

# DerivedData folders are "<Project>-<28 letters>"; show just the project.
display_name() {
  local name
  name=$(basename -- "$2")
  if [ "$1" = derived ]; then
    name=$(printf '%s' "$name" | sed 's/-[a-z]\{28\}$//')
  fi
  clean_text "$name"
}

validate_category() {
  if ! in_list "$1" "$CATEGORIES"; then
    error "Unknown category: $1"
    printf '%s\n' "  Categories: ${CATEGORIES// /, }, or safe" >&2
    exit 1
  fi
}

# --- Report ----------------------------------------------------------------
report() {
  log "Measuring what Xcode keeps on your disk ..."
  echo

  local total=0 c kb size mark note count
  for c in $CATEGORIES; do
    note=$(cat_note "$c")
    case "$c" in
      runtimes)
        kb=$(runtimes_kb)
        if [ -z "$kb" ]; then
          size="?"
          note="$note (simctl unavailable)"
        else
          size=$(human "$kb")
          total=$(( total + kb ))
        fi ;;
      *)
        kb=$(category_kb "$c")
        total=$(( total + kb ))
        if [ "$kb" -eq 0 ]; then size="-"; else size=$(human "$kb"); fi ;;
    esac

    if [ "$c" = simulators ]; then
      count=$(unavailable_udids | grep -c . || true)
      [ "$count" -gt 0 ] && note="$note, $count unavailable"
    fi

    if in_list "$c" "$SAFE_CATEGORIES"; then
      mark="${GREEN}✓${RESET}"
    elif [ "$c" = archives ]; then
      mark="${YELLOW}!${RESET}"
    else
      mark=" "
    fi

    printf '  %s %-16s %10s  %s\n' "$mark" "$c" "$size" "${DIM}${note}${RESET}"
  done

  printf '  %s\n' "${DIM}──────────────────────────────${RESET}"
  printf '    %-16s %10s\n' "${BOLD}Total" "$(human "$total")${RESET}"
  echo
  printf '  %s\n' "${GREEN}✓${RESET} Xcode recreates these: ${BOLD}${SCRIPT_NAME} --clean safe${RESET}"
  printf '  %s\n' "${YELLOW}!${RESET} Only deleted when named: ${BOLD}${SCRIPT_NAME} --clean archives${RESET}"
  printf '  %s\n' "  Look inside one: ${BOLD}${SCRIPT_NAME} --list derived${RESET}"
  echo
}

# --- List ------------------------------------------------------------------
LIST_LIMIT=25

list_category() {
  local c="$1" e kb lines shown=0 total=0
  validate_category "$c"

  case "$c" in
    runtimes)
      have_xcrun || { error "xcrun not found; runtimes need Xcode."; exit 1; }
      xcrun simctl runtime list
      return ;;
    simulators)
      local udids
      udids=$(unavailable_udids)
      if [ -z "$udids" ]; then
        success "No unavailable simulators."
      else
        log "Unavailable simulators (removed by --clean simulators):"
        while IFS= read -r e; do
          detail "$(printf '%10s  %s' "$(human "$(path_kb "$DEV/CoreSimulator/Devices/$e")")" "$e")"
        done <<< "$udids"
      fi
      return ;;
  esac

  lines=""
  while IFS= read -r -d '' e; do
    kb=$(path_kb "$e")
    lines+="$kb"$'\t'"$(display_name "$c" "$e")"$'\n'
  done < <(category_entries "$c")

  if [ -z "$lines" ]; then
    success "Nothing in $c${OLDER_THAN:+ older than $OLDER_THAN days}."
    return
  fi

  log "Biggest entries in ${BOLD}$c${RESET}${OLDER_THAN:+ untouched for $OLDER_THAN days}:"
  local count
  count=$(printf '%s' "$lines" | grep -c .)
  while IFS=$'\t' read -r kb e; do
    # Only a plain number goes into $(( )): bash runs $(...) found in an
    # array subscript there, e.g. in a value like "X[$(cmd)]".
    case "$kb" in ''|*[!0-9]*) continue ;; esac
    total=$(( total + kb ))
    if [ "$shown" -lt "$LIST_LIMIT" ]; then
      printf '  %10s  %s\n' "$(human "$kb")" "$e"
      shown=$((shown + 1))
    fi
  done <<< "$(printf '%s' "$lines" | sort -t $'\t' -k1,1nr)"
  [ "$count" -gt "$shown" ] && detail "… and $((count - shown)) more"
  printf '  %10s  %s\n' "$(human "$total")" "${BOLD}in $(plural "$count" entry entries)${RESET}"
}

# --- Clean -----------------------------------------------------------------
clean() {
  local requested="" c item

  # Expand "safe", validate, keep the report's order, drop duplicates.
  for item in $(printf '%s' "$CLEAN" | tr ',' ' '); do
    if [ "$item" = safe ]; then
      requested="$requested $SAFE_CATEGORIES"
      continue
    fi
    validate_category "$item"
    if [ "$item" = runtimes ]; then
      error "Runtimes can't be cleaned here."
      printf '%s\n' "  Remove them in Xcode › Settings › Components, or with 'xcrun simctl runtime delete <id>'." >&2
      exit 1
    fi
    requested="$requested $item"
  done

  local selected=""
  for c in $CATEGORIES; do
    in_list "$c" "$requested" && selected="$selected $c"
  done
  if [ -z "$selected" ]; then
    error "--clean needs at least one category, e.g. --clean derived"
    exit 1
  fi

  log "Looking for things to delete ..."

  local paths=() kbs=() udids=() sim_kbs=() total=0 count=0 e kb n ckb
  for c in $selected; do
    if [ "$c" = simulators ]; then
      [ -n "$OLDER_THAN" ] && warning "--older-than does not apply to simulators; all unavailable ones count."
      if ! have_xcrun; then
        warning "xcrun not found — skipping simulators."
        continue
      fi
      n=0; ckb=0
      while IFS= read -r e; do
        [ -n "$e" ] || continue
        kb=$(path_kb "$DEV/CoreSimulator/Devices/$e")
        udids+=("$e"); sim_kbs+=("$kb"); n=$((n + 1)); ckb=$((ckb + kb))
        [ "$DRY_RUN" = true ] && detail "$(printf '%10s  %s' "$(human "$kb")" "simulators/$e")"
      done <<< "$(unavailable_udids)"
    else
      n=0; ckb=0
      while IFS= read -r -d '' e; do
        kb=$(path_kb "$e")
        paths+=("$e"); kbs+=("$kb"); n=$((n + 1)); ckb=$((ckb + kb))
        [ "$DRY_RUN" = true ] && detail "$(printf '%10s  %s' "$(human "$kb")" "$c/$(display_name "$c" "$e")")"
      done < <(category_entries "$c")
    fi
    total=$((total + ckb)); count=$((count + n))
    printf '  %-16s %10s  %s\n' "$c" "$(human "$ckb")" "${DIM}$(plural "$n" item items)${RESET}"
  done

  if [ "$count" -eq 0 ]; then
    success "Nothing to delete${OLDER_THAN:+ older than $OLDER_THAN days}!"
    exit 0
  fi

  if [ "$DRY_RUN" = true ]; then
    warning "Dry run — would free about $(human "$total"). Nothing was deleted."
    exit 0
  fi

  if pgrep -x Xcode >/dev/null 2>&1; then
    warning "Xcode is open and may recreate some files right away. Quit it for a full sweep."
  fi

  # --- Confirm ---
  if [ "$ASSUME_YES" != true ]; then
    if [ ! -t 0 ]; then
      error "Refusing to delete without confirmation. Re-run with --yes (or --dry-run)."
      exit 1
    fi
    printf '%s' "${BOLD}Delete $count item(s), about $(human "$total")? [y/N] ${RESET}"
    local reply
    read -r reply
    case "$reply" in
      [yY]|[yY][eE][sS]) ;;
      *) warning "Aborted — nothing was deleted."; exit 1 ;;
    esac
  fi

  # --- Delete ---
  local failed=0 freed=0 i
  # Bash 3.2 treats "${arr[@]}" of an empty array as unset under set -u.
  if [ ${#paths[@]} -gt 0 ]; then
    for i in "${!paths[@]}"; do
      # rm on a symlink removes the link, never what it points to.
      rm -rf -- "${paths[$i]}" 2>/dev/null || true
      if [ -e "${paths[$i]}" ] || [ -L "${paths[$i]}" ]; then
        failed=$((failed + 1))
        error "Could not delete $(clean_text "${paths[$i]}")"
      else
        freed=$((freed + kbs[i]))
      fi
    done
  fi

  if [ ${#udids[@]} -gt 0 ]; then
    log "Deleting ${#udids[@]} unavailable simulator(s) ..."
    if ! xcrun simctl delete unavailable; then
      failed=$((failed + 1))
      error "xcrun simctl delete unavailable failed."
    fi
    # Count only the simulators whose folders are actually gone.
    for i in "${!udids[@]}"; do
      [ -e "$DEV/CoreSimulator/Devices/${udids[$i]}" ] || freed=$((freed + sim_kbs[i]))
    done
  fi

  if [ "$failed" -gt 0 ]; then
    warning "Freed about $(human "$freed"), but $failed item(s) could not be deleted."
    exit 1
  fi
  success "Freed about $(human "$freed")!"
}

# --- Main ------------------------------------------------------------------
if [ -n "$LIST" ]; then
  list_category "$LIST"
elif [ -n "$CLEAN" ]; then
  clean
else
  report
fi
