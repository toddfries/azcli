# future-todo

Parked on purpose. Not a commitment to build.

- Resource Graph inventory (apidocs/index.md). One KQL query across subs/regions; direct GET stays the fidelity path.
- Effective NSG on a NIC (applied rules, not the NSG document).
- Optional NSG compare mode that treats paired regional CIDRs as equal. Offered once; not requested.
- Shared Azure long-running-operation poller for generic `rest` and for `vm power` start/stop/deallocate/restart. Those still return on HTTP 202. `vm power --action shutdown` and `vm snapshot` poll their own resources.
- Own public client app instead of the Azure CLI first-party client id. PKCE remains the long-term auth goal; device/az/sp stay.
- Push local master when asked. As of 2026-12-02 the branch was ahead of github/master; do not push without an explicit yes.
