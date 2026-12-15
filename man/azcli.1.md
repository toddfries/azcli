AZCLI(1) - General Commands Manual

# NAME

**azcli** - Azure control-plane client

# SYNOPSIS

**azcli**
\[**--rw**]
**login**
\[**--mode**&nbsp;*auto|pkce|device|sp|mi*]
\[**--no-browser**]  
**azcli**
**logout**  
**azcli**
**token**  
**azcli**
**subs**  
**azcli**
**location&nbsp;list**
\[**--sub**&nbsp;*id*]
\[**--format**&nbsp;*json|text*]  
**azcli**
**nsg&nbsp;list**
\[**--sub**&nbsp;*id*]
\[**--location**&nbsp;*region*]
\[**--rg**&nbsp;*name*]
\[**--full**]  
**azcli**
**nsg&nbsp;get**
**--sub**&nbsp;*id*
**--rg**&nbsp;*name*
**--name**&nbsp;*nsg*
\[**--format**&nbsp;*json|text|git|csv*]
\[**--include-default**]  
**azcli**
**group&nbsp;list**
\[**--sub**&nbsp;*id*]  
**azcli**
**rg&nbsp;list**
\[**--sub**&nbsp;*id*]  
**azcli**
**nsg&nbsp;compare**
**--sub**&nbsp;*id*
**--left-location**&nbsp;*region*
**--right-location**&nbsp;*region*
\[**--include-default**]
\[**--keep-desc**]  
**azcli**
**vm&nbsp;list**
\[**--sub**&nbsp;*id*]
\[**--location**&nbsp;*region*]
\[**--rg**&nbsp;*name*]
\[**--full**]
\[**--status**]  
**azcli**
**vm&nbsp;get**
**--rg**&nbsp;*name*
**--name**&nbsp;*vm*
\[**--full**]
\[**--status**]  
**azcli**
**vm&nbsp;status**
\[**--location**&nbsp;*region*]
\[**--power**&nbsp;*online|offline|running|deallocated|all*]
\[**--format**&nbsp;*text|json|both*]  
**azcli**
**vm&nbsp;compare**
**--left-location**&nbsp;*region*
**--right-location**&nbsp;*region*
\[**--left-prefix**&nbsp;*p*]
\[**--right-prefix**&nbsp;*p*]
\[**--map**&nbsp;*left=right*]
\[**--format**&nbsp;*json|text|both*]
\[**--ignore-mac**]
\[**--ignore-private-ip**]  
**azcli**
**activity&nbsp;list**
\[**--sub**&nbsp;*id*]
\[**--since**&nbsp;*iso8601*]
\[**--until**&nbsp;*iso8601*]
\[**--offset**&nbsp;*1d*]
\[**--resource-type**&nbsp;*all|type*]
\[**--format**&nbsp;*json|text|both*]
\[**--summary**]  
**azcli**
**asr&nbsp;status**
\[**--sub**&nbsp;*id*]
\[**--rg**&nbsp;*name*]
\[**--vault**&nbsp;*name*]
\[**--format**&nbsp;*text|json|both*]  
**azcli**
**asr&nbsp;vaults|items|jobs**  
**azcli**
**asr&nbsp;wait**
\[**--name**&nbsp;*vm*]
\[**--vault**&nbsp;*name*]  
**azcli**
**backup&nbsp;items**
\[**--sub**&nbsp;*id*]
\[**--rg**&nbsp;*name*]
\[**--vault**&nbsp;*name*]
\[**--vm**&nbsp;*name*]  
**azcli**
**backup&nbsp;points**
\[**--sub**&nbsp;*id*]
\[**--vm**&nbsp;*name*]
\[**--item-id**&nbsp;*id*]  
**azcli**
**backup&nbsp;jobs**
\[**--sub**&nbsp;*id*]
\[**--rg**&nbsp;*name*]
\[**--vault**&nbsp;*name*]
\[**--vm**&nbsp;*name*]  
**azcli**
**backup&nbsp;job**
**--job-id**&nbsp;*id*  
**azcli**
\[**--rw**]
**backup&nbsp;trigger**
\[**--sub**&nbsp;*id*]
\[**--vm**&nbsp;*name*]
\[**--item-id**&nbsp;*id*]
\[**--until**&nbsp;*snapshot|vault*]  
**azcli**
\[**--rw**]
**backup&nbsp;restore**
**--recovery-type**&nbsp;*restore-disks|alternate|original*
\[**--point-id**&nbsp;*id*]
\[**--point**&nbsp;*name*]
**--source-vm**&nbsp;*id*
**--region**&nbsp;*region*
**--storage-account**&nbsp;*id*  
**azcli**
**nic&nbsp;list**  
**azcli**
**nic&nbsp;get**
**--rg**&nbsp;*name*
**--name**&nbsp;*nic*  
**azcli**
**vm&nbsp;nics**
**--rg**&nbsp;*name*
**--name**&nbsp;*vm*  
**azcli**
**vm&nbsp;resources**
**--rg**&nbsp;*name*
**--name**&nbsp;*vm*
\[**--format**&nbsp;*json|text*]  
**azcli**
**vm&nbsp;diskio**
\[*minutes*]
**--name**&nbsp;*vm*
\[**--rg**&nbsp;*name*]
\[**--format**&nbsp;*text|json*]  
**azcli**
**vm&nbsp;vmstat**
\[*minutes*]
**--name**&nbsp;*vm*
\[**--rg**&nbsp;*name*]
\[**--format**&nbsp;*text|json*]  
**azcli**
**inventory&nbsp;https**
\[**--sub**&nbsp;*id*]
\[**--format**&nbsp;*json|text*]  
**azcli**
**inventory&nbsp;software**
\[**--sub**&nbsp;*id*]
\[**--location**&nbsp;*region*]
\[**--rg**&nbsp;*name*]
\[**--name**&nbsp;*vm*]
\[**--format**&nbsp;*json|text*]  
**azcli**
**inventory&nbsp;oslevel**
\[**--sub**&nbsp;*id*]
\[**--location**&nbsp;*region*]
\[**--rg**&nbsp;*name*]
\[**--name**&nbsp;*vm*]
\[**--format**&nbsp;*json|text*]  
**azcli**
**inventory&nbsp;updates**
\[**--sub**&nbsp;*id*]
\[**--location**&nbsp;*region*]
\[**--rg**&nbsp;*name*]
\[**--name**&nbsp;*vm*]
\[**--class**&nbsp;*critical|security|other*]
\[**--format**&nbsp;*json|text*]  
**azcli**
**inventory&nbsp;ip**
\[**--sub**&nbsp;*id*]
\[**--include**&nbsp;*list*]
\[**--format**&nbsp;*json|text*]  
**azcli**
**vm&nbsp;wait**
**--rg**&nbsp;*name*
**--name**&nbsp;*vm*
\[**--power**&nbsp;*online|offline|running|deallocated*]  
**azcli**
\[**--rw**]
**vm&nbsp;power**
**--rg**&nbsp;*name*
**--name**&nbsp;*vm*
**--action**&nbsp;*start|stop|deallocate|restart|shutdown*  
**azcli**
\[**--rw**]
**vm&nbsp;restorepoint**
**--rg**&nbsp;*name*
**--name**&nbsp;*vm*
\[**--collection**&nbsp;*name*]  
**azcli**
**rest**
\[**--method**&nbsp;*GET|PUT|POST|PATCH|DELETE*]
**--url**&nbsp;*url*
\[**--body**&nbsp;*json|-*]  
**azcli**
**cost&nbsp;sections**
\[**--period**&nbsp;*hour|month*]
\[**--format**&nbsp;*json|text*]  
**azcli**
**cost&nbsp;total**
\[**--sub**&nbsp;*id*]
\[**--period**&nbsp;*hour|month*]  
**azcli**
**cost&nbsp;compare**
\[**--sub**&nbsp;*id*]
\[**--period**&nbsp;*hour|month*]

# DESCRIPTION

**azcli**
obtains an OAuth2 access token for Azure Resource Manager
(ARM)
and issues REST calls.
Default mode is GET-only.
**--rw**
(or `AZCLI_RW=1`)
enables PUT, POST, PATCH, and DELETE.
Without it,
creates, deletes, NSG rule changes, disk transfers, blob writes,
**vm power**,
**vm restorepoint**,
and any non-GET
**rest**
call are refused before the request is sent.
**--api-version** *ver*
overrides the pinned API version for that command only.
Other resources touched by the same command stay on their own pin.
The goal is the Azure control plane for the signed-in subscription:
resource groups, inventory, managed disks, disk snapshots, the pieces of a
Linux VM, network read and subnet allocation, NSG rules, disk image
transfer, and blob storage.
Disaster-recovery compare of NSGs and VMs in two regions of one
subscription remains.
Resource Graph is not implemented.
**--dry-run**
on a write prints the cost of that change and does not call Azure.
**--cost-period** *hour|month*
selects the period
(default month, 730 hours).
A section with no rate is reported as a gap and is not counted as zero.
**activity list**
reads the subscription Activity Log
(control-plane journal: start/stop/deallocate and other management ops)
with default
**--resource-type** *all*
and a default window of the last day.
**asr status**
shows Azure Site Recovery reprotect jobs and disk sync progress
(watch-friendly; default format text).
**vm status**
shows virtual machine power state and related runtime telemetry
(agent, health, OS; default format text).

JSON is written to stdout.
Progress and auth prompts go to stderr.

# AUTHENTICATION

Tokens are cached in
*~/.config/azcli/tokens.json*
(mode 0600).

**login**
modes (auto tries device, then PKCE; long-term prefer
*pkce*):

*auto*

> Try
> *device*,
> then
> *pkce*.

*device*

> OAuth2 device code flow.
> Print a URL and user code; complete sign-in in a browser.

*pkce*

> Authorization code + PKCE with a localhost redirect listener
> (pizauth-style UX).

*sp*

> Client credentials.
> Requires
> `AZCLI_CLIENT_SECRET`
> and an app registration with a secret.

*mi*

> System-assigned managed identity.
> Run
> **login --mode mi**
> on the VM.
> **azcli**
> reads the ARM token from the instance metadata service at
> `169.254.169.254`
> (token API 2018-02-01, instance API 2021-02-01)
> and stores no secret and no refresh token.
> *auto*
> does not try this mode.
> The cache subscription is the VM's subscription from instance metadata.
> Commands that omit
> **--sub**
> use it, unless
> `AZCLI_SUB`
> or
> **--sub**
> is set.
> This is the login for
> **backup trigger**
> and
> **vm restorepoint**
> when those commands run as the VM.

Default
*client\_id*
is the public client
(`04b07795-8ddb-461a-bbee-02f9e1bf7b46`)
so device and PKCE can work without creating an app registration first.
For long-term use, register your own public client; see
[azcli-setup(7)](azcli-setup.7.md).

# CONFIGURATION

*conf/azcli.json*
in the project root, or environment:

`AZCLI_TENANT`

> Directory tenant ID.

`AZCLI_SUB`

> Default subscription ID.

`AZCLI_CLIENT_ID`

> OAuth public client ID.

`AZCLI_SCOPE`

> Default
> `https://management.azure.com/user_impersonation offline_access`.

`AZCLI_CLIENT_SECRET`

> Only for
> *sp*
> mode.

# COMMANDS

## login

Interactive token acquisition, service-principal client credentials, or the
system-assigned managed identity on the VM
(**--mode** *mi*).
*mi*
reads the ARM token from the instance metadata service and stores no secret
and no refresh token.
The printed
*client\_id*
is the identity from that response.
On the VM:

	azcli login --mode mi
	azcli --rw backup trigger --until snapshot --vm VM
	azcli --rw vm restorepoint --rg RG --name VM

**backup trigger**
is one Recovery Services job.
Its snapshot tier and its vault tier are the same recovery point.
**vm restorepoint**
is a separate Compute restore point.
Prints a small JSON status object on success.

## logout

Deletes the token cache file.

## token

Prints a raw access token
(refreshes if needed).
A call that Azure rejects with
`ExpiredAuthenticationToken`
refreshes that token and retries once.
Nothing is printed when the refresh works.
The command exits when the refresh fails.
Useful for
`curl -H "Authorization: Bearer ..."`.

## subs

Lists subscriptions visible to the signed-in principal
(JSON array).

## location list

Lists the locations that subscription may use.
*name*
is the value for
**--location**
(`eastus`).
*displayName*
is the portal label.
JSON is the default and returns the ARM objects.
**--format** *text*
prints name, display name, and paired region when the API sent one.
The default API version is 2020-01-01.
**--api-version** *2022-12-01*
adds
*metadata.pairedRegion*
on current subscriptions.
This catalog is not the set of regions where resources already exist.

## group

**group**
and
**rg**
are the same command.
**list**
is every resource group in the subscription.
**get**
reads one group.
**create**
and
**delete**
need
**--rw**.

## nsg list

Lists NSGs in a subscription
(slim JSON: name, location, resourceGroup, rule counts).
Use
**--full**
for complete ARM objects.
Filter with
**--location**
(e.g. `eastus`).

## nsg get

Fetches one NSG including security rules.
**--format** *json*
is the default and prints the ARM document, etag included.
**--format** *text*
prints a padded rule table for a person.
**--format** *git*
and
**--format** *csv*
print one stable row per custom rule, sorted by priority then name.
Columns are kind, priority, name, direction, access, protocol, src\_port, dst\_port, src, dst, src\_asg, dst\_asg, and description.
An empty description stays an empty field.
Address and port lists are sorted.
A single prefix and a one-element prefix list print the same cell.
The git and csv renderings leave out etag, provisioning state, resource GUID, ARM ids, tags, and NIC or subnet associations, so an unchanged policy prints the same bytes.
**--include-default**
adds Azure's default rules with kind
`default`.
The git rendering starts with name, resource group, and location lines.
csv is the header and the rows.
azcli does not write the file.

## nsg compare

Lists all NSGs in
**--sub**
(optional if set in conf/env),
filters by the two locations, pairs by name or prefixes/maps, normalizes rules
(strips etag, ids, provisioning noise),
and emits a JSON diff:
`only_left_nsgs`,
`only_right_nsgs`,
`comparisons[]`,
`summary`.

Always quote shell variables:

	--sub "$SUB"

An empty
`$SUB`
makes the shell drop the word so argv becomes
`--sub --left-location ...`
and the next flag is eaten as the subscription id.
Omit
**--sub**
entirely to use
*conf/azcli.json*
/
`AZCLI_SUB`.

## vm nics

Lists NICs attached to one VM, including MAC and private IPs.

## inventory https

Lists two inventories for one subscription.
**endpoints**
are places a client opens TLS the way it opens HTTPS:
storage account HTTPS endpoints (blob, queue, table, file, dfs, web,
and a custom domain), the private endpoint address for each of those
when one exists, subnet service endpoints
(Microsoft.Storage)
and the other services configured on a subnet ,
Application Gateway listeners whose protocol is Https, and any other
private endpoint
(Key Vault, web, and the rest)
with its private address and DNS name.
A public storage hostname has no address in ARM, so
**ip**
is empty there.
Port is 443 unless the listener says otherwise.
**nsg**
is each inbound Allow rule, custom or default, that covers port 443
(Tcp, Udp, or any protocol)
on an NSG attached to a VM NIC or to that NIC's subnet.
`AllowVNetInBound`
matches because its port range is all ports.
An NSG that is not attached to a VM is omitted.
JSON is an object with
**endpoints**
and
**nsg**.
Text prints those two sections.

## inventory software

Lists installed software reported by Defender for Cloud for the
virtual machines in the subscription.
With no filter every reported package is listed.
**--location**,
**--rg**,
and
**--name**
keep one region, one resource group, or one VM name.
A VM name that exists in more than one resource group is listed once
for each match unless
**--rg**
is set too.
The list is
`Microsoft.Security/softwareInventories`
at API
`2021-05-01-preview`.
An empty list means that collection has no rows.
It does not mean the guest has no packages.
Machine Configuration inventory is a Resource Graph query and is not
this command.
JSON rows have
**vm**,
**resourceGroup**,
**location**,
**software**,
**version**,
**vendor**,
and
**osPlatform**.
Text prints those columns.

## inventory oslevel

Lists the operating system level of each virtual machine.
**osName**
and
**osVersion**
come from that VM's instance view, which the guest agent reports.
**osType**
is Linux or Windows on the OS disk.
**image**
is the marketplace image
(publisher:offer:sku:version)
or the custom image name.
These are not on the short
**vm list**
or
**vm get**
record.
**vm status**
prints
**osName**
in its OS column and does not print the version.
With no filter every VM in the subscription is listed.
**--location**,
**--rg**,
and
**--name**
narrow that list the same way as
**inventory software**.
Each remaining VM is one instance view GET.
A VM whose agent has not reported still appears, with
**osName**
and
**osVersion**
empty.

## inventory updates

Lists pending operating-system updates from the latest Azure Update Manager assessment.
Windows and Linux use the same list.
Each row is one update on one virtual machine.
**class**
is
`critical`,
`security`,
or
`other`.
Critical is used when the vendor classification says critical.
Security is used when it says security and not critical.
Every other vendor classification, including definition updates and a Linux classification of Others, is
`other`.
The command reads the stored assessment.
It does not start a new scan and it does not install updates.
A virtual machine with no pending update in that assessment is omitted.
An Azure Arc machine is omitted.
With no filter every pending update in the subscription is listed.
**--class**
keeps one bucket:
`critical`,
`security`,
or
`other`.
The match ignores case.
**--location**,
**--rg**,
and
**--name**
narrow that list the same way as
**inventory software**.
Text columns are
**VM**,
**RG**,
**LOCATION**,
**CLASS**,
**UPDATE**,
**KB**,
**VERSION**,
**REBOOT**,
and
**ASSESSED**.
JSON also includes the vendor classification string and the vendor published time.

## inventory ip

Lists each allocated address in the subscription, one per line.
A private address comes from a NIC, a load balancer frontend, an
application gateway frontend, a virtual network gateway, or a firewall.
A public address comes from a public IP resource.
A public IP prefix is one line for the prefix.
**NIC**
and
**VM**
are filled when the address is on a NIC.
**VM**
is the virtual machine attached to that NIC.
**ATTACHED**
names the other objects that hold the address:
`pip:name`,
`nat:name`,
`fw:name`,
and the same form for
`vng`,
`lb`,
`appgw`,
`pe`,
`bastion`,
and
`prefix`.
**INCLUDES**
lists every designation that fits that address.
More than one designation can fit.
The designations are
`public`,
`private`,
`prefix`,
`vm`,
`vng`,
`fw`,
`nat`,
`lb`,
`appgw`,
`pe`,
and
`bastion`.
`nat`
is a NAT gateway.
A private address in a subnet that uses a NAT gateway carries
`nat`
as well.
A load balancer inbound NAT rule is
`lb`.
**--include**
takes a comma-separated list and may be repeated.
A row is listed when it carries any named designation.
The includes column still lists every designation on that address.
With no
**--include**
every allocated address is listed.
An address that has not been allocated is omitted.

## vm resources

Lists the ARM resources tied to one VM.
That is the VM, its NICs, each NIC subnet and that subnet's vnet, NSG,
route table, and NAT gateway, any public IP, the OS and data disks, disk
snapshots whose source is one of those disks, and restore point collections
whose source is the VM.
Points inside a collection come from
`$expand=restorePoints`
on the collection.
A subnet or NSG in another resource group is included.

## vm diskio

Prints host disk IO for one VM.
With no
*minutes*
argument each closed minute is one line, and the command exits.
A positive
*minutes*
prints one line per N minutes, aligned to the UTC epoch, and repeats every N minutes.
`HH:MM:SS`
is the UTC start of that interval.
Each line averages the closed one-minute samples in the interval:
`r/s`,
`w/s`,
`rB/s`,
and
`wB/s`
for every managed disk.
`rB`
and
`wB`
are the bytes read and written in the interval.
Those totals are the byte rate times 60, summed across the minutes that published a rate.
A date line and the column header are printed for the first interval of each UTC day.
Each column is five characters.
A value past 99999 is scaled by thousands
`(k)`,
millions
`(M)`,
billions
`(G)`,
or trillions
`(T)`.
The rates are Azure Monitor disk metrics at grain
`PT1M`.
Each repeat loads the minutes since the previous ask, plus overlap for metrics that arrive late, and prints each finished interval once.
An interval that is still missing a minute stays unprinted while the end of that interval is new enough that the next ask will still include it.
A zero is a published average of zero.
A dash is a value that was still empty when the interval had to be printed.
A minute that never published a rate is left out of the average and out of the byte total.

## vm vmstat

Prints one row per closed minute for the VM.
The clock at the left is the UTC minute,
`HH:MM:SS`.
A date line and the column header are printed for the first minute of each UTC day.
Columns are
`Percentage CPU`,
available memory bytes, and the same four disk rates summed across the VM's disks.
With no
*minutes*
argument the command prints the closed minutes in the current window and exits.
A positive
*minutes*
repeats every N minutes and prints each closed minute once.
A row waits while CPU, memory, or a disk rate for that minute is still empty and the next ask will still include it.
A dash means that series was still empty when the row was printed.
The VM can still be running.
A disk value of zero is a published average of zero.
Available memory stays a dash, and does not delay the row, when that metric is not published for the VM.

## vm wait

Polls instance view until the power state has settled, or the timeout expires.
*online*
waits for
*running*.
*starting*
does not count.
*offline*
waits for
*stopped*
or
*deallocated*.
*stopping*
and
*deallocating*
do not count.
An exact code such as
*running*
or
*deallocated*
waits for that code.
Status listings still group
*starting*
with online and the transitional stop states with offline.

## vm power

POST start, powerOff, deallocate, restart, or the
*shutdown*
sequence.
Requires
**--rw**.
*stop*
maps to powerOff:
the guest is stopped and compute stays allocated, so the VM is still billed.
*deallocate*
releases compute and billing for the VM stops.
*shutdown*
is stop followed by deallocate.
It posts powerOff and waits until the state is
*stopped*
(not merely stopping),
then posts deallocate and waits until the state is
*deallocated*.
A VM that is already stopped skips powerOff.
A VM that is already deallocated is left alone.
*start*,
*stop*,
*deallocate*,
and
*restart*
return when ARM accepts the POST
(often HTTP 202).
*shutdown*
waits for the deallocated state
(**--timeout**),
default 1800 seconds, covers the whole sequence .
Bring a deallocated VM back with:

	azcli --rw vm power --rg RG --name VM --action start

*start*
allocates compute and powers the guest on.
There is no separate allocate action.

## vm restorepoint

Creates a VM restore point, which copies the VM's disks together.
Requires
**--rw**.
The restore point name is
`vmcli-helloworld0`,
then
`vmcli-helloworld1`,
and so on, counted per collection.
The default collection name is
`vmcli-`
plus the VM name.
**--collection**
picks another name.
Counters live in
*~/.local/vmcli/counters.json*
as a list of collection name and next index.
Before choosing a name the command lists restore points in that collection.
A 403 is stored in
*~/.local/vmcli/list-restore-points.json*
for that subscription, and later runs skip the list and use the local counter.
Delete that file to try listing again.
The copy is polled until each disk reports completion.
Default API version is 2025-04-01
(**--api-version**)
overrides it for this command only .
Instant access on the collection defaults to on;
**--no-instant-access**
turns it off.
Restore points are billed until deleted.
On the VM, sign in with
**login --mode mi**
first.
The identity needs
`Microsoft.Compute/restorePointCollections/write`
and
`Microsoft.Compute/restorePoints/write`,
or Contributor on the resource group.

## nic list

Lists network interfaces in the subscription or one resource group.

## nic get

Fetches one network interface.
**--full**
prints the ARM object.

## asr wait

Poll protected-item state
(default Protected).

## backup items

Lists Recovery Services backup protected items.
Pass
**--vault**
with
**--rg**
for one vault, or omit both to read every vault in the subscription.
**--vm**
keeps the item whose friendly name, virtual machine id, or item name matches that VM.

## backup points

Lists recovery points for one protected item.

## backup trigger

Starts one on-demand IaaS VM backup in the existing vault.
That job takes a disk snapshot and then copies it into the vault.
Both are tiers on the new recovery point.
**--until** *snapshot*
returns when the job's Take Snapshot task has completed and a new recovery point
carries an instant-restore tier
(InstantRP)
that is not marked Deleted.
The vault copy continues after the command returns.
**--until** *vault*
is the default.
It waits until a new recovery point carries both an instant-restore tier
(InstantRP)
and a vault tier
(HardenedRP or VaultStandard).
A tier marked Deleted does not count.
A new disk snapshot is included in the vault wait result when Azure emits one.
A 403 or AuthorizationFailed stops the command.
On the VM, sign in with
**login --mode mi**
first.
Backup Operator on the vault is required and is assigned from outside the VM.
**--dry-run**
requires
**--item-id**
and does not call Azure.

## backup jobs

Lists Recovery Services jobs in one vault, or in every vault in the subscription.
**--vm**
keeps jobs whose friendly name matches that VM.
The list does not include the task list.

## backup job

Reads one job by
**--job-id**.
The response includes the task list:
Take Snapshot, Transfer data to vault, and Validate Backup.

## backup restore

Restores a Recovery Services recovery point.
**--recovery-type**
is required.
There is no default.
*restore-disks*
writes the disks and does not replace the VM.
*alternate*
creates a different VM and requires
**--target-vm**,
**--target-rg**,
**--vnet**,
and
**--subnet**,
each an ARM id.
*original*
replaces the source VM.
It does not take a target VM.
**--source-vm**,
**--region**,
and
**--storage-account**
are ARM id, region, and storage-account id.
**--dry-run**
requires
**--point-id**,
or
**--item-id**
and
**--point**,
and does not call Azure.
A 403 or AuthorizationFailed stops the command.
The restore POST is not finished at HTTP 202.
This is not
**vm restorepoint**
and not
**snapshot create**.

## rest

Send one ARM URL.
GET is allowed by default.
Other methods require
**--rw**
and return status plus
`Azure-AsyncOperation`,
`Location`,
and
`Retry-After`
when ARM sends them.

## control plane

These commands are the path that creates a Debian VM, stops it, and
copies its disks.
Creating a VM always provisions and boots the guest.
There is no create-and-leave-powered-off request.

	azcli --rw group create --name RG --location eastus
	azcli --rw vnet create --rg RG --name VNET --location eastus --prefix 10.0.0.0/16
	azcli --rw subnet create --rg RG --vnet VNET --name SUBNET --prefix 10.0.0.0/24
	azcli --rw nsg create --rg RG --name NSG --location eastus
	azcli --rw nsg rule add --rg RG --nsg NSG --name ssh --priority 100 --dest-port 22
	azcli --rw public-ip create --rg RG --name PIP --location eastus
	azcli --rw nic create --rg RG --name NIC --location eastus --vnet VNET --subnet SUBNET --nsg NSG --public-ip PIP
	azcli --rw vm create --rg RG --name VM --location eastus --nic NIC --ssh-key-file ~/.ssh/id_ed25519.pub
	azcli --rw vm power --rg RG --name VM --action shutdown
	azcli --rw vm restorepoint --rg RG --name VM
	azcli vm disks --rg RG --name VM
	azcli --rw snapshot create --rg RG --name SNAP --location eastus --disk DISK_ID

**vm create**
defaults to image
`Debian:debian-12:12-gen2:latest`,
size
`Standard_B1s`,
admin user
`debian`,
and an OS disk that is kept if the VM is later deleted
(**--os-disk-delete** *Delete*)
to remove it with the VM .
Pass
**--ssh-key-file**
or
**--ssh-key**,
or a password of 12 to 123 characters
(**--password**)
or
`AZCLI_VM_PASSWORD`.
**vm restorepoint**
writes a restore point
(every disk on the VM, together).
**snapshot create**
writes one
`Microsoft.Compute/snapshots`
object from a disk id.
**vm disks**
prints that id.

**resource list**
pages
*/subscriptions/{id}/resources*
(API 2021-04-01).
**--type**
is an exact type such as
`Microsoft.Compute/disks`
or a namespace such as
`Microsoft.Network`.
**network list**
with no
**--kind**
is that inventory limited to
`Microsoft.Network`.
**--kind**
reads one type:
*vnet*,
*public-ip*,
*route-table*,
*lb*,
*nat*,
*private-endpoint*,
*appgw*,
*nsg*,
or
*nic*.
**network get**
reads one object by
**--id**
or by kind, group, and name.
**subnet create**
allocates a subnet on an existing vnet.
**nsg rule list**
shows custom rules and the platform default rules.
**nsg rule add**
and
**nsg rule remove**
change only custom rules.

**disk upload**
and
**disk download**
move a VHD through a disk SAS
(beginGetAccess),
not a storage-account key .
The file must be a multiple of 512 bytes, end with a VHD footer, and be at
least 20 MiB plus that 512-byte footer.
**disk create --size-gb**
makes an empty disk.
**disk create --upload-bytes**
prepares an upload disk.

**storage account**
is the ARM account
(create, list, delete, and)
**keys**.
**storage container**
and
**storage blob**
are the blob data plane.
The ARM token is the wrong audience for
`*.blob.core.windows.net`.
Blob calls use a storage token from the refresh token
(scope)
`https://storage.azure.com/user_impersonation`,
an account key
(**--account-key**)
or
`AZCLI_STORAGE_KEY`,
or
**--sas**.
The signed-in user also needs a blob data role.
**blob put**
defaults to a block blob;
**--type** *page*
writes a page blob.

## cost

**azcli**
**cost sections**
lists each cost section and whether it has a rate.
**azcli**
**cost total**
sums the priced objects visible to the subscription resource list and to resource groups.
**azcli**
**cost compare**
prints that sum beside Azure Cost Management actual cost for the month to date.
That query is a read
(API 2023-11-01)
and does not need
**--rw**.

**--dry-run**
stops before the write.
**--cost-period** *hour*
or
**month**
chooses the run-rate
(also `AZCLI_COST_PERIOD`).
Free objects
(resource groups, virtual networks, subnets, NSGs, rules, NICs, route tables, containers, and key listing)
report zero.
Public IPs, Linux VM sizes, managed-disk tiers, snapshot GiB, load balancers, NAT gateways, private endpoints, and Application Gateway Standard\_v2 or WAF\_v2
read the public retail price when the object carries the sku, region, and size.
A priced
**--dry-run**
reads that price list and does not call ARM.
A deallocated VM has no compute charge.
A VM with no power state is counted as allocated.
**vm power stop**
stays allocated, so the compute change is zero.
**shutdown**
and
**deallocate**
decrease compute.
**vm power**
does not read the VM, so its dry-run stays a gap unless the size and region are already known.
Restore points, disk transfer, storage-account bytes, blobs, Site Recovery, and raw
**rest**
stay gaps.
Disks and public IPs remain separate lines.
Early totals are incomplete while any gap is present.
A full-month run-rate will not equal a month-to-date Azure bill.

# EXIT STATUS

The **azcli** utility exits&#160;0 on success, and&#160;&gt;0 if an error occurs.

# FILES

*conf/azcli.json*

> Non-secret project defaults.

*~/.config/azcli/tokens.json*

> Access and refresh tokens.

*apidocs/index.md*

> Token-efficient API memory for agents; open only needed topic files.

# SEE ALSO

[azcli-setup(7)](azcli-setup.7.md),
[azcli-login(7)](azcli-login.7.md),
[azcli-nsg(7)](azcli-nsg.7.md)

# AUTHORS

Project local tooling under
*git/sw/azcli*.

OpenBSD 8.0 - December 14, 2026 - AZCLI(1)
