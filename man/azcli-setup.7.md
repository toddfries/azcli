AZCLI-SETUP(7) - Miscellaneous Information Manual

# NAME

**azcli-setup** - step-by-step Azure auth setup for azcli

# DESCRIPTION

This page is the recreate-from-scratch checklist.
Goal: obtain a Bearer token for
`https://management.azure.com`
as your user
(read what you can already see in the portal).

# PREREQUISITES

*	A browser session that can sign in to the Microsoft tenant
	(the same account that sees the Azure subscriptions).

*	Perl with
	**LWP::UserAgent**
	and
	**JSON**
	(already used by this tree).

# PATH A: DEVICE CODE

Uses the public client id already in
*conf/azcli.json*.

	cd /path/to/azcli
	./bin/azcli login --mode device
	# stderr prints:
	#   To sign in, open https://microsoft.com/devicelogin
	#   and enter the code XXXXXXXX
	# open that URL on ANY machine, sign in, enter code
	./bin/azcli subs

Failure modes:

*	Tenant Conditional Access blocks device code flow
	(AADSTS error mentioning device code or policy).
	Fall back to Path B.

*	Consent or admin approval required for Azure Service Management.
	An admin must allow that public client, or you must use a dedicated app
	(Path C).

# PATH B: PKCE LOCALHOST

Same public client ID; UX like pizauth
(print URL, browser hits localhost, code captured).

	./bin/azcli login --mode pkce
	# open the printed authorize URL if browser did not open
	# complete sign-in; browser should show "azcli login OK"
	./bin/azcli subs

Requirements:

*	Outbound HTTPS to
	`login.microsoftonline.com`.

*	Ability to bind
	`127.0.0.1`
	ephemeral port
	(no root needed).

*	Browser running on the same host as azcli
	(or SSH port-forward the listen port if remote).

If redirect fails with
*invalid\_client*
or
*redirect\_uri mismatch*,
the public client may not accept your ephemeral
`http://localhost:PORT/`
redirect.
Then use Path A, or register your own app
(Path C).

# PATH C LONG-TERM: YOUR PUBLIC APP REGISTRATION

Preferred steady state for mode
*pkce*.

## Portal steps

1.	Sign in to
	[https://portal.azure.com](https://portal.azure.com)
	with an account that can create app registrations
	(or ask an admin).

2.	Search
	**Microsoft Entra ID**
	&#8594;
	**App registrations**
	&#8594;
	**New registration**.

3.	Name:
	`azcli-local-read`
	(any name).

4.	Supported account types: single tenant
	(this directory only)
	unless you need multi-tenant.

5.	Redirect URI platform:
	**Public client/native (mobile & desktop)**.
	URI:
	`http://localhost`
	(some tenants also want explicit)
	`http://127.0.0.1`
	().
	Leave secrets empty; this is a public client.

6.	Register.
	Copy
	**Application (client) ID**
	and confirm
	**Directory (tenant) ID**
	matches
	*conf/azcli.json*.

7.	**Authentication**
	blade:
	enable
	**Allow public client flows**
	&equals; Yes
	(helps device code if you use it).
	Add redirect URIs if needed:
	`http://localhost`
	and optionally
	`http://127.0.0.1`.

8.	**API permissions**
	&#8594;
	**Add a permission**
	&#8594;
	**APIs my organization uses**
	&#8594; search
	**Azure Service Management**
	(or `Windows Azure Service Management API`).

9.	Delegated permission:
	**user\_impersonation**
	&#8594; Add.

10.	**Grant admin consent**
	if your tenant requires it
	(admin button).
	Without consent, users see a consent prompt or AADSTS65001.

11.	No client secret and no certificate for PKCE public client.

## Wire azcli to the new app

Edit
*conf/azcli.json*:

	{
	  "tenant_id": "YOUR-TENANT-ID",
	  "subscription_id": "YOUR-SUBSCRIPTION-ID",
	  "client_id": "PASTE-YOUR-APPLICATION-CLIENT-ID",
	  "scope": "https://management.azure.com/user_impersonation offline_access"
	}

Then:

	./bin/azcli logout
	./bin/azcli login --mode pkce
	./bin/azcli subs
	./bin/azcli nsg list --location eastus

## RBAC

OAuth only proves identity.
Azure RBAC still applies.
Your user
(or a group you are in)
needs at least
**Reader**
on the subscription or resource groups containing NSGs.

	# if you have rights to assign (optional check via portal):
	# Subscription -> Access control (IAM) -> your user -> Reader

# VERIFY SUCCESS

	./bin/azcli token | head -c 20; echo ...
	./bin/azcli subs | jq '.[].displayName'
	./bin/azcli nsg list --sub YOUR-SUBSCRIPTION-ID | jq .

A working token decodes
(jwt.ms or jq after base64)
with
`aud`
related to
`management.azure.com`
and a non-empty
**subs**
list for your account.

# SERVICE PRINCIPAL ALTERNATIVE

For unattended automation only:

1.	Create app registration + client secret
	(confidential client).

2.	Assign RBAC
	**Reader**
	on the subscription to the app's service principal.

3.	export AZCLI_CLIENT_ID=...
		export AZCLI_CLIENT_SECRET=...
		./bin/azcli login --mode sp

Scope becomes
`https://management.azure.com/.default`
internally for client credentials.

# ON THE VM

A VM with a system-assigned managed identity signs in without a browser,
a client secret, or a refresh token.
*auto*
does not select this mode.
Run it on that VM:

	./bin/azcli login --mode mi
	./bin/azcli subs

The token comes from the instance metadata service
(169.254.169.254),
token API 2018-02-01, instance API 2021-02-01 .
The subscription saved in the cache is the VM's subscription.
Later commands that omit
**--sub**
use it.
`AZCLI_SUB`
and
**--sub**
still override.
No refresh token is stored.
When the access token is due to expire, the next command reads the metadata
service again.

Writes still need
**--rw**
and Azure RBAC on that identity.
Backup Operator on the Recovery Services vault lets the VM start
**backup trigger**.
`Microsoft.Compute/restorePointCollections/write`
and
`Microsoft.Compute/restorePoints/write`,
or Contributor on the resource group, lets it create
**vm restorepoint**.
Assign those roles from outside the VM.
A 403 stops the command.

	./bin/azcli login --mode mi
	./bin/azcli --rw backup trigger --until snapshot --vm VM
	./bin/azcli --rw vm restorepoint --rg RG --name VM

**--until** *snapshot*
returns when that backup job has snapshotted the disks and a new recovery
point has an instant-restore tier.
The vault copy continues after the command returns.
**vm restorepoint**
is a Compute restore point.
It is not the Recovery Services backup job.
**snapshot create**
is a third object: one
`Microsoft.Compute/snapshots`
disk, not either of those two.
**backup jobs**
and
**backup job**
read the Recovery Services job.
The list has no task list.
**backup job**
does.
**backup restore**
is a separate write.
**--recovery-type** *original*
replaces the source VM.
*restore-disks*
does not.
There is no default recovery type.

# TROUBLESHOOTING

AADSTS700016 / app not found

> Wrong
> *client\_id*
> or tenant.

AADSTS65001 consent

> Grant admin consent or accept user consent prompt.

AADSTS500113 / redirect

> Register
> `http://localhost`
> on the app; use Path B meanwhile.

401/403 on ARM

> Token OK but RBAC missing
> (need Reader).

empty NSG list

> Wrong subscription or no NSGs; confirm in portal.

device code blocked

> Conditional Access; use PKCE
> (Path B).

mode mi fails

> Run
> **login --mode mi**
> on the VM.
> A workstation has no instance metadata service.

# SEE ALSO

[azcli(1)](azcli.1.md),
[azcli-login(7)](azcli-login.7.md),
[azcli-nsg(7)](azcli-nsg.7.md)

OpenBSD 8.0 - December 13, 2026 - AZCLI-SETUP(7)
