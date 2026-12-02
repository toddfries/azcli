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
