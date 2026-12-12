# inventory https
GET only. One subscription.
azcli inventory https [--sub ID] [--format json|text]
JSON keys: endpoints, nsg.

endpoints: TLS connect targets.
- storage account primary and secondary HTTPS endpoints (blob, queue, table, file, dfs, web). http URLs are skipped. customDomain is its own row. minimumTlsVersion is minTls. public rows have an empty ip. ARM does not publish a storage ingress address.
- a private endpoint whose privateLinkServiceId is that account and whose groupId matches the endpoint (blob, file, ...) adds a private row: privateIPAddress, customDnsConfigs fqdn, port from the public URL. pin private endpoints with the network API.
- subnet properties.serviceEndpoints from the vnet list. kind service-endpoint. name is Microsoft.Storage or whichever service. no ip and no port. that is the subnet route, not a socket.
- applicationGateways httpListeners with protocol Https. host from hostName or hostNames[0]. port from the frontendPorts object, else 443. ip from the listener frontend privateIPAddress, else the public IP ipAddress. minTls is sslPolicy.minProtocolVersion or policyName. Http listeners are skipped.
- private endpoints that did not match a storage endpoint are kind private-endpoint, port 443. that covers Key Vault and other private-link targets this command does not GET on their own.

not in this list: App Service, Front Door, API Management, and SQL public hostnames. resource list does not return those endpoint fields. their private endpoints still appear.

nsg: inbound Allow rules whose destination port spec includes 443.
protocol Tcp, Udp, or *. Icmp is skipped. Deny and Outbound are skipped.
attachment is the NIC NSG (attached=nic) or the subnet NSG of a NIC ip configuration (attached=subnet).
the NIC must reference a virtual machine. an unattached NSG is omitted.
custom rules and defaultSecurityRules are both included. AllowVNetInBound and AllowAzureLoadBalancerInBound match because destinationPortRange is *.
this is the rule text, not effective access after a higher-priority deny.

pins: storage accounts 2023-05-01. vnet, private endpoint, application gateway, public IP, NSG, NIC 2023-09-01.
--api-version on this command overrides every one of those pins together.
walk() only GETs.
