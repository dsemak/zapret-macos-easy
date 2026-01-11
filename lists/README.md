# Lists folder

This directory contains list files that `service.sh` can copy into the upstream zapret installation:

- Source: `./lists/*`
- Destination: `/opt/zapret/ipset/*`

`service.sh` does **not** generate lists by itself. It only installs (copies) what you already have here.

## Minimal recommended set

If you use a typical setup, keep at least these files here (names matter):

- `list-general.txt`
- `list-exclude.txt`
- `list-google.txt`
- `ipset-all.txt`
- `ipset-exclude.txt`

## Optional files

Depending on your upstream zapret configuration, you may also use:

- `zapret-hosts-user.txt`
- `zapret-hosts-user-exclude.txt`
- `zapret-hosts-user-ipban.txt`
- `zapret-ip-exclude.txt`
- `zapret-ip-user-ipban.txt`

## Scripts in this folder

This repo may include helper scripts (e.g. `get_*.sh`) for fetching/building lists. They are **not** required for the wrapper to work.


