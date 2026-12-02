# resource graph (not implemented)
Azure Resource Graph is a separate index, not another ARM GET.
POST https://management.azure.com/providers/Microsoft.ResourceGraph/resources?api-version=2021-03-01
body: {"subscriptions":["..."],"query":"Resources | where type =~ 'Microsoft.Compute/virtualMachines'","options":{"$top":1000,"$skipToken":"..."}}
Kusto. result is a flat table (columns + rows), eventually consistent, not the full ARM document.
Reader on the resources you can already see is enough. pagination is $skipToken until empty.
one query can span subscriptions and regions. the resources list (arm/resources.md) cannot.
to add it here: new module, POST body, skipToken loop, `azcli graph query`, docs. do not replace per-resource GET clients. the resources list stays the fidelity path for one subscription.
costing does not use this index. cost total reads the resources list. cost compare reads Microsoft.CostManagement/query.
