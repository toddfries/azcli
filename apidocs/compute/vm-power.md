# vm power Microsoft.Compute/virtualMachines
ver: 2024-03-01
host: https://management.azure.com
# POST empty body; 202 + Azure-AsyncOperation|Location|Retry-After (Http returns raw_response, does not poll LRO)
start: POST .../virtualMachines/{name}/start?api-version={ver}
powerOff: POST .../virtualMachines/{name}/powerOff?api-version={ver}  # PowerState/stopped; compute still allocated (billed)
deallocate: POST .../virtualMachines/{name}/deallocate?api-version={ver}  # compute released
restart: POST .../virtualMachines/{name}/restart?api-version={ver}
# azcli --action map (Azure::Compute::VM::power_action)
start→start  stop|poweroff|power_off→powerOff  deallocate→deallocate  restart|reboot→restart
shutdown: powerOff, wait PowerState/stopped, deallocate, wait PowerState/deallocated
  already stopped: skip powerOff; already deallocated: no-op
  bring back: --action start (allocates compute and boots; no separate allocate)
# vm wait (power_reached) vs status buckets (power_matches)
wait online→running only; wait offline→stopped|deallocated only
status online still includes starting; status offline still includes stopping|deallocating
# gate
non-GET dies unless azcli --rw|--read-write or AZCLI_RW=1 (Azure::Http)
# poll
azcli vm wait GETs instanceView; --power online|offline uses power_bucket
  online: running|starting
  offline: deallocated|stopped|stopping|deallocating
  so wait --power online can return during starting; wait --power offline during stopping|deallocating
  exact --power deallocated|running matches the power code, not the bucket
# rbac
virtualMachines/{start,powerOff,deallocate,restart}/action or Contributor on the VM
src: https://learn.microsoft.com/en-us/rest/api/compute/virtual-machines/start
src: https://learn.microsoft.com/en-us/rest/api/compute/virtual-machines/power-off
src: https://learn.microsoft.com/en-us/rest/api/compute/virtual-machines/deallocate
