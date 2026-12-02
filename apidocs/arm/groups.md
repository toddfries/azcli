# resource groups
same pin as resources: 2021-04-01
GET/PUT/DELETE /subscriptions/{sub}/resourcegroups/{name}?api-version=
PUT body: {"location":"eastus"}
DELETE removes the group and everything in it. --rw.
azcli group list|get|create|delete
