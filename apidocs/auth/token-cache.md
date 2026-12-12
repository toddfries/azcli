# token-cache
path: ~/.config/azcli/tokens.json  mode 0600
fields: access_token refresh_token expires_at(unix) tenant client_id scope mode
mode mi also stores subscription_id and omits refresh_token
refresh if now >= expires_at-120
mode mi refreshes by reading IMDS again (2018-02-01 token, 2021-02-01 instance)
never commit tokens. conf may hold tenant/client_id only
