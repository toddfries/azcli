# disk snapshot
Microsoft.Compute/snapshots. pin 2024-03-02. NOT a VM restore point (that is vm restorepoint / restorePointCollections).
PUT creationData.createOption=Copy, sourceResourceId=disk id. optional incremental true. optional sku.
same beginGetAccess / endGetAccess as disks, Read SAS for download.
azcli snapshot list|get|create|delete|grant-access|revoke-access|download
--disk NAME (same rg) or full ARM id.
azcli vm disks prints osDisk and dataDisks ids for the source.
