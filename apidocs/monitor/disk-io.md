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
# Omit MINUTES to print once. MINUTES repeats every N minutes. GET only.
# diskio text: disk key once, then one line of r/s w/s rB/s wB/s per disk.
# each of those four columns is 5 characters. Past 99999: k=1000 M=1e6 G=1e9 T=1e12.
src: https://learn.microsoft.com/en-us/azure/azure-monitor/reference/supported-metrics/microsoft-compute-disks-metrics
src: https://learn.microsoft.com/en-us/azure/azure-monitor/reference/supported-metrics/microsoft-compute-virtualmachines-metrics
