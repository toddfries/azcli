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
# Omit MINUTES to print one diskio line per closed minute. MINUTES prints one diskio
# line per N minutes, aligned to the UTC epoch, and repeats every N minutes.
# vmstat still prints every closed minute. Its MINUTES only sets the sleep.
# Each poll asks for N+1 minutes. timespan adds 3 minutes (HOLD_SEC is 4 minutes).
# A diskio interval is ready when every minute in it published all four rates.
# Hold an unready interval while its last minute is within HOLD_SEC of now.
# Average and sum only minutes that published a value. A published 0 is printed.
# diskio text: disk key once. `YYYY-MM-DD UTC` and the column header on each new day.
# Each row starts HH:MM:SS (UTC start of the interval), then per disk:
# r/s w/s rB/s wB/s (averages) and rB wB (bytes: rate * 60, summed).
# each of those six columns is 5 characters. Past 99999: k=1000 M=1e6 G=1e9 T=1e12.
# diskio json interval is the printed span (PT10M). grain stays PT1M.
# readTotal and writeTotal are the byte columns. vmstat json is unchanged.
# vmstat text: same date header and HH:MM:SS. cpu%, availB, and the four rates summed.
# Memory that the VM does not publish stays a dash and does not hold the row.
src: https://learn.microsoft.com/en-us/azure/azure-monitor/reference/supported-metrics/microsoft-compute-disks-metrics
src: https://learn.microsoft.com/en-us/azure/azure-monitor/reference/supported-metrics/microsoft-compute-virtualmachines-metrics
