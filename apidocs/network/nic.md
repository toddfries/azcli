# nic Microsoft.Network/networkInterfaces
ver: 2023-09-01
list_sub: GET /subscriptions/{sub}/providers/Microsoft.Network/networkInterfaces?api-version={ver}
list_rg: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Network/networkInterfaces?api-version={ver}
get: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Network/networkInterfaces/{name}?api-version={ver}
host: https://management.azure.com
page: value[] nextLink
fields: id name location properties.{macAddress,primary,enableIPForwarding,enableAcceleratedNetworking,networkSecurityGroup.id,ipConfigurations[].properties.{primary,privateIPAddress,privateIPAllocationMethod,privateIPAddressVersion,subnet.id,publicIPAddress.id},virtualMachine.id,provisioningState}
mac: properties.macAddress (assigned once provisioned; region-local — usually differs across DR regions)
compare: basename NSG/subnet/publicIP; mac canon = uc + strip :- 
filter_loc: client-side location eq region
src: https://learn.microsoft.com/en-us/rest/api/virtualnetwork/network-interfaces
