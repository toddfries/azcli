# vm Microsoft.Compute/virtualMachines
ver: 2024-03-01
list_sub: GET /subscriptions/{sub}/providers/Microsoft.Compute/virtualMachines?api-version={ver}
list_rg: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Compute/virtualMachines?api-version={ver}
get: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Compute/virtualMachines/{name}?api-version={ver}
host: https://management.azure.com
page: value[] nextLink
fields: id name location zones tags properties.{hardwareProfile.vmSize,storageProfile.{osDisk,dataDisks,imageReference},networkProfile.networkInterfaces[].id,availabilitySet,proximityPlacementGroup,licenseType,priority,evictionPolicy,provisioningState}
nic_link: properties.networkProfile.networkInterfaces[].id → Microsoft.Network/networkInterfaces
noise: etag vmId timeCreated instanceView provisioningState full ARM ids (basename for compare)
filter_loc: client-side location eq region (lowercase, no spaces)
src: https://learn.microsoft.com/en-us/rest/api/compute/virtual-machines
