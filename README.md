# azcli

Azure control-plane client in Perl. It signs in, lists what is in a subscription, and (with an explicit write flag) creates the pieces of a Linux VM: resource group, network, NIC, Debian VM, managed disk, disk snapshot, and restore point. NSG and VM compare across two regions, the activity log, and ASR status are still here.

**GET by default.** Inventory, compare, status, wait, and activity log only GET. PUT, POST, PATCH, and DELETE require `azcli --rw` (or `--read-write`, or `AZCLI_RW=1`). OAuth is not Azure RBAC; writes still need Contributor or the specific data action. The ARM token is not a blob token.

**Cost.** `azcli --dry-run` prints what a write would add and does not change Azure. A priced line reads the public retail price for that sku and region. `--cost-period hour` or `month` (default month, 730 hours) selects the period. `azcli cost total` sums every priced object the resource list can see. `azcli cost compare` places that sum next to Azure Cost Management month-to-date actual. A section with no rate, or an object missing its sku, size, or used bytes, is a gap, so totals stay incomplete until every line has a rate. `azcli cost sections` lists what is still missing.

## License

ISC-style terms: see `LICENSE`. The same copyright and permission notice must appear at the top of every Perl file (`bin/`, `lib/`, `t/`). New code should copy the header from `bin/azcli` or `AGENTS.md`; `t/license.t` enforces this.

## Quick start

```bash
# optional: conf/azcli.local.json (gitignored) with your tenant/sub, or env:
#   export AZCLI_TENANT=... AZCLI_SUB=...

./bin/azcli login             # auto: device, then pkce
./bin/azcli login --mode mi   # on a VM: system-assigned identity
./bin/azcli subs
./bin/azcli vm status
./bin/azcli --rw vm power --rg RG --name VM --action shutdown   # stop, then deallocate
./bin/azcli --rw vm power --rg RG --name VM --action start      # allocate and boot
./bin/azcli --rw vm restorepoint --rg RG --name VM               # restore point vmcli-helloworldN
./bin/azcli resource list --type Microsoft.Compute/virtualMachines
prove -l t/*.t             # regression suite

# Debian VM, then stop, deallocate, restore point, and a disk snapshot.
# vm create always boots the guest. shutdown is powerOff then deallocate.
# vm restorepoint copies every disk on the VM. snapshot create copies one disk.
./bin/azcli --rw group create --name RG --location eastus
./bin/azcli --rw vnet create --rg RG --name VNET --location eastus --prefix 10.0.0.0/16
./bin/azcli --rw subnet create --rg RG --vnet VNET --name SUBNET --prefix 10.0.0.0/24
./bin/azcli --rw nsg create --rg RG --name NSG --location eastus
./bin/azcli --rw nsg rule add --rg RG --nsg NSG --name ssh --priority 100 --dest-port 22
./bin/azcli --rw public-ip create --rg RG --name PIP --location eastus
./bin/azcli --rw nic create --rg RG --name NIC --location eastus \
  --vnet VNET --subnet SUBNET --nsg NSG --public-ip PIP
./bin/azcli --rw vm create --rg RG --name VM --location eastus --nic NIC \
  --ssh-key-file ~/.ssh/id_ed25519.pub
./bin/azcli --rw vm power --rg RG --name VM --action shutdown
./bin/azcli --rw vm restorepoint --rg RG --name VM
./bin/azcli vm disks --rg RG --name VM
./bin/azcli --rw snapshot create --rg RG --name SNAP --location eastus --disk DISK_ID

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
- Human recreate steps: [`man/azcli.1`](man/azcli.1.md), [`man/azcli-setup.7`](man/azcli-setup.7.md), [`man/azcli-login.7`](man/azcli-login.7.md), [`man/azcli-nsg.7`](man/azcli-nsg.7.md)

```bash
mandoc -a man/azcli-setup.7
```

## Layout

| Path | Role |
|------|------|
| `bin/azcli` | CLI. Control plane: `group`, `resource`, `disk`, `snapshot`, `vnet`, `subnet`, `public-ip`, `network`, `storage`, plus `nsg`, `nic`, `vm`. Also `login`, `subs`, `activity`, `asr`, `rest`. |
| `lib/Azure/*` | Auth, HTTP, ARM helpers, resources, compute, network, storage, DR diff |
| `conf/` | Non-secret templates + example pair maps |
| `apidocs/` | compressed ARM facts |
| `man/` | mandoc pages; `make man_md` writes the `.md` next to each page and links citations |
| `t/` | regression tests |

## Auth

Short-term: any mode that works. Long-term: PKCE + your public app reg.

See **[azcli-setup(7)](man/azcli-setup.7.md)** for step-by-step portal and CLI instructions.
