# disk io and vmstat Microsoft.Insights metrics
api: 2018-01-01
grain: PT1M
# per managed disk
disk: GET {diskId}/providers/microsoft.insights/metrics?api-version={api}&interval=PT1M&aggregation=Average
names: Composite Disk Read Operations/sec, Composite Disk Write Operations/sec, Composite Disk Read Bytes/sec, Composite Disk Write Bytes/sec
# per VM
vm: GET {vmId}/providers/microsoft.insights/metrics
names: Percentage CPU, Available Memory Bytes
# a null average is the minute still open. Keep defined averages only.
# cli
azcli vm diskio [MINUTES] [--sub ID] [--rg RG] --name VM [--format text|json]
azcli vm vmstat [MINUTES] [--sub ID] [--rg RG] --name VM [--format text|json]
# Omit MINUTES to print the closed minutes in the window. MINUTES repeats every N minutes.
# Each poll asks for N+1 minutes. timespan adds 3 minutes (HOLD_SEC is 4 minutes).
# Print every closed minute once, oldest first. Hold a minute that is still missing a
# rate while its timestamp is within HOLD_SEC of now. A published 0 is printed.
# diskio text: disk key once. `YYYY-MM-DD UTC` and the column header on each new day.
# Each row starts HH:MM:SS (the minute the IO happened), then r/s w/s rB/s wB/s per disk.
# each of those four columns is 5 characters. Past 99999: k=1000 M=1e6 G=1e9 T=1e12.
# vmstat text: same date header and HH:MM:SS. cpu%, availB, and the four rates summed.
# Memory that the VM does not publish stays a dash and does not hold the row.
src: https://learn.microsoft.com/en-us/azure/azure-monitor/reference/supported-metrics/microsoft-compute-disks-metrics
src: https://learn.microsoft.com/en-us/azure/azure-monitor/reference/supported-metrics/microsoft-compute-virtualmachines-metrics
