# vm-compare same-sub two-region
1 list_sub VMs + list_sub NICs; attach NIC by id (case-insensitive)
2 filter location=left|right
3 pair VMs: name OR --left-prefix/--right-prefix OR --map/--map-file (same as nsg)
4 normalize + field_diff top-level + per-NIC (ordered primary then name)
# top fields
vmSize zones licenseType priority evictionPolicy availabilitySet proximityPlacementGroup osDisk dataDisks imageReference [tags if --keep-tags]
# nic fields
primary macAddress enableIPForwarding enableAcceleratedNetworking networkSecurityGroup(basename) ipConfigurations
# ipconfig fields
primary privateIPAddress privateIPAllocationMethod privateIPAddressVersion subnet(basename) publicIP(basename)
# options
--ignore-mac: drop mac from equality (often always-diff across regions)
--ignore-private-ip: drop privateIPAddress (regional addressing)
--format text|both  lines: @@ field, ~ nic, -/+ only side, @@ macAddress / privateIPAddress
# normalize drop
etag provisioningState full ARM ids (→ basename) NIC resource name for equality (prefix noise)
# pairing example (generic)
eastus rega. ↔ westus regb. + map PRIMARY-vm=DR-vm
# READ-ONLY
# cli
azcli vm compare --left-location centralus --right-location eastus2 --left-prefix rega. --right-prefix regb. --format text
