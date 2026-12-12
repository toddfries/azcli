# vm restore point Microsoft.Compute/restorePointCollections
ver: 2025-04-01   # own pin; VM list/get stay 2024-03-01. --api-version overrides this command only
host: https://management.azure.com
# collection (one VM). createOrUpdate
put_col: PUT /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Compute/restorePointCollections/{collection}?api-version={ver}
body: location=vm.location properties.source.id=vm.id properties.instantAccess=true|false
# points
list_child: GET .../restorePointCollections/{collection}/restorePoints?api-version={ver}
  # 2025-04-01 returns RequestUrlInvalid. Do not use it.
list_points: GET .../restorePointCollections/{collection}?$expand=restorePoints&api-version={ver}
list_cols: GET /subscriptions/{sub}/providers/Microsoft.Compute/restorePointCollections?api-version={ver}
put_pt: PUT .../restorePointCollections/{collection}/restorePoints/{name}?api-version={ver}
get_iv: GET .../restorePoints/{name}?$expand=instanceView&api-version={ver}
ready: properties.provisioningState=Succeeded AND every diskRestorePoints[].completionPercent>=100
# names
point: vmcli-helloworld0 then vmcli-helloworld1 ... per collection
collection default: vmcli-{vmName}
counter: ~/.local/vmcli/counters.json  list of {collection, next}
list 403: ~/.local/vmcli/list-restore-points.json subscriptions.{sub} ; later runs skip list
404 on list: collection missing, remote names empty, then PUT collection
# azcli
azcli --rw vm restorepoint --rg --name [--collection] [--timeout] [--no-instant-access] [--api-version]
# On the VM: azcli login --mode mi first. Not the Recovery Services backup job, and not snapshot create.
# rbac
restorePointCollections/write + restorePoints/write + read VM, or Contributor
src: https://learn.microsoft.com/en-us/azure/virtual-machines/create-restore-points
