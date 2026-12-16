# session state

handbook: agent-core
index_last: 2026-10-29
ingested: 2026-12-02
note: full ingest; no prior session-state in this repo. Change log has no entries after 2026-10-29.
local_clone: /home/todd/git/sw/agent-core

## 2026-12-02 control plane
Goal moved from DR reader to the subscription control plane.
Added group, resource list, disk, disk snapshot, vnet, subnet, public IP, network read, NSG rules, NIC/NSG create, Debian vm create, disk VHD transfer via SAS, storage account and blob data plane.
Resource Graph is explained in apidocs/arm/resource-graph.md and is not a client.
VM create still boots the guest; shutdown then deallocate is the existing power command.

## 2026-12-02 cost report
Collector is Azure::Cost. azcli cost sections|total|compare and --dry-run --cost-period hour|month.
Gaps are unpriced sections, not zeros. Free lines are groups, vnets, subnets, NSGs, rules, NICs, route tables, containers, and key listing.
No priced backfill was started. The cutoff was 15:45 CST and the clock was already past it.

## 2026-12-02 az removed
azcli no longer calls the az program. Login is device, then PKCE, or sp.
--mode az is rejected. An expired cache saved with mode az must be replaced by azcli login.
scripts/asr-mac-drill.sh is gone; it only drove az.

## 2026-12-02 vm restorepoint
The VM restore-point command is `azcli vm restorepoint`. Disk snapshots stay `snapshot create`.
`vm snapshot` is not a command.

## 2026-12-02 resource graph
Left in future-todo. Not required for costing.
cost total uses the ARM resources list. cost compare uses Cost Management query.

## 2026-12-03 inventory https
`azcli inventory https` lists TLS connect targets and inbound NSG rules that allow port 443 to a VM.
Storage public endpoints have a hostname and port 443 and an empty address. Private endpoints fill the address. Service endpoints are subnet routes and have neither address nor port.

## 2026-12-11 backup and managed identity
`azcli login --mode mi` reads the system-assigned identity from IMDS and stores no refresh token.
`azcli backup items|points` lists Recovery Services protected items and recovery points (API 2023-04-01).
`azcli --rw backup trigger` starts one IaasVMBackupRequest. A 403 stops. It waits for a new recovery point with both an instant-restore tier and a vault tier.
`azcli --rw backup trigger --until snapshot` returns when the Take Snapshot task has completed and a new recovery point has an instant-restore tier. The vault copy continues after the command returns. `--until vault` remains the default.
An HTTP response with ExpiredAuthenticationToken refreshes the cached bearer once and retries that call. Success is silent. The command exits when the refresh fails.
`azcli login --mode mi` is the on-VM system-assigned identity. auto does not try it. Use that login before `backup trigger` and `vm restorepoint`. `snapshot create` is a separate disk snapshot.
`make man_md` rewrites citations: a roff page in `man/` links to its `.md`, and any other `name(section)` links to `https://man.openbsd.org/name.section`.
`backup jobs` lists Recovery Services jobs. `backup job --job-id` reads one job, including its tasks. `backup restore` posts IaasVMRestoreRequest. `--recovery-type` is required. `original` overwrites the source VM. `restore-disks` does not replace it. Dry-run does not call Azure. A 403 stops. HTTP 202 is not finished.
Retail prices cover public-ip, vm, vm-power, disk, snapshot, lb, nat, private-endpoint, and appgw when the sku, region, and size are present. restore-point, disk-transfer, storage-account, blob, asr, and rest stay gaps.
`azcli vm diskio` prints a disk key, then one line per interval. Six columns per disk, each 5 characters: r/s, w/s, rB/s, wB/s, rB, wB. Values past 99999 scale as k=1000, M=1e6, G=1e9, T=1e12. Omitting the number prints one line per closed minute. `azcli vm diskio 10` prints one line per 10 minutes. `azcli vm vmstat` prints one line per closed minute for Percentage CPU, available memory, and the summed disk rates.
`inventory oslevel` lists each VM's OS disk type, the guest agent's osName and osVersion, and the image. Each VM that remains after the filters is one instance view GET. The subscription status list is not used for those guest fields. `inventory software` lists Defender for Cloud software inventory. With no filter each command lists the subscription. `--location`, `--rg`, and `--name` narrow either list. `vm list` and `vm get` still omit those fields. `inventory ip` lists each allocated address once, with the NIC, the VM, and an includes column of every designation that fits (public, private, prefix, vm, vng, fw, nat, lb, appgw, pe, bastion). `--include` keeps rows that match any named designation. `nsg get --format git` and `--format csv` print a stable custom-rule table. The etag stays on `--format json`. `rg` is the same command as `group`. `nsg list` already lists every NSG in the subscription. `examples/nsg2git -d DIR` writes `t-<tenant>/rg-<group>/nsg-<name>/<direction>.nsg` for each enabled subscription by calling Azure::Subs and Azure::Network::NSG in this process.
`inventory updates` lists each pending OS update from the latest Update Manager assessment. CLASS is critical, security, or other. The command reads Resource Graph and does not start a scan. The query asks for resultFormat objectArray. `--class` keeps one bucket. Windows and Linux share that list. A VM with nothing pending is omitted.
`vm diskio N` prints one line per N minutes, aligned to the UTC epoch. The row clock is `HH:MM:SS` UTC of the interval start. r/s, w/s, rB/s, and wB/s are averages of the PT1M samples in the interval. rB and wB are bytes in the interval (rate times 60, summed). A minute that published nothing is left out of both. An interval missing a minute waits while its last minute is still inside the next poll. Omitting N prints one line per minute with those same six columns. `vm vmstat` still prints every closed minute once, with the same date header. A repeating interval sleeps N minutes and queries that sleep plus four minutes of overlap.
Tenant resource names stay in gitignored `local/`.

## 2026-12-03 distribution
Makefile.PL version is $Azure::VERSION 0.0.1. extra_docs installs man pages and the example configs with cp.
The OpenBSD package is /usr/ports/packages/amd64/all/azcli-0.0.1.tgz. The port directory is /usr/ports/openbsd-wip/sysutils/azcli and is not committed in this repo.
Milestone mail sent: azcli: package 0.0.1.

## 2026-12-02 vm resources
`azcli vm resources` walks one VM: NIC, subnet, vnet, NSG, disks, snapshots of those disks, and restore point collections sourced from the VM.
Points are on the collection GET with `$expand=restorePoints`.

## 2026-12-02 vnet list
vnet list and public-ip list passed the access token as the subscription.
The subs are plain functions. _pkg_call passes the token in the first argument.
Absent LRO headers are read in scalar context so Location stays Location.
vm power posts {}. A succeeded restore point with sourceMetadata disk ids is ready when instanceView is absent.
