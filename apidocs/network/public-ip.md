# public IP
pin 2023-09-01 Azure::Network::PublicIP type publicIPAddresses
default sku Standard, publicIPAllocationMethod Static. Standard+Dynamic is rejected.
azcli public-ip list|get|create|delete (publicip is an alias)
--rw for create/delete.
dynamic public IPs often detach while the VM is deallocated.
