# asr Microsoft.RecoveryServices Site Recovery
vaults_ver: 2023-04-01
asr_ver: 2025-01-01
# vaults
list_sub: GET /subscriptions/{sub}/providers/Microsoft.RecoveryServices/vaults?api-version={vaults_ver}
list_rg: GET /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.RecoveryServices/vaults?api-version={vaults_ver}
# protected items (disk sync / reprotect state)
items: GET .../vaults/{vault}/replicationProtectedItems?api-version={asr_ver}
fields: properties.{friendlyName,protectionState,replicationHealth,activeLocation,currentScenario.{scenarioName,jobId,startTime},providerSpecificDetails}
A2A disks: providerSpecificDetails.{instanceType=A2A,monitoringPercentageCompletion,monitoringJobType,rpoInSeconds,protectedManagedDisks[]|protectedDisks[]}
disk: diskName diskState monitoringPercentageCompletion monitoringJobType dataPendingAtSourceAgentInMB dataPendingInStagingStorageAccountInMB resyncRequired
# jobs (reprotect workflows)
jobs: GET .../vaults/{vault}/replicationJobs?api-version={asr_ver}
job: properties.{scenarioName,friendlyName,state,stateDescription,startTime,endTime,targetObjectName,tasks[]}
reprotect_scenarios: /reprotect/i /switchprotection/i /reverse/i /repairreplication/i
active_job_states: NotStarted InProgress Suspended Other
# cli
azcli asr status          # text dashboard (default) — reprotect active + disk sync attention
azcli asr vaults|items|jobs
watch: while :; do clear; ./bin/azcli asr status; sleep 60; done
# READ-ONLY
src: https://learn.microsoft.com/en-us/rest/api/site-recovery/replication-protected-items/list
src: https://learn.microsoft.com/en-us/rest/api/site-recovery/replication-jobs/list
