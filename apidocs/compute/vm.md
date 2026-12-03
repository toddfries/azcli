# vm Microsoft.Compute/virtualMachines
ver: 2024-03-01
list_sub: GET /subscriptions/{sub}/providers/Microsoft.Compute/virtualMachines?api-version={ver}
list_rg: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Compute/virtualMachines?api-version={ver}
get: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Compute/virtualMachines/{name}?api-version={ver}
get_expand: GET .../virtualMachines/{name}?api-version={ver}&$expand=instanceView
list_statusOnly: GET .../virtualMachines?api-version={ver}&statusOnly=true  # runtime for all VMs in sub
host: https://management.azure.com
page: value[] nextLink
fields: id name location zones tags properties.{hardwareProfile.vmSize,storageProfile.{osDisk,dataDisks,imageReference},networkProfile.networkInterfaces[].id,availabilitySet,proximityPlacementGroup,licenseType,priority,evictionPolicy,provisioningState}
nic_link: properties.networkProfile.networkInterfaces[].id → Microsoft.Network/networkInterfaces
noise: etag vmId timeCreated provisioningState full ARM ids (basename for compare)
runtime: see vm-instance-view.md (powerState, agent, health — not for DR body compare)
filter_loc: client-side location eq region (lowercase, no spaces)
src: https://learn.microsoft.com/en-us/rest/api/compute/virtual-machines
# associated
azcli vm resources --rg --name [--format json|text]
GETs the VM, each NIC, each subnet, and each managed disk.
Disk snapshots: subscription list, keep creationData.sourceResourceId of those disks.
Restore points: subscription list of restorePointCollections, keep source.id of this VM, then GET the collection with $expand=restorePoints (child .../restorePoints list is RequestUrlInvalid on 2025-04-01).
Also emits ids already on those documents: public IP, NSG, route table, NAT gateway, vnet, disk encryption set, availability set.
--api-version overrides every pin this command uses (vm 2024-03-01, network 2023-09-01, disk and snapshot 2024-03-02, restore point 2025-04-01).
