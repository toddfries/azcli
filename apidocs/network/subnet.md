# subnet
pin 2023-09-01. child of the vnet.
GET/PUT/DELETE .../virtualNetworks/{vnet}/subnets/{name}?api-version=2023-09-01
PUT body: properties.addressPrefix. optional properties.networkSecurityGroup.id
no location field.
azcli subnet list|get|create|delete --vnet VNET --prefix 10.0.0.0/24 [--nsg NSG]
--rw for create/delete. this is "allocate a subnet".
