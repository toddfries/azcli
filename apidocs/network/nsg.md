# nsg Microsoft.Network/networkSecurityGroups
ver: 2023-09-01
list_sub: GET /subscriptions/{sub}/providers/Microsoft.Network/networkSecurityGroups?api-version={ver}
list_rg: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Network/networkSecurityGroups?api-version={ver}
get: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Network/networkSecurityGroups/{name}?api-version={ver}
host: https://management.azure.com
page: value[] nextLink
fields: id name location tags properties.{securityRules,defaultSecurityRules,networkInterfaces,subnets,provisioningState,resourceGuid}
rule: name properties.{priority,direction,access,protocol,sourceAddressPrefix,sourceAddressPrefixes,destinationAddressPrefix,destinationAddressPrefixes,sourcePortRange,sourcePortRanges,destinationPortRange,destinationPortRanges,description,destinationApplicationSecurityGroups,sourceApplicationSecurityGroups}
filter_loc: client-side location eq region (lowercase, no spaces: eastus)
src: https://learn.microsoft.com/en-us/rest/api/virtualnetwork/network-security-groups
