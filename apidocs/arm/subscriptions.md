# subscriptions
list: GET https://management.azure.com/subscriptions?api-version=2020-01-01
auth: Bearer ARM
out: value[].{subscriptionId,displayName,state,tenantId}
use subscriptionId in all subsequent paths
# locations (catalog for --location; not "where resources already exist")
list_locations: GET /subscriptions/{sub}/locations?api-version={ver}
ver: same pin as list (2020-01-01). --api-version 2022-12-01 adds metadata.pairedRegion
out: value[].{name,displayName,regionalDisplayName,metadata.pairedRegion[].name}
name: eastus  (the --location value). displayName: East US
# azcli
azcli location list [--sub] [--format json|text]
locations list: same command (plural alias)
