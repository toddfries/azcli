AZCLI-LOGIN(7) - Miscellaneous Information Manual

# NAME

**azcli-login** - authentication flows used by azcli

# DESCRIPTION

**azcli**
supports device code, PKCE, a service principal, and the system-assigned
managed identity on a VM.
*auto*
tries device code, then PKCE.
Prefer PKCE long-term.

# TOKEN CACHE

*~/.config/azcli/tokens.json*
fields:
`access_token`,
`refresh_token`,
`expires_at`
(unix seconds),
`tenant`,
`client_id`,
`scope`,
`mode`.

**azcli token**
and all data commands call
**get\_access\_token**()
which:

1.	Returns cached access token if
	`expires_at - 120 > now`.

2.	Tries refresh\_token grant when present.

3.	For
	*mode mi*,
	reads the instance metadata service again.

4.	Else errors asking you to run
	**azcli login**.
	An expired device, PKCE, or service-principal cache with no refresh token cannot be renewed in place.

# MODE DEVICE

	POST https://login.microsoftonline.com/{tenant}/oauth2/v2.0/devicecode
	  client_id=...
	  scope=https://management.azure.com/user_impersonation offline_access
	
	# user visits verification_uri, enters user_code
	
	POST .../token
	  grant_type=urn:ietf:params:oauth:grant-type:device_code
	  device_code=...
	  client_id=...

# MODE PKCE

1.	Bind
	`127.0.0.1:ephemeral`.

2.	Create
	`code_verifier`
	and S256
	`code_challenge`.

3.	Open authorize URL with
	`response_type=code`,
	`redirect_uri=http://localhost:PORT/`,
	PKCE params,
	scope as above.

4.	Browser redirects to localhost; capture
	`code`
	and
	`state`.

5.	POST token endpoint with
	`authorization_code`
	and
	`code_verifier`.

# MODE SP

Client credentials with secret.
Unattended only.

# MODE MI

System-assigned managed identity.
*auto*
does not try this mode.
Run it on the VM, before
**backup trigger**
or
**vm restorepoint**:

	azcli login --mode mi

No
*client\_id*
query, no secret, and no refresh token.

	GET http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https://management.azure.com/
	  Metadata: true
	
	GET http://169.254.169.254/metadata/instance?api-version=2021-02-01
	  Metadata: true

The token response supplies the identity
*client\_id*.
The instance document supplies
*compute.subscriptionId*.
The tenant is the
*tid*
claim in the access token.
An explicit
`AZCLI_SUB`
still overrides that subscription;
**--sub**
overrides both.

# SECURITY

*	Never commit
	*tokens.json*
	or client secrets.

*	Public client + PKCE does not use a client secret.

*	ARM calls use only the access token over HTTPS.

# SEE ALSO

[azcli(1)](azcli.1.md),
[azcli-setup(7)](azcli-setup.7.md)

OpenBSD 8.0 - December 12, 2026 - AZCLI-LOGIN(7)
