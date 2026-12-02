# nsg rules
same NSG pin 2023-09-01.
list: GET the NSG. securityRules are custom. defaultSecurityRules are the platform rules (not deletable). azcli nsg rule list prints both, kind=custom|default. --full returns the two raw arrays.
add: PUT .../networkSecurityGroups/{nsg}/securityRules/{rule}
properties: protocol Tcp|Udp|Icmp|*, sourcePortRange default *, destinationPortRange, sourceAddressPrefix default *, destinationAddressPrefix default *, access Allow|Deny, priority 100..4096, direction Inbound|Outbound.
remove: DELETE that rule URL. --rw. does not remove default rules.
nsg create: PUT the NSG with securityRules []. nsg delete: DELETE the NSG.
azcli nsg create|delete
azcli nsg rule list|add|remove --nsg NSG --name RULE --priority N --dest-port 22
