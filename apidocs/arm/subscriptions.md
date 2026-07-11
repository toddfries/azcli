# subscriptions
list: GET https://management.azure.com/subscriptions?api-version=2020-01-01
auth: Bearer ARM
out: value[].{subscriptionId,displayName,state,tenantId}
use subscriptionId in all subsequent paths
