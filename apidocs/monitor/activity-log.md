# activity-log Microsoft.Insights eventtypes/management
ver: 2015-04-01
list: GET /subscriptions/{sub}/providers/Microsoft.Insights/eventtypes/management/values?api-version={ver}&$filter={odata}
host: https://management.azure.com
page: value[] nextLink
# $filter REQUIRED (must include time range; max ~90d)
odata: eventTimestamp ge '{since}' and eventTimestamp le '{until}'
  [and resourceGroupName eq '{rg}']
  [and resourceUri eq '{armId}']
  [and resourceProvider eq 'Microsoft.Compute']
  [and caller eq '{upn}']
  [and correlationId eq '{id}']
# NOT in $filter (client-side in azcli)
resourceType: default all; filter on event.resourceType.value (or resourceId /providers/…)
status operationName substr
# event fields
eventTimestamp caller correlationId resourceGroupName resourceId
operationName.value status.value resourceType.value category.value level description
# cli defaults
--resource-type all
--offset 1d (if no --since/--until)
--format json → slim events; --full raw; --format text timeline
# READ-ONLY
src: https://learn.microsoft.com/en-us/rest/api/monitor/activity-logs/list
