# blob data plane
host: https://{account}.blob.core.windows.net  (--suffix overrides; default is public cloud)
x-ms-version: 2023-11-03
auth, first match: --sas query, --account-key or AZCLI_STORAGE_KEY (Shared Key), else OAuth scope https://storage.azure.com/user_impersonation offline_access
the ARM bearer is the wrong audience and will 401. get_scoped_token uses the refresh token and stores the storage token under cache.scopes without replacing the ARM access_token. the app needs that delegated permission; the user needs a blob data role (Storage Blob Data Contributor, or Reader for GET). sp mode uses https://storage.azure.com/.default and AZCLI_CLIENT_SECRET, also without replacing the ARM token.
list containers: GET /?comp=list  XML → JSON names
container create/delete: PUT/DELETE /{container}?restype=container  --rw
list blobs: GET /{container}?restype=container&comp=list[&prefix=]  NextMarker loop
blob get: GET, optional Range when --size is set
blob put --type block (default): Put Block 4 MiB + Put Block List. empty file is one Put Blob.
blob put --type page: page blob, size multiple of 512. same page ranges as disk upload.
blob delete: DELETE
blob copy: PUT with x-ms-copy-source
queues, tables, files, leases, and blob snapshots are not this client.
azcli storage container list|create|delete --account NAME
azcli storage blob list|get|put|delete|copy --account NAME --container C
