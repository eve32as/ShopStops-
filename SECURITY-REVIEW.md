# Security review

- **Low — admin Content Security Policy:** `docker/admin/nginx.conf` previously
  allowed connections to any HTTPS origin, weakening the defense against data
  exfiltration if script execution were compromised. No exploit was demonstrated.
  The default policy permits connections only to the admin origin. Configured
  OIDC images also allow the reviewed token endpoint's exact HTTPS origin.
  The gateway must be served under that same admin HTTPS origin; sign-in pins
  API requests to `/v1`. No wildcard or broad HTTPS source is permitted.

This change does not constitute a production security approval. Identity,
deployment, payment, and operational release gates remain documented in
`docs/production-readiness.md` and `docs/production-launch-status.md`.
