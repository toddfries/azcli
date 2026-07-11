# oauth2 ARM
ep: https://login.microsoftonline.com/{tenant}/oauth2/v2.0
tenant: id|organizations|common  prefer real tenant id
# modes
A pkce: GET /authorize?client_id&response_type=code&redirect_uri=http://localhost:{port}/&scope&state&code_challenge&code_challenge_method=S256 → local HTTP catch code → POST /token grant_type=authorization_code code redirect_uri client_id code_verifier
B device: POST /devicecode client_id scope → user_code+verification_uri → poll POST /token grant_type=urn:ietf:params:oauth:grant-type:device_code device_code client_id
C az: `az account get-access-token --resource https://management.azure.com -o json` → accessToken expiresOn
# public client (no secret)
azcli_app: 04b07795-8ddb-461a-bbee-02f9e1bf7b46  # MS Azure CLI; works often; dedicated app better long-term
# refresh
POST /token grant_type=refresh_token refresh_token client_id scope
# prefer order short-term
C if az logged-in → B → A  long-term prefer A w/ own client_id
