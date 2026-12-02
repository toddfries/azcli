# storage account (ARM)
pin 2023-05-01 Azure::Storage::Account
name: 3-24 lowercase letters or digits.
PUT: sku Standard_LRS, kind StorageV2, minimumTlsVersion TLS1_2, allowBlobPublicAccess false, supportsHttpsTrafficOnly true.
listKeys is POST .../listKeys. returns key material. --rw. azcli storage account keys
this is the control plane. blob bytes are storage/blob.md and need a different token.
azcli storage account list|get|create|delete|keys
