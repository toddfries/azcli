# scopes
ARM delegated: https://management.azure.com/user_impersonation
or: https://management.azure.com/.default
+ offline_access  # refresh_token
note: trailing-slash .default quirks rare; user_impersonation preferred for public client
aud must be management.azure.com  not graph/outlook
rbac: caller user needs Reader (or more) on sub/rg/resources
