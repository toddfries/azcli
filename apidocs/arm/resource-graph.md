# resource graph
Azure Resource Graph is a separate index, not another ARM GET.
POST https://management.azure.com/providers/Microsoft.ResourceGraph/resources?api-version=2021-03-01
body: {"subscriptions":["..."],"query":"...","options":{"$top":1000,"resultFormat":"objectArray","$skipToken":"..."}}
Kusto. resultFormat objectArray returns data[]. table returns columns + rows. The value "object" is a 400. eventually consistent, not the full ARM document.
Reader on the resources you can already see is enough. pagination is $skipToken until empty.
one query can span subscriptions and regions. the resources list (arm/resources.md) cannot.
Azure::ResourceGraph::query is that POST with read_query set. It does not change a resource and does not need --rw.
inventory updates uses one fixed query against patchassessmentresources. There is no `azcli graph query` command.
do not replace per-resource GET clients. the resources list stays the fidelity path for one subscription.
costing does not use this index. cost total reads the resources list. cost compare reads Microsoft.CostManagement/query.
