# future-todo

Parked on purpose. Not a commitment to build.

- Resource Graph inventory (apidocs/index.md). One KQL query across subs/regions; direct GET stays the fidelity path.
- Effective NSG on a NIC (applied rules, not the NSG document).
- Optional NSG compare mode that treats paired regional CIDRs as equal. Offered once; not requested.
- VM snapshot command. Preferred API is a restore point on a restore point collection (coordinated disks). Per-disk snapshot via `azcli --rw rest` already works. See the 2026-12-02 status note in AI-CRIBNOTES.txt only for the pin fact; the design is not copied here.
- Shared Azure long-running-operation poller. vm power and rest return on HTTP 202 and do not follow Azure-AsyncOperation.
- vm wait: do not treat starting as online or stopping/deallocating as offline. Status tables can keep the coarse buckets.
- Own public client app instead of the Azure CLI first-party client id. PKCE remains the long-term auth goal; device/az/sp stay.
- Push local master when asked. As of 2026-12-02 the branch was ahead of github/master; do not push without an explicit yes.
