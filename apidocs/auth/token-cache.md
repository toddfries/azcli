# token-cache
path: ~/.config/azcli/tokens.json  mode 0600
fields: access_token refresh_token expires_at(unix) tenant client_id scope mode
refresh if now >= expires_at-120
never commit tokens. conf may hold tenant/client_id only
