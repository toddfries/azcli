# nsg-compare same-sub two-region
1 list_sub filter location=left|right
2 pair NSGs: name OR --left-prefix/--right-prefix OR --map/--map-file
3 list payload has securityRules; GET only
4 compare rules via --rule-mode
# rule-mode
name: key=rule name; body incl priority (strict)
name-loose: key=name; body ignore priority nums
order: sort by priority; LCS on semantic action (no name/prio); order matters, nums don't
semantic: multiset of actions; ignore order+name+prio
all: run all; summary.by_mode + mode_equal per pair
# semantic action fields
direction access protocol src/dst prefixes ports ASG basenames [desc if --keep-desc]
# normalize drop
etag provisioningState resourceGuid id type location tags nics subnets
# text
--format text|both  unified-ish lines: ' ' eq, '-' only left, '+' only right, '~' name body diff, '@@ field'
# pairing example (generic)
eastus rega. ↔ westus regb. + map PRIMARY-VNET-…=DR-VNET-…
# READ-ONLY
# cli gotcha
--sub "$SUB" or omit --sub
# examples/nsg2git -d DIR writes t-<tenant>/rg-<group>/nsg-<name>/<direction>.nsg
# It calls Azure::Subs and Azure::Network::NSG in process. It does not fork azcli.
# nsg get --format git|csv is the stable rule table for a later diff.
# It drops etag, provisioningState, resourceGuid, ids, tags, nics, and subnets.
# etag is the PUT concurrency token. It is not a hash of the policy and not a local cache key.
# text is padded. json remains the ARM document.
