# apidocs
agent: open index then ONLY topic file(s) needed. never bulk-read. fetch Learn only on miss→munge→write topic.
goal: ARM read JSON; NSG + VM same-sub two-region DR compare. auth A=pkce B=device C=az-token. no resource-graph yet (todo).
# map
auth|oauth2.md scopes.md token-cache.md
arm|subscriptions.md pagination.md
network|nsg.md nic.md
compute|vm.md vm-instance-view.md vm-power.md vm-restore-point.md
monitor|activity-log.md
recovery|asr.md
dr|nsg-compare.md vm-compare.md mac-nic-preserve.md
# write gate
default GET-only; azcli --rw or AZCLI_RW=1 enables PUT/POST/PATCH/DELETE (AGENTS.md)
# todo
resource-graph|inventory KQL later
effective-nsg|NIC applied rules later
