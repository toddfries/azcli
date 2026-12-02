# managed disk
pin: 2024-03-02 Azure::Compute::Disk (VM stays 2024-03-01)
GET list sub or rg. GET one. PUT create. DELETE. --rw for PUT/DELETE.
empty: creationData.createOption=Empty, diskSizeGB, sku.name default Standard_LRS
copy: createOption=Copy, sourceResourceId = disk or snapshot id
upload: createOption=Upload, uploadSizeBytes = VHD bytes including 512-byte footer. min 20972032. see disk-upload.md
optional osType Linux|Windows. optional zones.
grant: POST .../disks/{name}/beginGetAccess {access:Read|Write, durationInSeconds, fileFormat:VHD}
200 body.accessSAS, or 202 poll then properties.output.accessSAS
revoke: POST .../endGetAccess {}
azcli disk list|get|create|delete|grant-access|revoke-access|upload|download
