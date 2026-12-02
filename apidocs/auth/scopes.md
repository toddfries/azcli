# scopes
ARM delegated: https://management.azure.com/user_impersonation
or: https://management.azure.com/.default
+ offline_access  # refresh_token
note: trailing-slash .default quirks rare; user_impersonation preferred for public client
aud must be management.azure.com  not graph/outlook
rbac: caller user needs Reader (or more) on sub/rg/resources
blob data plane is a second audience: https://storage.azure.com/user_impersonation offline_access
stored beside the ARM token (cache.scopes). ARM access_token is not sent to *.blob.core.windows.net
sp blob scope: https://storage.azure.com/.default
shared key (account key / AZCLI_STORAGE_KEY) and a user SAS skip this token
