# backup Microsoft.RecoveryServices backup
api: 2023-04-01
fabric: Azure
# protected items
items: GET .../vaults/{vault}/backupProtectedItems?api-version={api}
# recovery points (vault copies)
points: GET .../backupFabrics/Azure/protectionContainers/{container}/protectedItems/{item}/recoveryPoints?api-version={api}
fields: name properties.recoveryPointTime properties.providerSpecificDetails.recoveryPointType recoveryPointTierDetails[]
# on-demand backup
trigger: POST .../protectedItems/{item}/backup?api-version={api}
body: {"properties":{"objectType":"IaasVMBackupRequest"}}
# cli
azcli backup items [--sub ID] [--rg RG] [--vault NAME] [--vm VM]
azcli backup points [--sub ID] (--vm VM | --item NAME | --item-id ARM_ID)
azcli --rw backup trigger [--sub ID] (--vm VM | --item NAME | --item-id ARM_ID)
# instant restore snapshots are Microsoft.Compute/snapshots from the same job
# list them with: azcli snapshot list
# READ-ONLY except trigger (POST, needs --rw). 403 / AuthorizationFailed stops.
# dry-run needs --item-id and does not call Azure
src: https://learn.microsoft.com/en-us/rest/api/backup/protected-items/list
src: https://learn.microsoft.com/en-us/rest/api/backup/recovery-points/list
src: https://learn.microsoft.com/en-us/rest/api/backup/backups/trigger
