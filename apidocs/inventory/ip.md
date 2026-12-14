# inventory ip
# one allocated address per row. GET only. network pin 2023-09-01.
lists: networkInterfaces publicIPAddresses publicIPPrefixes natGateways
  loadBalancers applicationGateways azureFirewalls virtualNetworkGateways
  bastionHosts privateEndpoints virtualNetworks
private: nic ipConfigurations.privateIPAddress
  lb/appgw frontend privateIPAddress
  vng ipConfigurations.privateIPAddress
  firewall ipConfigurations.privateIPAddress and hubIPAddresses.privateIPAddress
public: publicIPAddresses.ipAddress when allocated. empty ipAddress is omitted.
prefix: publicIPPrefixes.ipPrefix is one row, not each address in the range.
# same private address in two subnets stays two rows. same address and subnet merge.
columns: ip nic vm resourceGroup location attached includes
attached: pip:name nat:name fw:name vng:name lb:name appgw:name pe:name bastion:name prefix:name
includes: public private prefix vm vng fw nat lb appgw pe bastion
# nat = Microsoft.Network/natGateways, plus a private address whose subnet uses one.
# a public address on a nic does not inherit that subnet nat.
# lb inbound NAT rules are lb, not nat.
# --include keeps a row that carries any named token. the column still lists every token.
azcli inventory ip [--sub ID] [--include LIST] [--format json|text]
src: https://learn.microsoft.com/en-us/rest/api/virtualnetwork/network-interfaces/list-all
src: https://learn.microsoft.com/en-us/rest/api/virtualnetwork/public-ip-addresses/list-all
src: https://learn.microsoft.com/en-us/rest/api/virtualnetwork/nat-gateways/list-all
src: https://learn.microsoft.com/en-us/rest/api/virtualnetwork/azure-firewalls/list-all
src: https://learn.microsoft.com/en-us/rest/api/virtualnetwork/virtual-network-gateways/list
