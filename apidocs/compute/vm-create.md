# vm create (debian)
pin: VM 2024-03-01. PUT .../virtualMachines/{name}
Azure always provisions and boots. there is no create-and-leave-off API. after create: azcli --rw vm power --action shutdown (powerOff then deallocate), then vm snapshot (restore point) and/or snapshot create (one disk).
default image Debian:debian-12:12-gen2:latest. default size Standard_B1s. default admin debian. default os disk sku Standard_LRS, deleteOption Detach (disk survives VM delete).
osProfile: ssh public key (disablePasswordAuthentication true, path /home/{admin}/.ssh/authorized_keys) or password 12..123 (AZCLI_VM_PASSWORD). one of them required.
nic: --nic name in the same rg, or a full NIC id. one primary NIC.
steps before the VM exists: group create, vnet create, subnet create, optional nsg + rule, optional public-ip, nic create.
azcli --rw vm create --rg RG --name VM --location eastus --nic NIC --ssh-key-file ~/.ssh/id_ed25519.pub
