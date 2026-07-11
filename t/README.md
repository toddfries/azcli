# Regression tests

Policy: every meaningful function and scenario — including negatives — gets coverage. Prefer pure unit tests; live Azure calls are optional and never write.

```bash
# all unit tests
prove -l t/*.t

# or:
perl -Ilib t/nsg_diff.t
```

Live smoke (read-only, needs login + your subscription):

```bash
export AZCLI_SUB=YOUR-SUBSCRIPTION-ID   # or conf/azcli.local.json
./bin/azcli subs | jq '.[].subscriptionId'
./bin/azcli nsg list | jq 'group_by(.location)'
```

Do not add tests that create/update/delete Azure resources.
Do not commit real tenant/subscription IDs, resource names, or network ranges.
