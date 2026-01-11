# zapret-macos-easy

A small “Flowseal-like” wrapper for running **zapret on macOS**: a simple interactive menu that can install upstream zapret, set up PF anchors, install lists, apply `tpws` strategies, and start/stop the service.

This is **not a fork of zapret**. It is a convenience wrapper around the upstream project ([bol-van/zapret](https://github.com/bol-van/zapret)) to avoid doing PF and config edits by hand.

The "one button" idea is inspired by: [Flowseal/zapret-discord-youtube](https://github.com/Flowseal/zapret-discord-youtube)

## Features

- **Upstream install/update**: installs (or updates) bol-van/zapret into `/opt/zapret` (with backups).
- **List install/update (profiles)**: choose a list profile and copy its `*.txt` files into `/opt/zapret/ipset/` with backups.
- **PF fix-up**: creates or patches `/etc/pf.conf` by adding `rdr-anchor "zapret"` and `anchor "zapret"` in the correct PF section order (without breaking `amn/*` if present).
- **Strategies (tpws-only, user-extensible)**: choose any strategy from `./bin/strategies/*.json`; the wrapper writes `TPWS_*` settings into `/opt/zapret/config`.
- **QUIC/HTTP3 toggle**: optionally blocks UDP/443 via a zapret PF anchor so services fall back to TCP/443 and go through `tpws`.
- **Start/Stop/Restart/Status**: uses `/opt/zapret/init.d/macos/zapret`.

## Requirements

- macOS (Darwin)
- **Root access** (`sudo`) — required for PF and `/opt/zapret`
- `python3` (used for safe patching of `/etc/pf.conf` and `/opt/zapret/config`)
- For upstream install/update:
  - preferred: `git`
  - fallback: `curl` + `tar`

## macOS specifics (important)

On macOS, upstream zapret uses **`tpws` + PF**. This is not `winws/nfqws`, so some Windows-only UDP/QUIC "fake" techniques do not apply. The typical workaround here is **blocking QUIC (UDP/443)** plus `tpws` TLS/HTTP tampering options.

## Quick start

1) Put your list files into `./lists/` (see `./lists/README.md`).
2) Run the entrypoint:

```bash
chmod +x ./service.sh
./service.sh
```

3) In the service menu, typical order:

- **Auto** (recommended) - will install/update upstream if needed, install lists, try strategies, and pick the first passing tests.
- Or **Advanced** (manual): Install/Update upstream → Install/Update lists → Apply strategy → Ensure PF root config → Restart

## Project layout

- `service.sh`: Entrypoint (menu + CLI)
- `bin/`: implementation modules (PF, upstream install, lists, strategies, service control)
- `bin/strategies/`: strategy definitions (`*.json`)
- `lists/`: list files and/or helper scripts; optionally `lists/profiles/<name>/` for multiple list sets
- `utils/targets.txt`: URLs used by Auto/tests

## CLI utility

There is a small CLI helper inspired by Flowseal’s service concept:

```bash
./service.sh diag
./service.sh test all
./service.sh auto
./service.sh status
./service.sh check-updates
./service.sh toggle-auto-update
./service.sh update-discord-hosts
./service.sh update-ipset-list
./service.sh update-hosts-file
```

## Discord helpers

For convenience (similar to Flowseal’s cache cleanup idea), there are helper commands:

```bash
./service.sh discord-hostlist
./service.sh discord-hosts
./service.sh discord-clear-cache
./service.sh discord-kill
```

### Discord "Update hosts file" (what it means on macOS here)

Flowseal’s menu has an **Update hosts file** item for Discord voice.
In this macOS wrapper, **Update Hosts File** updates `/etc/hosts` using a managed marker block:

- `# >>> zapret-macos-easy discord`
- `# <<< zapret-macos-easy discord`

Run:

```bash
./service.sh update-hosts-file
```

To remove the managed block:

```bash
./service.sh update-hosts-file --remove
```

The upstream zapret hostlist helper still exists as a separate command:

```bash
./service.sh update-discord-hosts
```

## What the "upstream install/update" option does

- Downloads [bol-van/zapret](https://github.com/bol-van/zapret) into a temporary directory (via **git** if available, otherwise via **curl+tar**).
- If `/opt/zapret` already exists, it is moved to a timestamped backup (e.g. `/opt/zapret.bak.YYYYMMDD-HHMMSS`).
- Moves the new upstream directory into `/opt/zapret`.
- Tries to run upstream install/build scripts if they exist (`install_bin.sh` or `install_easy.sh`) as a **best effort** step.

## What this modifies

- `/etc/pf.conf` (backup is created; the file is created/patched)
- `/opt/zapret/config` (backup is created; the file is patched)
- `/opt/zapret/ipset/*` (lists are copied; backups are created)
- `/opt/zapret/init.d/macos/custom.d/10-block-quic` (created/removed for QUIC blocking)

## Notes

- You need **root** (`sudo`) because PF and `/opt/zapret` are system-level.
- The upstream install step requires **network access**.
- Always keep a way to revert PF changes if you use a custom firewall setup.

## Uninstall / Rollback

This wrapper does not remove upstream backups automatically.

- To stop zapret: use the menu **Stop zapret**
- To revert upstream: rename one of the `/opt/zapret.bak.*` directories back to `/opt/zapret`
- To revert PF changes: restore `/etc/pf.conf.bak.*` (and reload PF)
