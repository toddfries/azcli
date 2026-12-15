# future-todo

Parked on purpose. Not a commitment to build.

- A general Resource Graph command (`azcli graph query`) is still parked. `inventory updates` already runs one fixed query against `patchassessmentresources`. Costing does not use this index: `cost total` reads the ARM resources list, and `cost compare` reads Microsoft.CostManagement/query.
- Effective NSG on a NIC (applied rules, not the NSG document).
- Optional NSG compare mode that treats paired regional CIDRs as equal. Offered once; not requested.
- `Azure::Arm::wait_lro` polls new disk, VM, network, and storage-account writes. Generic `rest` and `vm power` start/stop/deallocate/restart still return on HTTP 202. `vm power --action shutdown` and `vm restorepoint` keep their own polls.
- Own public client app instead of the built-in public client id. PKCE remains the long-term auth goal; device and sp stay.
- Push local master when asked. As of 2026-12-02 the branch was ahead of github/master; do not push without an explicit yes.
- Cost rates that stay gaps. Retail prices cover public-ip, vm, vm-power, disk, snapshot, lb, nat, private-endpoint, and appgw when the object has the sku, region, and size. Still no rate, and still not zero: restore-point, disk-transfer, storage-account, blob, asr, rest. See apidocs/cost/report.md.
