# disk image upload and download
VHD only. file size multiple of 512. last 512 bytes start with conectix. min 20972032 (20 MiB + footer).
upload: PUT disk createOption=Upload (or use an existing Upload disk in ReadyToUpload), POST beginGetAccess Write, PUT the SAS URL as a page blob, POST endGetAccess.
page blob: x-ms-version 2023-11-03, x-ms-blob-type PageBlob, x-ms-blob-content-length = file size, then PUT {sas}&comp=page with x-ms-page-write=update and x-ms-range=bytes=start-end. chunks 4 MiB.
do not send the ARM bearer to the SAS host. SAS is the credential. --rw still required (PUT).
download: Read SAS, GET with Range. size = diskSizeBytes+512, else diskSizeGB*1024^3+512, else --vhd-bytes.
revoke even when the transfer fails.
azcli --rw disk upload --rg RG --name D --file PATH --location eastus [--os-type Linux]
azcli --rw disk download --rg RG --name D --file PATH
snapshot download is the same Read SAS path.
