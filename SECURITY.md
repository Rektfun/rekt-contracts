# Security Policy

## Secrets

Never commit `.env`, private keys, paid RPC URLs, API keys, or wallet seed material.

If a key is exposed, rotate it immediately and assume it is compromised.

## Reporting

For now, report security issues privately to the repository owner. Do not open public issues containing exploit steps or live keys.

## Operating Assumptions

- Production runs must use a funded keeper for graduation finalization.
- Owner permissions should be moved to the intended cold wallet or governance address before public launch.
- Public RPC endpoints are not suitable for high-traffic production use.
- Upload and API routes include rate limits and should not be modified to bypass provider or platform limits.
