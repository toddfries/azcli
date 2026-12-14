# vm instanceView / runtime telemetry Microsoft.Compute/virtualMachines
ver: 2024-03-01
host: https://management.azure.com
# single VM runtime
instance_view: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Compute/virtualMachines/{name}/instanceView?api-version={ver}
# subscription list with runtime only (cheap monitor path)
statusOnly: GET /subscriptions/{sub}/providers/Microsoft.Compute/virtualMachines?api-version={ver}&statusOnly=true
# list expand (needs valid $filter per API; prefer statusOnly for all-VM monitor)
# $expand=instanceView only with $filter=virtualMachineScaleSet/id eq '...'
page: value[] nextLink (statusOnly list)
# VirtualMachineInstanceView fields
statuses[]: code displayStatus level message time
  PowerState/{running|deallocated|stopped|starting|stopping|deallocating|unknown}
  ProvisioningState/{succeeded|…}
vmAgent: vmAgentVersion statuses[] (Ready / Not Ready)
vmHealth.status: InstanceViewStatus
disks[]: name statuses[]
extensions[]: name type typeHandlerVersion statuses[] substatuses[]
computerName osName osVersion hyperVGeneration
platformFaultDomain platformUpdateDomain
bootDiagnostics: consoleScreenshotBlobUri serialConsoleLogBlobUri status
maintenanceRedeployStatus patchStatus isVMInStandbyPool assignedHost
# power parse
code PowerState/X → power=X ; displayStatus e.g. "VM running"
online: running starting
offline: deallocated stopped stopping deallocating
# azcli
vm status [--location] [--rg] [--power online|offline|running|deallocated|all]
  default --format text (watch-friendly table). OS column is osName, not osVersion.
vm list --status | vm get --status  # attach runtime to inventory. slim copies osName only with --status.
# osType and imageReference are on the VM model. vm list / vm get slim omit them.
# inventory oslevel prints osType, osName, osVersion, and image.
# It GETs instanceView once per VM left after location, rg, and name filters.
# statusOnly is the vm status path and does not supply osName or osVersion.
# READ-ONLY
src: https://learn.microsoft.com/en-us/rest/api/compute/virtual-machines/instance-view
src: https://learn.microsoft.com/en-us/rest/api/compute/virtual-machines/list-all
