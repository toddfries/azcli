# mac / NIC preserve across ASR failover (lab)
goal: measure MAC before/after A2A failover; keep DR NIC resource for same-region reattach
# facts
mac: properties.macAddress on Microsoft.Network/networkInterfaces (region fabric; not portable across regions)
primary_keeps_mac: often true for same-region ops; DR after ASR usually new NIC+MAC
preserve: unprotect + keep NIC (detach / delete VM with nic-delete-option Detach); do not delete NIC
reattach: same region only — attach preserved NIC to post-failover VM after deallocate
# azcli (read)
vm nics --rg --name          # MAC + private IPs per NIC
nic get --rg --name [--full] # export ARM JSON to local/
vm wait --power online|deallocated
asr wait --name VM --vault --rg
# azcli (write — requires --rw)
vm power --action start|stop|deallocate|restart
rest --method POST|PUT|DELETE --url … [--body]
# drill script
scripts/asr-mac-drill.sh --sub SUB [--primary-loc] [--dr-loc] [--prefix] [--from N]
artifacts: local/asr-mac-drill/ (gitignored via local/)
# READ default; writes opt-in --rw
