# cost report
collector: Azure::Cost. commands: azcli cost sections|total|compare. dry-run: azcli --dry-run <write>.
period: --cost-period hour|month (default month). month = 730 hours. env AZCLI_COST_PERIOD.
added: sum of priced lines for that period. a gap is omitted, not stored as zero. complete is true only when every line in the report has a rate.
free (added 0, complete): group, vnet, subnet, nsg, nsg-rule, nic, route-table, storage-container, storage-keys.
missing (gap until a pricer is registered): public-ip, vm, vm-power, disk, snapshot, restore-point, disk-transfer, storage-account, blob, lb, nat, private-endpoint, appgw, asr, rest.
register: Azure::Cost::register(section, sub { my ($change) = @_; return { meter, quantity, usd_per_hour, source, note } or { gap => 1, reason } }). action remove makes the amount negative. detail is the command's non-secret flags.
inventory: cost total GETs resource list plus resource groups. unknown ARM types are gaps (section unlisted). blobs are not in that list.
theirs: cost compare POSTs Microsoft.CostManagement/query api-version 2023-11-01, type ActualCost, timeframe MonthToDate, dataset.granularity None, aggregation Cost Sum. read_query allows that one POST without --rw. comparable is true only when ours is complete, currency is USD, and the period is month. month-to-date still will not equal a 730-hour run-rate on a partial month.
vm-power effects without a rate: start increase, stop unchanged (stays allocated), deallocate and shutdown decrease, restart unknown (power state is not read).
dry-run does not call Azure and does not require --rw. real writes are unchanged and do not include the report.
