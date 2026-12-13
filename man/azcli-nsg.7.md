AZCLI-NSG(7) - Miscellaneous Information Manual

# NAME

**azcli-nsg** - list, get, and compare NSGs for DR

# DESCRIPTION

Network Security Group operations used for same-subscription,
two-region disaster recovery comparison.

# LIST

	./bin/azcli nsg list --sub SUB [--location eastus] [--rg RG] [--full]

ARM:
`GET /subscriptions/{sub}/providers/Microsoft.Network/networkSecurityGroups?api-version=2023-09-01`

Default output is slim
(names and counts)
to reduce token burn.
**--full**
emits raw ARM objects.

# GET

	./bin/azcli nsg get --sub SUB --rg RG --name NSG

# COMPARE

	./bin/azcli nsg compare \
	  --sub SUB \
	  --left-location eastus \
	  --right-location westus \
	  --left-prefix rega. \
	  --right-prefix regb. \
	  --map-file conf/nsg-pair-map.example.json \
	  --summary

Algorithm:

1.	List all NSGs in the subscription
	(GET only).

2.	Filter by left and right
	*location*
	(case-insensitive, spaces stripped).

3.	Pair by exact
	`name`,
	or by stripping
	**--left-prefix**
	/
	**--right-prefix**,
	or by
	**--map**
	/
	**--map-file**
	(leftName=rightName).

4.	Normalize each security rule: keep priority, direction, access, protocol,
	address prefixes, port ranges, ASG basenames; drop etag, resource ids,
	provisioningState, resourceGuid.

5.	Emit only\_left / only\_right NSG names and per-pair rule diffs.

Flags:

**--left-prefix** *str*

> Strip this prefix from left-region NSG names before pairing
> (e.g. `rega.`).

**--right-prefix** *str*

> Strip this prefix from right-region NSG names
> (e.g. `regb.`).

**--map** *left=right*

> Explicit name pair; repeatable.

**--map-file** *path*

> JSON object of leftName &#8594; rightName.

**--summary**

> Slim report
> (pair names and rule-name lists, not full rule bodies).

**--rule-mode** *mode*

> How to match rules inside a paired NSG:

> `name`

> > By rule name; full body including priority
> > (default).

> `name-loose`

> > By rule name; ignore priority numbers
> > (same action under different priorities).

> `order`

> > Sort by priority; LCS on action fingerprint
> > (name and priority numbers ignored; relative order matters).

> `semantic`

> > Multiset of actions
> > (order, name, and priority ignored).

> `all`

> > Run every mode; print EQ/NE matrix per pair.

**--format** *json|text|both*

> JSON
> (default),
> unified-ish text diff, or both
> (text on stderr, JSON on stdout).

**--show-equal**

> Include equal pairs in text output
> (normally omitted detail).

**--include-default**

> Also compare platform default rules
> (usually identical; noisy).

**--keep-desc**

> Treat rule description as significant.

# DR WORKFLOW EXAMPLE

Subscription
`YOUR-SUBSCRIPTION-ID`
has NSGs in
`eastus`
and
`westus`.

	./bin/azcli login
	SUB=YOUR-SUBSCRIPTION-ID
	./bin/azcli nsg list --sub $SUB --location eastus | jq .
	./bin/azcli nsg list --sub $SUB --location westus | jq .
	./bin/azcli nsg compare --sub $SUB \
	  --left-location eastus --right-location westus \
	  --left-prefix rega. --right-prefix regb. \
	  --map-file conf/nsg-pair-map.example.json --summary | jq .
	# full detail for one pair:
	./bin/azcli nsg get --sub $SUB --rg primary-rg --name rega.app.control.nsg | jq .
	./bin/azcli nsg get --sub $SUB --rg dr-rg --name regb.app.control.nsg | jq .

# SEE ALSO

[azcli(1)](azcli.1.md),
[azcli-setup(7)](azcli-setup.7.md),
*apidocs/network/nsg.md*,
*apidocs/dr/nsg-compare.md*

OpenBSD 8.0 - July 11, 2026 - AZCLI-NSG(7)
