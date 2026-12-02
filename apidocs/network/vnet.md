# virtual network
pin 2023-09-01 Azure::Network::VNet
PUT body: location, properties.addressSpace.addressPrefixes[]
optional inline subnet: properties.subnets[].name + addressPrefix. prefer subnet create (subnet.md) so the subnet is its own step.
azcli vnet list|get|create|delete
--prefix 10.0.0.0/16 --location eastus. --rw for create/delete.
