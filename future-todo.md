# future-todo

Parked on purpose. Not a commitment to build.

- Resource Graph (apidocs/arm/resource-graph.md). Parked. Not used for costing: `cost total` reads the ARM resources list, and `cost compare` reads Microsoft.CostManagement/query. Graph is a cross-subscription Kusto index of resources and is not a client yet.
- Effective NSG on a NIC (applied rules, not the NSG document).
- Optional NSG compare mode that treats paired regional CIDRs as equal. Offered once; not requested.
- `Azure::Arm::wait_lro` polls new disk, VM, network, and storage-account writes. Generic `rest` and `vm power` start/stop/deallocate/restart still return on HTTP 202. `vm power --action shutdown` and `vm restorepoint` keep their own polls.
- Own public client app instead of the built-in public client id. PKCE remains the long-term auth goal; device and sp stay.
- Push local master when asked. As of 2026-12-02 the branch was ahead of github/master; do not push without an explicit yes.
- Cost rates. The collector is in place (`azcli cost`, `azcli --dry-run`, apidocs/cost/report.md). Sections that still need a rate, and must stay gaps rather than zeros: public-ip, vm, vm-power, disk, snapshot, restore-point, disk-transfer, storage-account, blob, lb, nat, private-endpoint, appgw, asr, rest. Already reported as free: group, vnet, subnet, nsg, nsg-rule, nic, route-table, storage-container, storage-keys. Backfill stopped at 15:45 CST on 2026-12-02 before any priced section was started.
