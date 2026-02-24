# Strategies

Strategies are **JSON** files in this directory. The interactive menu lists all `*.json` files here.

This wrapper applies strategies by writing `TPWS_*` settings into the upstream zapret config at:

- `/opt/zapret/config` (or `$ZAPRET_CONFIG`)

## JSON schema (minimal)

Required fields:

- `name` (string): Human-readable name shown in the menu.
- `tpws_opt` (string or array of strings): `TPWS_OPT` content.

Optional fields:

- `set` (object): Extra config key/value pairs to write into zapret config (values must be strings).

## Template variables inside `tpws_opt`

The following placeholders are replaced with real paths when applying a strategy:

- `{{LIST_GENERAL}}` → `/opt/zapret/ipset/list-general.txt`
- `{{LIST_EXCLUDE}}` → `/opt/zapret/ipset/list-exclude.txt`
- `{{LIST_GOOGLE}}` → `/opt/zapret/ipset/list-google.txt`
- `{{IPSET_ALL}}` → `/opt/zapret/ipset/ipset-all.txt`
- `{{IPSET_EXCLUDE}}` → `/opt/zapret/ipset/ipset-exclude.txt`

## Example

```json
{
  "name": "My strategy",
  "set": {
    "TPWS_PORTS": "\"80,443\""
  },
  "tpws_opt": [
    "--filter-tcp=80 --filter-l7=http --hostlist={{LIST_GENERAL}} --methodeol --new",
    "--filter-tcp=443 --filter-l7=tls --hostlist={{LIST_GENERAL}} --split-pos=1,midsld --disorder=tls"
  ]
}
```

## Auto mode strategy order

Auto mode chooses which strategies to try first by filename prefix:

- for YouTube: `youtube_tlsrec`, then `youtube_sniext`, then other `youtube*.json`, then `generic*.json`
- for Discord: `discord*.json` first, then `generic*.json`
- for generic: all strategies



