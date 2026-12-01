<div align="center">

# 🐢 simple-shell-scripts

**Small, friendly shell scripts for Git, Xcode, the iOS Simulator and your Mac.**<br>
Install once per Mac, update with one command. They carry their shell everywhere.

[![CI](https://github.com/xaverlutz/simple-shell-scripts/actions/workflows/ci.yml/badge.svg)](https://github.com/xaverlutz/simple-shell-scripts/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/tag/xaverlutz/simple-shell-scripts?label=release&sort=semver&color=2ea44f)](https://github.com/xaverlutz/simple-shell-scripts/tags)
![macOS](https://img.shields.io/badge/macOS-zsh%20%26%20bash-555?logo=apple)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE.md)

</div>

---

## ✨ At a glance

| Command | What it does |
|---|---|
| 🌱 [`create_branch`](#-create_branch) | New branch from a freshly pulled `main`, optionally with a first commit |
| 🧹 [`delete_local_branch`](#-delete_local_branch) | Removes local branches whose remote branch is gone |
| 🧽 [`reset_build`](#-reset_build) | Deletes the `.build` folder of a Swift package |
| 💾 [`xcode_disk`](#-xcode_disk) | Shows what Xcode and the Simulator keep on your disk, and cleans it up |
| 📍 [`send_location`](#-send_location) | Sets the iOS Simulator's location from a city name |
| 📊 [`system_stats`](#-system_stats) | A live, animated dashboard of your Mac's CPU, GPU, memory, temperatures, power, network and disk |
| 🐢 [`update_shell_scripts`](#-staying-up-to-date) | Updates all of the above to the newest release |

## 🚀 Install

On any Mac, paste this into Terminal:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/xaverlutz/simple-shell-scripts/main/install.sh)"
```

That's it. The installer:

1. clones this repo to `~/.local/share/simple-shell-scripts`
2. checks out the newest release
3. links every script into `~/.local/bin`, without the `.sh`
4. adds `~/.local/bin` to your `PATH` in `~/.zshrc`, if it isn't there yet

Open a new terminal window and the commands are ready. The only requirement is the Xcode Command Line Tools (`xcode-select --install`).

### 🎯 Just one script

Only need one of them? Add `--only` with its name, and the clone checks out just that script (plus the installer), so only it gets linked:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/xaverlutz/simple-shell-scripts/main/install.sh)" install.sh --only send_location
```

Pick a few with commas, e.g. `--only create_branch,reset_build`. The selection is remembered, so `update_shell_scripts` keeps updating just those, and scripts added in later releases stay out. Change your mind any time:

```bash
update_shell_scripts --only reset_build   # swap the selection
update_shell_scripts --all                # check out and link everything
```

`--only` is for installs made this way. A clone you develop in (see below) stays whole.

### 🤲 Or install by hand

Prefer to see every step? Clone the repo wherever you keep code and link the scripts from there:

```bash
# 1. Clone it
git clone https://github.com/xaverlutz/simple-shell-scripts.git ~/Developer/simple-shell-scripts
cd ~/Developer/simple-shell-scripts

# 2. Link every script into ~/.local/bin, without the .sh
make link

# 3. Put ~/.local/bin on your PATH (skip if it's already there)
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
```

Because the commands are symlinks into your clone, updating is just a pull:

```bash
cd ~/Developer/simple-shell-scripts
git pull
make link        # picks up new scripts, removes links to deleted ones
```

`make link` also adds `update_shell_scripts`, which does exactly this for you from any folder.

<details>
<summary>Without make</summary>

```bash
mkdir -p ~/.local/bin
for f in *.sh; do
  [ "$f" = install.sh ] && continue   # the installer isn't a command
  ln -sf "$PWD/$f" ~/.local/bin/"${f%.sh}"
done
```

</details>

## 🐢 Staying up to date

```bash
update_shell_scripts
```

This moves to the newest `vX.Y.Z` release and relinks everything. New scripts appear on their own, and links to removed ones are cleaned up.

Each Mac remembers which channel it follows (turtle recall), so a plain `update_shell_scripts` keeps doing the same thing:

| Command | Follows |
|---|---|
| `update_shell_scripts --release` | Newest release. The default, slow and steady 🐢 |
| `update_shell_scripts --main` | Latest commit on `main`, for turtles in a hurry 🏃 |
| `update_shell_scripts --tag v1.0.0` | One version, forever. Head in the shell 🐚 |

Pre-release tags such as `v1.2.0-rc1` are skipped.

## 🧰 The scripts

### 🌱 `create_branch`

Fetches and pulls the base branch (`main` by default), then creates your new branch from it. Optionally makes a first commit, too (an empty one if nothing is staged). If the base branch can't be switched to or fast-forwarded, it stops (and switches you back) instead of branching off the wrong base. Without an `origin`, or offline, it uses the local base branch as it is.

```bash
create_branch my-feature                               # from main
create_branch my-feature develop                       # from develop
create_branch my-feature develop "Initial commit"      # …and commit
create_branch --on-base-branch my-feature              # from the current branch
```

### 🧹 `delete_local_branch`

Runs `git fetch --prune`, then deletes local branches whose upstream no longer exists on the remote. Branches that never had an upstream are left alone, and it asks before deleting anything.

```bash
delete_local_branch                    # look, ask, delete
delete_local_branch --dry-run          # only show what would go
delete_local_branch --force --yes      # include unmerged branches, don't ask
delete_local_branch --remote upstream  # compare against another remote
```

<details>
<summary>All options</summary>

| Option | Meaning |
|---|---|
| `-n`, `--dry-run` | List what would be deleted, then exit |
| `-f`, `--force` | Use `git branch -D`, deleting unmerged branches too |
| `-y`, `--yes` | Don't ask for confirmation |
| `--no-fetch` | Skip `git fetch --prune` and use the current refs |
| `--remote <name>` | Remote to check against (default: `origin`) |

</details>

### 🧽 `reset_build`

Deletes `.build` in the current folder. The classic "have you tried turning it off and on again" for Swift packages.

```bash
reset_build
```

### 💾 `xcode_disk`

Measures everything Xcode piles up: DerivedData, device support files, SwiftUI previews, caches, archives, simulators and simulator runtimes. Then it deletes the categories you name.

```bash
xcode_disk                                   # how much each category takes
xcode_disk --list derived                    # biggest DerivedData folders, by project
xcode_disk --clean safe                      # everything Xcode recreates by itself
xcode_disk --clean derived --older-than 30   # only projects untouched for 30 days
xcode_disk --clean simulators                # simulators whose runtime is gone
xcode_disk --clean archives --dry-run        # see what would go, delete nothing
```

| Category | What it is | `--clean safe` |
|---|---|:---:|
| `derived` | DerivedData: build products and indexes | ✓ |
| `device-support` | Symbols copied from your iPhone, Watch, TV or Vision Pro, copied again on the next connect | ✓ |
| `previews` | SwiftUI preview builds | ✓ |
| `sim-caches` | Simulator caches | ✓ |
| `caches` | Xcode and SwiftPM download caches | ✓ |
| `archives` | Your archives, which hold the dSYMs for symbolicating crashes of shipped builds | Only by name |
| `simulators` | Simulator devices. Cleaning deletes the ones whose runtime is gone | Only by name |
| `runtimes` | Simulator runtimes. Reported only; remove them in Xcode › Settings › Components | No |

It asks before deleting anything (`--yes` skips the question). With `--older-than`, an entry counts as unused only when nothing in its top two levels changed in that many days.

### 📍 `send_location`

Looks up a city with OpenStreetMap and sends its coordinates to your iOS Simulators. With no device given, every booted simulator gets it.

```bash
send_location "Tokyo"                      # every booted simulator
send_location "Paris" "iPhone 15 Pro"      # one simulator, by name
send_location "Springfield, Illinois"      # add a region to disambiguate
send_location --list                       # show booted simulators
send_location --clear                      # back to the real location
```

Needs `curl`, `python3` and Xcode.

### 📊 `system_stats`

A dashboard that stays open and refreshes itself, showing everything macOS reports without `sudo`:

- **CPU**: user and system load, a bar per core grouped by cluster, load averages
- **Thermals**: chip, board, SSD and battery temperatures, fan speeds, thermal pressure
- **Bluetooth**: battery levels of connected devices, like AirPods (left, right and case) and Magic keyboards and mice
- **Memory**, **GPU**, **power and battery**, **network**, **disk**, **system** facts and the **busiest processes**

Bars glide to each new value in green-to-red gradients, sparklines show the recent history, and a turtle strolls across the top: faster the busier your CPU is, sprinting under load, sweating when the chip runs hot, carrying a battery while charging and napping when the Mac is idle. By day it walks under the sun and clouds, by night under the moon and stars, with snow from December to February and fireworks on New Year's Eve.

```bash
system_stats                  # live dashboard, a sample every 2 s
system_stats -i 5 -F          # sample every 5 s, temperatures in °F
system_stats -t ocean         # colors: turtle, ocean, sunset or mono
system_stats --sky snow       # or day, night, fireworks; auto by default
system_stats --once           # print one snapshot and exit
```

| Key | Does |
|---|---|
| `q` | Quit |
| `p` | Pause |
| `1` … `9`, `0` | Hide or show a panel; each shows its number in its corner |
| `z`, then a number | Zoom that panel to full width with big history graphs (per core for the CPU); `z` or `Esc` goes back |
| `t` | Switch the color theme |
| `f` | Switch between °C and °F |

Set `SYSTEM_STATS_THEME` in your `~/.zshrc` to keep a theme. It uses two columns from 110 columns of width, and fills in as many panels as the window is tall.

macOS has no command for temperatures, fans or per-core load, so on first run `system_stats` compiles a small C helper that reads them through IOKit and caches it in `~/Library/Caches/simple-shell-scripts`. That needs the Xcode Command Line Tools; without them, everything else still works.

> [!TIP]
> Every script has a `--help` flag with the full details.

## 🛠️ Hacking on the scripts

Linked from your own clone (see [Install by hand](#-or-install-by-hand)), every edit takes effect immediately. You can also run the installer from that clone:

```bash
./install.sh
```

It links the clone the same way, and `update_shell_scripts` then pulls whatever branch the checkout is on, instead of switching to a release. It only fast-forwards, and skips the pull if the branch has no upstream.

<details>
<summary>Make targets</summary>

```bash
make link        # symlink scripts (and update_shell_scripts) into ~/.local/bin
make install     # copy instead of symlink (no updates)
make uninstall   # remove them again
make lint        # shellcheck + zsh -n
make test        # bats test suite (brew install bats-core)
make check       # lint + test
make coverage    # tests + line coverage report in coverage/ (COVERAGE_MIN=N to enforce)
```

`make coverage` traces bash scripts through `BASH_ENV` and zsh scripts through a DEBUG trap (see `tests/coverage/`), since kcov and friends don't do zsh. It prints a per-script table and writes `coverage/lcov.info` for editor gutters, plus `coverage/annotated/<script>` with every line marked `>` (ran) or `!` (never ran). On each pull request, CI also measures the base branch and comments with the coverage of both, per script, updating that one comment on every push.

</details>

<details>
<summary>Installer settings</summary>

| Variable | Default | Purpose |
|---|---|---|
| `BINDIR` | `~/.local/bin` | Where the commands are linked |
| `SIMPLE_SHELL_SCRIPTS_DIR` | `~/.local/share/simple-shell-scripts` | Where a fresh install clones to |

</details>

## 🗺️ What's next

Ideas for new scripts and the tests still missing are collected in [ROADMAP.md](ROADMAP.md).

## 🏷️ Releasing

Every Mac on the release channel picks up a new version the next time it runs `update_shell_scripts`. To publish one, tag `main` with the next `vX.Y.Z`:

- **On GitHub:** *Releases → Draft a new release*, create the tag on `main`, publish.
- **From the terminal:**

  ```bash
  git tag --no-sign -a v1.1.0 -m "v1.1.0" && git push origin v1.1.0
  ```

  Drop `--no-sign` if you have tag signing set up.

---

<div align="center">

Made with 🐢 by [Xaver Lutz](https://github.com/xaverlutz) · [MIT License](LICENSE.md)

</div>
