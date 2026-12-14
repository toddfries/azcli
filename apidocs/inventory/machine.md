# inventory software and oslevel
# software: Defender for Cloud. Empty when that collection has no rows.
software: GET /subscriptions/{sub}/providers/Microsoft.Security/softwareInventories?api-version=2021-05-01-preview
software one vm: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Compute/virtualMachines/{name}/providers/Microsoft.Security/softwareInventories?api-version=2021-05-01-preview
# id path carries the VM. properties: softwareName version vendor osPlatform
# location is joined from the VM record. non-VM ids are skipped.
# oslevel: VM list, or one VM GET when both rg and name are set.
# Then one instanceView GET per remaining VM. statusOnly omits osName and osVersion.
os: properties.storageProfile.osDisk.osType
image: properties.storageProfile.imageReference publisher:offer:sku:version, else image id name
guest: instanceView osName osVersion
# vm list and vm get slim omit all three. vm status text prints osName only.
azcli inventory software [--sub ID] [--location LOC] [--rg RG] [--name VM] [--format json|text]
azcli inventory oslevel [--sub ID] [--location LOC] [--rg RG] [--name VM] [--format json|text]
# no filter lists the subscription. GET only.
src: https://learn.microsoft.com/en-us/rest/api/defenderforcloud-composite/software-inventories/list-by-subscription
src: https://learn.microsoft.com/en-us/rest/api/compute/virtual-machines/instance-view
