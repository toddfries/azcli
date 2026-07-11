# azcli

Read-only Azure ARM tooling in Perl: OAuth login, list subscriptions, list/get/compare NSGs (same sub, two regions) for DR.

**READ-ONLY.** This tool only GETs Azure Resource Manager data. It never creates, updates, or deletes resources.

## License

ISC-style terms: see `LICENSE`. The same copyright and permission notice must appear at the top of every Perl file (`bin/`, `lib/`, `t/`). New code should copy the header from `bin/azcli` or `AGENTS.md`; `t/license.t` enforces this.

## Quick start

```bash
# optional: conf/azcli.local.json (gitignored) with your tenant/sub, or env:
#   export AZCLI_TENANT=... AZCLI_SUB=...

./bin/azcli login          # auto: az → device → pkce
./bin/azcli subs
prove -l t/*.t             # regression suite

# two-region NSG compare (example names/prefixes — use your own)
./bin/azcli nsg list --location eastus
./bin/azcli nsg list --location westus
./bin/azcli nsg compare \
  --left-location eastus --right-location westus \
  --left-prefix 'rega.' --right-prefix 'regb.' \
  --map-file conf/nsg-pair-map.example.json --summary

# rule matching modes + text diff
./bin/azcli nsg compare \
  --left-location eastus --right-location westus \
  --left-prefix 'rega.' --right-prefix 'regb.' \
  --map-file conf/nsg-pair-map.example.json \
  --rule-mode all --summary
./bin/azcli nsg compare \
  --left-location eastus --right-location westus \
  --left-prefix 'rega.' --right-prefix 'regb.' \
  --map-file conf/nsg-pair-map.example.json \
  --rule-mode order --format text
```

`--rule-mode`: `name` (default, strict) · `name-loose` (ignore priority nums) · `order` (same action sequence; numbers may differ) · `semantic` (bag of actions) · `all`

## Config (keep secrets out of git)

| File | Purpose |
|------|---------|
| `conf/azcli.json` | Placeholder defaults only (safe to commit) |
| `conf/azcli.local.json` | **Your** tenant/sub (gitignored) |
| env `AZCLI_TENANT` / `AZCLI_SUB` / `AZCLI_CLIENT_ID` | Overrides |

Tokens: `~/.config/azcli/tokens.json` (0600, never commit).

## Docs (low token burn)

- Agent API memory: open `apidocs/index.md`, then **only the topic file(s) needed**.
- Human recreate steps (mandoc): `man/azcli.1`, `man/azcli-setup.7`, `man/azcli-login.7`, `man/azcli-nsg.7`

```bash
mandoc -a man/azcli-setup.7
```

## Layout

| Path | Role |
|------|------|
| `bin/azcli` | CLI |
| `lib/Azure/*` | Auth, HTTP, Subs, NSG, Diff, Opts |
| `conf/` | Non-secret templates + example pair maps |
| `apidocs/` | compressed ARM facts |
| `man/` | mandoc pages |
| `t/` | regression tests |
| `azcli`, `azcli2` | early prototypes (client_credentials) |

## Auth

Short-term: any mode that works. Long-term: PKCE + your public app reg.

See **azcli-setup(7)** for step-by-step portal and CLI instructions.
