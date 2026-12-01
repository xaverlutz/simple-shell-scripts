# 🗺️ Roadmap

Ideas for what to build next, roughly in the order they'd pay off. Nothing here is promised, and anything can be picked up in any order.

## 🧪 Hardening what's there

### Test `install.sh`

It's the one script every user runs, through `curl | bash` on their own Mac, and its line coverage is **0%**. The tricky parts are the ones most worth testing:

- `--only` narrowing the sparse checkout, remembering the selection, and `--all` undoing it
- the `--release`, `--main` and `--tag` channels, and `update_shell_scripts` following them
- refusing `--only` in a development clone, and only fast-forwarding there
- pruning links to scripts removed in a later release

A local bare repo with a few tags can stand in for GitHub, the same way `tests/delete_local_branch.bats` fakes its remote.

### Test `send_location.sh`

Also at **0%**. A fake `xcrun simctl` and a fake `curl` returning a canned OpenStreetMap response on `PATH` would cover the city lookup, the device-name matching, `--list` and `--clear`, without the network or a simulator.

### Make the bash 3.2 CI run use bash 3.2

The macOS job runs `TEST_SHELL=/bin/bash make test` to pin the suite to the bash macOS ships, but nothing reads `TEST_SHELL`. The scripts start with `#!/usr/bin/env bash`, so they run under whichever `bash` comes first on the runner's `PATH`. Putting a directory first on `PATH` that links `bash` to `/bin/bash` would make the step test what it says.

## 🌱 New scripts

### Git

- **`sync_branch`**: rebase the current branch onto a freshly pulled `main`, stashing and restoring uncommitted work. The other half of `create_branch`.
- **`pr`**: open the GitHub pull request for the current branch, or create it if there is none, and show its CI status. Built on `gh`.

### iOS Simulator

- **`sim_appearance`**: switch the booted Simulator between light and dark mode and Dynamic Type sizes, and set a clean status bar (9:41, full battery, full signal) for App Store screenshots, through `simctl ui` and `simctl status_bar`.
- **`sim_shot`**: take a screenshot or screen recording of the booted Simulator and copy it to the clipboard.
- **`sim_open`**: open a URL or deep link in the booted Simulator, or send it a push notification payload.
- **`sim_reset`**: erase one Simulator or all of them. (Deleting unavailable simulators is already `xcode_disk --clean simulators`.)

### Mac

- **`awake`**: keep the Mac awake for a while, or until a command finishes, using `caffeinate` with a countdown.
- **`port`**: show what's listening on a port and offer to stop it.

## ✅ Done

- **`xcode_disk`**: what Xcode and the Simulator keep on disk, and cleaning it up. It replaces the separate `clean_derived_data` idea.
