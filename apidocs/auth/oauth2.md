# oauth2 ARM
ep: https://login.microsoftonline.com/{tenant}/oauth2/v2.0
tenant: id|organizations|common  prefer real tenant id
# modes
A pkce: GET /authorize?client_id&response_type=code&redirect_uri=http://localhost:{port}/&scope&state&code_challenge&code_challenge_method=S256 → local HTTP catch code → POST /token grant_type=authorization_code code redirect_uri client_id code_verifier
B device: POST /devicecode client_id scope → user_code+verification_uri → poll POST /token grant_type=urn:ietf:params:oauth:grant-type:device_code device_code client_id
sp: POST /token grant_type=client_credentials client_id client_secret scope=.default
# public client (no secret)
azcli_app: 04b07795-8ddb-461a-bbee-02f9e1bf7b46  # public client; dedicated app better long-term
# refresh
POST /token grant_type=refresh_token refresh_token client_id scope
# prefer order
auto: B then A. long-term prefer A with own client_id
