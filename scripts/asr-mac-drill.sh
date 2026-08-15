#!/bin/ksh
# asr-mac-drill.sh — multi-step lab: small free Linux VM → ASR → failover → MAC/NIC preserve
#
# Architecture:
#   * Mutations (create/failover/unprotect): Azure CLI `az` (and optional azcli --rw).
#   * Verify/monitor (power, MAC, ASR sync): ./bin/azcli (GET-only unless --rw).
#   * azcli defaults to GET-only; --rw opts in to POST/PUT/DELETE (see AGENTS.md).
#
# Stops on first error. Resume with --from STEP. Skip cleanup unless --cleanup.
#
# Usage:
#   ./scripts/asr-mac-drill.sh --sub SUBSCRIPTION_ID [options]
#   ./scripts/asr-mac-drill.sh --help
#
# Copyright (c) 2026 Todd T. Fries <todd@fries.net>
# ISC-style (same as LICENSE).

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
AZCLI=${AZCLI:-"$ROOT/bin/azcli"}
STATE_DIR=${STATE_DIR:-"$ROOT/local/asr-mac-drill"}
LOG=

# Defaults (override via flags/env)
SUB=${AZCLI_SUB:-${SUB:-}}
PRIMARY_LOC=${PRIMARY_LOC:-centralus}
DR_LOC=${DR_LOC:-eastus2}
PREFIX=${PREFIX:-azclilab}
VM_SIZE=${VM_SIZE:-Standard_B1s}
# Ubuntu free image (pay-as-you-go marketplace; no Windows license)
IMAGE=${IMAGE:-Canonical:0001-com-ubuntu-server-jammy:22_04-lts-gen2:latest}
FROM_STEP=0
ONLY_STEP=
CLEANUP=0
YES=0
SKIP_ASR_ENABLE=0
VAULT_NAME=
VAULT_RG=

usage() {
	cat <<'EOF'
asr-mac-drill.sh — provision minimal Linux, ASR replicate, failover, NIC/MAC preserve notes

Required:
  --sub ID              Subscription ID (or env AZCLI_SUB / SUB)

Optional:
  --primary-loc LOC     Primary region (default: centralus)
  --dr-loc LOC          DR region (default: eastus2)
  --prefix NAME         Resource name prefix (default: azclilab)
  --vm-size SIZE        VM size (default: Standard_B1s)
  --image URN           az vm image (default: Ubuntu 22.04 gen2)
  --vault NAME          Existing RSV for ASR (if unset, script creates one)
  --vault-rg RG         RG of existing vault
  --state-dir DIR       Local artifacts (default: local/asr-mac-drill)
  --from N              Start at step N (0-based)
  --only N              Run only step N
  --skip-asr-enable     Assume replication already enabled; start at monitor
  --cleanup             Final step deletes lab RGs (dangerous)
  --yes                 Non-interactive
  --help

Steps:
  0  prereq tools + login
  1  create primary RG / VNet / NSG / public IP / small Linux VM
  2  capture primary MAC (azcli vm nics) → state dir
  3  create DR network + cache storage + RSV (if needed)
  4  enable A2A replication (az site-recovery / az rest) — long
  5  wait disks synced (azcli asr wait)
  6  planned/unplanned failover test path to DR
  7  wait DR VM online (azcli vm wait)
  8  capture DR MAC; compare to primary
  9  shutdown DR VM, disable protection, export/save NIC JSON (MAC keep plan)
 10 cleanup (only with --cleanup)

MAC note: NIC MAC is regional fabric identity. Preserving a NIC means
keeping the NIC *resource* in the *same* region (detach/unprotect, do not
delete). You cannot move a NIC/MAC across regions. Re-attach the saved
NIC after a later failover in that region if ASR recreated a different NIC.
EOF
	exit "${1:-0}"
}

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" | tee -a "$LOG" >&2; }
die() { log "ERROR: $*"; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "missing command: $1"; }

run() {
	log "+ $*"
	"$@"
}

azcli_r() {
	# read-only azcli
	run "$AZCLI" "$@"
}

azcli_w() {
	# write-capable azcli
	run "$AZCLI" --rw "$@"
}

json_get() {
	# json_get file jqexpr
	jq -r "$2" "$1"
}

save_json() {
	# save_json path
	local path=$1
	mkdir -p "$(dirname "$path")"
	cat >"$path"
}

step_should_run() {
	local n=$1
	if [ -n "$ONLY_STEP" ]; then
		[ "$n" -eq "$ONLY_STEP" ]
		return $?
	fi
	[ "$n" -ge "$FROM_STEP" ]
}

# --- parse args ---
while [ $# -gt 0 ]; do
	case "$1" in
		--sub) SUB=$2; shift 2 ;;
		--primary-loc) PRIMARY_LOC=$2; shift 2 ;;
		--dr-loc) DR_LOC=$2; shift 2 ;;
		--prefix) PREFIX=$2; shift 2 ;;
		--vm-size) VM_SIZE=$2; shift 2 ;;
		--image) IMAGE=$2; shift 2 ;;
		--vault) VAULT_NAME=$2; shift 2 ;;
		--vault-rg) VAULT_RG=$2; shift 2 ;;
		--state-dir) STATE_DIR=$2; shift 2 ;;
		--from) FROM_STEP=$2; shift 2 ;;
		--only) ONLY_STEP=$2; shift 2 ;;
		--skip-asr-enable) SKIP_ASR_ENABLE=1; shift ;;
		--cleanup) CLEANUP=1; shift ;;
		--yes) YES=1; shift ;;
		--help|-h) usage 0 ;;
		*) die "unknown arg: $1 (try --help)" ;;
	esac
done

[ -n "$SUB" ] || die "need --sub SUBSCRIPTION_ID"
mkdir -p "$STATE_DIR"
LOG="$STATE_DIR/drill.log"
: >>"$LOG"

RG_PRI="${PREFIX}-pri-rg"
RG_DR="${PREFIX}-dr-rg"
VNET_PRI="${PREFIX}-pri-vnet"
VNET_DR="${PREFIX}-dr-vnet"
SUBNET=default
NSG_PRI="${PREFIX}-pri-nsg"
NSG_DR="${PREFIX}-dr-nsg"
VM_PRI="${PREFIX}-pri-vm"
# After failover ASR names recovery VM; we track in state
PIP_PRI="${PREFIX}-pri-pip"
CACHE_SA="${PREFIX}cache$(echo "$SUB" | tr -cd 'a-f0-9' | cut -c1-8)"
# storage account: 3-24 lowercase alphanumeric
CACHE_SA=$(echo "$CACHE_SA" | tr 'A-Z' 'a-z' | cut -c1-24)
[ -z "$VAULT_NAME" ] && VAULT_NAME="${PREFIX}-rsv"
[ -z "$VAULT_RG" ] && VAULT_RG="$RG_DR"

ENV_FILE="$STATE_DIR/env.sh"
META="$STATE_DIR/meta.json"

write_env() {
	cat >"$ENV_FILE" <<EOF
# generated by asr-mac-drill.sh — do not commit
SUB='$SUB'
PRIMARY_LOC='$PRIMARY_LOC'
DR_LOC='$DR_LOC'
PREFIX='$PREFIX'
RG_PRI='$RG_PRI'
RG_DR='$RG_DR'
VM_PRI='$VM_PRI'
VAULT_NAME='$VAULT_NAME'
VAULT_RG='$VAULT_RG'
CACHE_SA='$CACHE_SA'
EOF
}

# ========== steps ==========

step0_prereq() {
	log "=== step 0: prereq ==="
	need az
	need jq
	need "$AZCLI"
	[ -x "$AZCLI" ] || chmod +x "$AZCLI" 2>/dev/null || true
	run az account set --subscription "$SUB"
	run az account show -o table
	# azcli token (may prompt login)
	if ! "$AZCLI" token >/dev/null 2>&1; then
		log "azcli not logged in; running login --mode device"
		run "$AZCLI" login --mode device
	fi
	azcli_r version
	write_env
	printf '%s\n' "{\"sub\":\"$SUB\",\"primary\":\"$PRIMARY_LOC\",\"dr\":\"$DR_LOC\",\"prefix\":\"$PREFIX\"}" >"$META"
	log "state dir: $STATE_DIR"
}

step1_primary_vm() {
	log "=== step 1: primary network + free Linux VM ==="
	run az group create -n "$RG_PRI" -l "$PRIMARY_LOC" --subscription "$SUB" -o none
	run az network nsg create -g "$RG_PRI" -n "$NSG_PRI" --subscription "$SUB" -o none
	# SSH allow for lab (lock down in real use)
	run az network nsg rule create -g "$RG_PRI" --nsg-name "$NSG_PRI" -n AllowSSH \
		--priority 1000 --access Allow --protocol Tcp --direction Inbound \
		--source-address-prefixes '*' --destination-port-ranges 22 \
		--subscription "$SUB" -o none 2>/dev/null || true
	run az network vnet create -g "$RG_PRI" -n "$VNET_PRI" \
		--address-prefix 10.70.0.0/16 --subnet-name "$SUBNET" --subnet-prefix 10.70.1.0/24 \
		--network-security-group "$NSG_PRI" --subscription "$SUB" -o none
	run az network public-ip create -g "$RG_PRI" -n "$PIP_PRI" --sku Standard \
		--allocation-method Static --subscription "$SUB" -o none
	# admin user; password auth off; generate ephemeral SSH key if none
	SSH_DIR="$STATE_DIR/ssh"
	mkdir -p "$SSH_DIR"
	if [ ! -f "$SSH_DIR/id_rsa" ]; then
		run ssh-keygen -t rsa -b 2048 -f "$SSH_DIR/id_rsa" -N '' -q
	fi
	run az vm create \
		--subscription "$SUB" \
		--resource-group "$RG_PRI" \
		--name "$VM_PRI" \
		--image "$IMAGE" \
		--size "$VM_SIZE" \
		--vnet-name "$VNET_PRI" \
		--subnet "$SUBNET" \
		--nsg "$NSG_PRI" \
		--public-ip-address "$PIP_PRI" \
		--admin-username azureuser \
		--ssh-key-values "$SSH_DIR/id_rsa.pub" \
		--os-disk-size-gb 30 \
		--storage-sku Standard_LRS \
		--nic-delete-option Detach \
		--os-disk-delete-option Delete \
		-o json | tee "$STATE_DIR/vm-create.json" >/dev/null
	azcli_r vm wait --sub "$SUB" --rg "$RG_PRI" --name "$VM_PRI" --power online --timeout 900 \
		| tee "$STATE_DIR/vm-pri-status.json" >/dev/null
	log "primary VM is online"
}

step2_capture_primary_mac() {
	log "=== step 2: capture primary MAC ==="
	azcli_r vm nics --sub "$SUB" --rg "$RG_PRI" --name "$VM_PRI" \
		| tee "$STATE_DIR/mac-primary.json" >/dev/null
	azcli_r vm nics --sub "$SUB" --rg "$RG_PRI" --name "$VM_PRI" --format text \
		| tee "$STATE_DIR/mac-primary.txt" >/dev/null || true
	PRI_MAC=$(jq -r '.primaryMac // empty' "$STATE_DIR/mac-primary.json")
	PRI_MAC_C=$(jq -r '.primaryMacCanon // empty' "$STATE_DIR/mac-primary.json")
	PRI_NIC=$(jq -r '.nics[0].name // empty' "$STATE_DIR/mac-primary.json")
	[ -n "$PRI_MAC" ] || die "no primary MAC (is VM fully provisioned?)"
	log "primary MAC=$PRI_MAC canon=$PRI_MAC_C nic=$PRI_NIC"
	# full NIC JSON for later compare
	azcli_r nic get --sub "$SUB" --rg "$RG_PRI" --name "$PRI_NIC" --full \
		| tee "$STATE_DIR/nic-primary-full.json" >/dev/null
	printf '%s\n' "$PRI_MAC" >"$STATE_DIR/primary.mac"
	printf '%s\n' "$PRI_NIC" >"$STATE_DIR/primary.nic"
}

step3_dr_infra() {
	log "=== step 3: DR network + cache storage + vault ==="
	run az group create -n "$RG_DR" -l "$DR_LOC" --subscription "$SUB" -o none
	run az network nsg create -g "$RG_DR" -n "$NSG_DR" --subscription "$SUB" -o none
	run az network vnet create -g "$RG_DR" -n "$VNET_DR" \
		--address-prefix 10.71.0.0/16 --subnet-name "$SUBNET" --subnet-prefix 10.71.1.0/24 \
		--network-security-group "$NSG_DR" --subscription "$SUB" -o none
	# cache storage in primary (A2A cache account lives in source region typically)
	run az storage account create -g "$RG_PRI" -n "$CACHE_SA" -l "$PRIMARY_LOC" \
		--sku Standard_LRS --kind StorageV2 --subscription "$SUB" -o none \
		|| log "cache SA create returned non-zero (may already exist)"
	# Recovery Services vault in DR region
	if az backup vault show -g "$VAULT_RG" -n "$VAULT_NAME" --subscription "$SUB" >/dev/null 2>&1; then
		log "vault $VAULT_NAME already exists"
	else
		run az group create -n "$VAULT_RG" -l "$DR_LOC" --subscription "$SUB" -o none
		# site recovery uses same RSV resource type as backup
		run az backup vault create -g "$VAULT_RG" -n "$VAULT_NAME" -l "$DR_LOC" \
			--subscription "$SUB" -o none \
			|| run az rest --method put \
				--url "https://management.azure.com/subscriptions/${SUB}/resourceGroups/${VAULT_RG}/providers/Microsoft.RecoveryServices/vaults/${VAULT_NAME}?api-version=2023-04-01" \
				--body "{\"location\":\"${DR_LOC}\",\"sku\":{\"name\":\"Standard\"},\"properties\":{}}" \
				-o none
	fi
	# Soft: mark vault for ASR (identity etc. — fabric setup is step 4)
	log "vault=$VAULT_NAME rg=$VAULT_RG"
}

step4_enable_asr() {
	log "=== step 4: enable A2A replication (long-running) ==="
	if [ "$SKIP_ASR_ENABLE" -eq 1 ]; then
		log "skipped (--skip-asr-enable)"
		return 0
	fi
	# Prefer az site-recovery if extension present
	if az extension show -n site-recovery >/dev/null 2>&1 || az extension add -n site-recovery -y >/dev/null 2>&1; then
		log "using site-recovery extension (manual fabric/policy may still be required)"
	fi
	#
	# Full A2A enablement is estate-specific (fabrics, containers, policy, mapping).
	# We attempt a high-level az approach; on failure we print the checklist and exit
	# so the operator can finish in Portal, then resume with --from 5 --skip-asr-enable.
	#
	PRI_VM_ID=$(az vm show -g "$RG_PRI" -n "$VM_PRI" --subscription "$SUB" --query id -o tsv)
	CACHE_ID=$(az storage account show -g "$RG_PRI" -n "$CACHE_SA" --subscription "$SUB" --query id -o tsv)
	VNET_DR_ID=$(az network vnet show -g "$RG_DR" -n "$VNET_DR" --subscription "$SUB" --query id -o tsv)
	TARGET_SUBNET_ID=$(az network vnet subnet show -g "$RG_DR" --vnet-name "$VNET_DR" -n "$SUBNET" --subscription "$SUB" --query id -o tsv)

	printf '%s\n' "$PRI_VM_ID" >"$STATE_DIR/pri-vm-id.txt"
	cat >"$STATE_DIR/asr-enable-hints.txt" <<EOF
Enable Azure-to-Azure replication for:
  VM:     $PRI_VM_ID
  Vault:  /subscriptions/$SUB/resourceGroups/$VAULT_RG/providers/Microsoft.RecoveryServices/vaults/$VAULT_NAME
  Cache:  $CACHE_ID
  Target VNet/subnet: $VNET_DR_ID / $TARGET_SUBNET_ID
  Target RG: $RG_DR
  Target region: $DR_LOC

Portal: Vault → Site Recovery → Enable replication (Azure → Azure).
CLI: after fabrics/containers exist, use az site-recovery protected-item create
     or REST Microsoft.RecoveryServices/.../replicationProtectedItems

When IR completes, resume:
  $0 --sub $SUB --from 5 --skip-asr-enable --prefix $PREFIX --vault $VAULT_NAME --vault-rg $VAULT_RG
EOF
	log "wrote $STATE_DIR/asr-enable-hints.txt"
	# Try automated protected-item if extension supports it (best-effort)
	if az site-recovery protected-item create -h >/dev/null 2>&1; then
		log "attempting az site-recovery protected-item create (may fail if fabrics missing)"
		if az site-recovery protected-item create \
			--vault-name "$VAULT_NAME" \
			--resource-group "$VAULT_RG" \
			--fabric-name "asr-a2a-default" \
			--protection-container "asr-a2a-default" \
			--name "$VM_PRI" \
			--subscription "$SUB" 2>"$STATE_DIR/asr-enable.err"; then
			log "protected-item create accepted"
			return 0
		fi
		log "automated enable failed (expected without full fabric setup); see asr-enable.err"
	fi
	log "STOP: complete ASR enablement (Portal or REST), then re-run with --from 5 --skip-asr-enable"
	die "ASR enable not fully automated for bare subscriptions — finish enablement then resume"
}

step5_wait_replication() {
	log "=== step 5: wait for disk sync / Protected ==="
	azcli_r asr status --sub "$SUB" --rg "$VAULT_RG" --vault "$VAULT_NAME" --format text \
		| tee "$STATE_DIR/asr-status-pre.txt" >/dev/null || true
	azcli_r asr wait --sub "$SUB" --rg "$VAULT_RG" --vault "$VAULT_NAME" \
		--name "$VM_PRI" --timeout 14400 --interval 60 \
		| tee "$STATE_DIR/asr-wait.json" >/dev/null
	log "ASR item Protected/synced"
	azcli_r asr items --sub "$SUB" --rg "$VAULT_RG" --vault "$VAULT_NAME" --format text \
		| tee "$STATE_DIR/asr-items.txt" >/dev/null || true
}

step6_failover() {
	log "=== step 6: initiate failover to DR ==="
	# Prefer planned/test/unplanned via site-recovery CLI
	if az site-recovery protected-item show -h >/dev/null 2>&1; then
		log "listing recovery points / starting unplanned failover (best-effort)"
	fi
	cat >"$STATE_DIR/failover-hints.txt" <<EOF
Initiate failover for protected item $VM_PRI in vault $VAULT_NAME ($VAULT_RG).

Portal: Site Recovery → Replicated items → $VM_PRI → Failover
  (use latest recovery point; unplanned if primary still up for lab)

az: az site-recovery protected-item unplanned-failover \\
  --vault-name $VAULT_NAME --resource-group $VAULT_RG ...

When failover job succeeds, note DR VM name/RG (often $RG_DR / $VM_PRI)
then continue: --from 7
EOF
	# Best-effort: discover recovery VM after user may have failed over
	if [ "${FAILOVER_DONE:-0}" = "1" ] || [ "$YES" -eq 1 ]; then
		log "assuming failover already done (FAILOVER_DONE=1 or --yes probe)"
	else
		log "attempting to detect if recovery VM already exists in $RG_DR"
	fi
	if az vm show -g "$RG_DR" -n "$VM_PRI" --subscription "$SUB" >/dev/null 2>&1; then
		echo "$VM_PRI" >"$STATE_DIR/dr-vm-name.txt"
		echo "$RG_DR" >"$STATE_DIR/dr-vm-rg.txt"
		log "found DR VM $VM_PRI in $RG_DR"
		return 0
	fi
	# scan DR RG for any VM
	DR_VM=$(az vm list -g "$RG_DR" --subscription "$SUB" --query "[0].name" -o tsv 2>/dev/null || true)
	if [ -n "$DR_VM" ] && [ "$DR_VM" != "null" ]; then
		echo "$DR_VM" >"$STATE_DIR/dr-vm-name.txt"
		echo "$RG_DR" >"$STATE_DIR/dr-vm-rg.txt"
		log "found DR VM $DR_VM"
		return 0
	fi
	log "STOP: complete failover (see failover-hints.txt), then --from 7"
	die "DR VM not present yet"
}

step7_wait_dr_up() {
	log "=== step 7: wait DR Linux online ==="
	DR_VM=$(cat "$STATE_DIR/dr-vm-name.txt" 2>/dev/null || echo "$VM_PRI")
	DR_RG=$(cat "$STATE_DIR/dr-vm-rg.txt" 2>/dev/null || echo "$RG_DR")
	# power on if deallocated
	azcli_w vm power --sub "$SUB" --rg "$DR_RG" --name "$DR_VM" --action start \
		| tee "$STATE_DIR/dr-start.json" >/dev/null || log "start may already be running"
	azcli_r vm wait --sub "$SUB" --rg "$DR_RG" --name "$DR_VM" --power online --timeout 1800 \
		| tee "$STATE_DIR/dr-vm-status.json" >/dev/null
	log "DR VM online"
}

step8_capture_dr_mac() {
	log "=== step 8: capture DR MAC + compare ==="
	DR_VM=$(cat "$STATE_DIR/dr-vm-name.txt" 2>/dev/null || echo "$VM_PRI")
	DR_RG=$(cat "$STATE_DIR/dr-vm-rg.txt" 2>/dev/null || echo "$RG_DR")
	azcli_r vm nics --sub "$SUB" --rg "$DR_RG" --name "$DR_VM" \
		| tee "$STATE_DIR/mac-dr.json" >/dev/null
	azcli_r vm nics --sub "$SUB" --rg "$DR_RG" --name "$DR_VM" --format text \
		| tee "$STATE_DIR/mac-dr.txt" >/dev/null || true
	DR_MAC=$(jq -r '.primaryMac // empty' "$STATE_DIR/mac-dr.json")
	DR_MAC_C=$(jq -r '.primaryMacCanon // empty' "$STATE_DIR/mac-dr.json")
	DR_NIC=$(jq -r '.nics[0].name // empty' "$STATE_DIR/mac-dr.json")
	PRI_MAC_C=$(cat "$STATE_DIR/primary.mac" 2>/dev/null | tr -d ':-' | tr 'a-f' 'A-F')
	# normalize primary from file (may be display form)
	if [ -f "$STATE_DIR/mac-primary.json" ]; then
		PRI_MAC_C=$(jq -r '.primaryMacCanon // empty' "$STATE_DIR/mac-primary.json")
	fi
	log "DR MAC=$DR_MAC canon=$DR_MAC_C nic=$DR_NIC"
	log "PRI canon=$PRI_MAC_C"
	{
		echo "primary_mac_canon=$PRI_MAC_C"
		echo "dr_mac_canon=$DR_MAC_C"
		if [ -n "$PRI_MAC_C" ] && [ "$PRI_MAC_C" = "$DR_MAC_C" ]; then
			echo "mac_match=YES"
		else
			echo "mac_match=NO (expected for cross-region ASR — fabric assigns new MAC)"
		fi
	} | tee "$STATE_DIR/mac-compare.txt"
	azcli_r nic get --sub "$SUB" --rg "$DR_RG" --name "$DR_NIC" --full \
		| tee "$STATE_DIR/nic-dr-full.json" >/dev/null
	printf '%s\n' "$DR_NIC" >"$STATE_DIR/dr.nic"
	printf '%s\n' "$DR_MAC" >"$STATE_DIR/dr.mac"
}

step9_unprotect_save_nic() {
	log "=== step 9: stop DR VM, disable ASR protection, save NIC for reattach ==="
	DR_VM=$(cat "$STATE_DIR/dr-vm-name.txt" 2>/dev/null || echo "$VM_PRI")
	DR_RG=$(cat "$STATE_DIR/dr-vm-rg.txt" 2>/dev/null || echo "$RG_DR")
	DR_NIC=$(cat "$STATE_DIR/dr.nic" 2>/dev/null || true)
	[ -n "$DR_NIC" ] || DR_NIC=$(jq -r '.nics[0].name // empty' "$STATE_DIR/mac-dr.json")

	# 1) deallocate so NIC can be detached cleanly
	azcli_w vm power --sub "$SUB" --rg "$DR_RG" --name "$DR_VM" --action deallocate \
		| tee "$STATE_DIR/dr-deallocate.json" >/dev/null || true
	azcli_r vm wait --sub "$SUB" --rg "$DR_RG" --name "$DR_VM" --power deallocated --timeout 1200 \
		| tee "$STATE_DIR/dr-deallocated.json" >/dev/null || true

	# 2) disable protection / remove from ASR so vault does not reclaim NIC
	cat >"$STATE_DIR/unprotect-hints.txt" <<EOF
Disable protection for $DR_VM / source $VM_PRI in vault $VAULT_NAME without deleting disks/NIC if prompted.

Portal: Replicated items → ... → Remove (disable protection)
Keep: network interfaces (do NOT delete NIC $DR_NIC)

az site-recovery protected-item delete ... (check flags for keep disks)
EOF
	log "wrote unprotect-hints.txt — attempting disable if CLI available"
	# best-effort delete protected item
	az site-recovery protected-item delete \
		--vault-name "$VAULT_NAME" --resource-group "$VAULT_RG" \
		--fabric-name "asr-a2a-default" --protection-container "asr-a2a-default" \
		--name "$VM_PRI" --subscription "$SUB" -y 2>"$STATE_DIR/unprotect.err" || \
		log "protected-item delete failed (do it in Portal); continuing to NIC export"

	# 3) export NIC ARM JSON (authoritative for MAC + IP config)
	azcli_r nic get --sub "$SUB" --rg "$DR_RG" --name "$DR_NIC" --full \
		| tee "$STATE_DIR/nic-dr-preserved-full.json" >/dev/null
	az network nic show -g "$DR_RG" -n "$DR_NIC" --subscription "$SUB" -o json \
		| tee "$STATE_DIR/nic-dr-preserved-az.json" >/dev/null

	# 4) detach NIC from VM (keep NIC resource + MAC in region)
	#    After detach, delete VM without deleting NIC if desired.
	log "detaching NIC $DR_NIC from VM (az)"
	# Create a temporary secondary? Azure requires at least one NIC — so:
	# Option A: delete VM with --nic-delete-option Detach (already set on create for primary)
	# For DR VM created by ASR, set delete option then delete VM.
	run az vm update -g "$DR_RG" -n "$DR_VM" --subscription "$SUB" \
		--set "storageProfile.osDisk.deleteOption=Delete" 2>/dev/null || true
	# Delete VM, keep NIC
	if [ "$YES" -eq 1 ]; then
		run az vm delete -g "$DR_RG" -n "$DR_VM" --subscription "$SUB" --yes \
			|| die "vm delete failed"
	else
		log "About to delete VM $DR_VM but KEEP nic $DR_NIC"
		log "Re-run with --yes --from 9 to execute delete, or delete manually with NIC retained"
	fi

	# Verify NIC still exists with MAC
	azcli_r nic get --sub "$SUB" --rg "$DR_RG" --name "$DR_NIC" --format text \
		| tee "$STATE_DIR/nic-after-detach.txt" >/dev/null || true

	cat >"$STATE_DIR/reattach-playbook.txt" <<EOF
PRESERVED NIC (same region $DR_LOC only):
  rg=$DR_RG  nic=$DR_NIC
  mac=$(cat "$STATE_DIR/dr.mac" 2>/dev/null)
  full JSON: $STATE_DIR/nic-dr-preserved-full.json

After a future failover creates a NEW NIC on a new VM:
  1. Deallocate new VM
  2. az network nic ip-config update / az vm nic add to attach $DR_NIC
  3. Remove the ASR-created NIC if unneeded
  4. Start VM; confirm MAC with:
       $AZCLI vm nics --sub $SUB --rg <rg> --name <vm> --format text

Primary region already retains MAC across operations; this playbook targets DR stickiness.
EOF
	log "wrote reattach-playbook.txt"
}

step10_cleanup() {
	log "=== step 10: cleanup lab RGs ==="
	[ "$CLEANUP" -eq 1 ] || { log "skip cleanup (pass --cleanup)"; return 0; }
	[ "$YES" -eq 1 ] || die "cleanup requires --yes"
	run az group delete -n "$RG_PRI" --subscription "$SUB" --yes --no-wait || true
	run az group delete -n "$RG_DR" --subscription "$SUB" --yes --no-wait || true
	log "delete accepted (async)"
}

# ========== main ==========

log "asr-mac-drill start sub=$SUB primary=$PRIMARY_LOC dr=$DR_LOC prefix=$PREFIX"

step0_prereq

if step_should_run 1; then step1_primary_vm; fi
if step_should_run 2; then step2_capture_primary_mac; fi
if step_should_run 3; then step3_dr_infra; fi
if step_should_run 4; then step4_enable_asr; fi
if step_should_run 5; then step5_wait_replication; fi
if step_should_run 6; then step6_failover; fi
if step_should_run 7; then step7_wait_dr_up; fi
if step_should_run 8; then step8_capture_dr_mac; fi
if step_should_run 9; then step9_unprotect_save_nic; fi
if step_should_run 10; then step10_cleanup; fi

log "asr-mac-drill finished OK (artifacts under $STATE_DIR)"
exit 0
