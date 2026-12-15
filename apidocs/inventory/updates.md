# inventory updates
# Latest Update Manager assessment. Does not start a scan and does not install.
# Resource Graph query POST, read-only. API 2021-03-01.
# https://management.azure.com/providers/Microsoft.ResourceGraph/resources?api-version=2021-03-01
# body.subscriptions is the one subscription. options.resultFormat is objectArray.
# The value "object" is rejected: 400 RequestDeserializationFailure.
# $skipToken is followed until empty. A repeated token is an error.
query: patchassessmentresources | where type =~ 'microsoft.compute/virtualmachines/patchassessmentresults/softwarepatches' | project id, name, location, resourceGroup, properties
# One row per pending update on a Microsoft.Compute virtual machine.
# Arc machines (Microsoft.HybridCompute) are omitted.
# properties.classifications -> class: critical if any value starts with critical,
# else security if any starts with security, else other.
# Definition, Update Rollup, Updates, and Linux Others are other.
# properties.patchName, kbId or Kbid, version, rebootRequired, lastModifiedDateTime, publishedDateTime.
# A VM with no pending row was not in the latest assessment index.
azcli inventory updates [--sub ID] [--location LOC] [--rg RG] [--name VM] [--class critical|security|other] [--format json|text]
# no filter lists the subscription. Filters run after the query returns.
# --class keeps that bucket. Case is ignored. A vendor string is rejected.
# text: VM RG LOCATION CLASS UPDATE KB VERSION REBOOT ASSESSED
# json also has classification and published.
src: https://learn.microsoft.com/en-us/azure/update-manager/query-logs
src: https://learn.microsoft.com/en-us/azure/governance/resource-graph/concepts/guidance-for-paged-results
