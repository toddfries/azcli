# apidocs
agent: open index then ONLY topic file(s) needed. never bulk-read. fetch Learn only on miss→munge→write topic.
goal: Azure control plane for this subscription. DR compare (NSG + VM, two regions) stays. auth A=pkce B=device, plus sp. The resources list is ARM. inventory updates reads one Resource Graph table.
# map
auth|oauth2.md scopes.md token-cache.md
arm|subscriptions.md pagination.md resources.md groups.md
network|nsg.md nsg-rules.md nic.md vnet.md subnet.md public-ip.md https-inventory.md
inventory|machine.md ip.md updates.md
compute|vm.md vm-instance-view.md vm-power.md vm-create.md vm-restore-point.md disk.md disk-snapshot.md disk-upload.md
storage|account.md blob.md
monitor|activity-log.md disk-io.md
recovery|asr.md backup.md
cost|report.md
dr|nsg-compare.md vm-compare.md mac-nic-preserve.md
# write gate
default GET-only; azcli --rw or AZCLI_RW=1 enables PUT/POST/PATCH/DELETE (AGENTS.md)
# pins
resources|2021-04-01
disk+snapshot|2024-03-02
vm|2024-03-01
network|2023-09-01
storageAccounts|2023-05-01
blob data|x-ms-version 2023-11-03
# todo
resource-graph|KQL across subs; see arm/resource-graph.md. not a client yet
effective-nsg|NIC applied rules later
cost-rates|retail prices for public-ip vm vm-power disk snapshot lb nat private-endpoint appgw (cost/report.md). still missing: restore-point disk-transfer storage-account blob asr rest
