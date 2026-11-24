# VPS Proxy Stack

Nginx reverse proxy stack with certbot certificate renewals.

## Services

| Service  | Purpose                                  | Notes                                                                     |
| -------- | ---------------------------------------- | ------------------------------------------------------------------------- |
| nginx    | Public HTTP/HTTPS entrypoint             | Exposes 80 and 443                                                        |
| certbot  | Certificate renewal loop                 | Uses nginx webroot challenge over the shared certbot volumes              |
| authelia | SSO/forward auth for protected VPS apps  | Exposed via auth.example.com                                     |
| kong     | API gateway for Bearer JWT auth (Ollama) | DB-less config built from kong/kong.yml + host-only kong/kong.secrets.yml |

## Important Paths

- [docker-compose.yml](docker-compose.yml)
- [conf.d](conf.d)
- [authelia/configuration.yml](authelia/configuration.yml)
- [authelia/users_database.example.yml](authelia/users_database.example.yml)
- [kong/kong.yml](kong/kong.yml)
- [kong/kong.secrets.example.yml](kong/kong.secrets.example.yml)
- [kong/README.md](kong/README.md)
- certbot data: ./certbot/conf and ./certbot/www

## Required Env Variables

The deploy payload for this stack must include:

- `AUTHELIA_SESSION_SECRET`
- `AUTHELIA_STORAGE_ENCRYPTION_KEY`
- `AUTHELIA_IDENTITY_VALIDATION_RESET_PASSWORD_JWT_SECRET`

Missing values will fail container startup by design.
Authelia consumes these values directly from the container environment, so no extra config templating step is required.
The Authelia bootstrap user database lives on the host as `authelia/users_database.yml` and is not synced from the repo.
Kong now uses a declarative file and has no database secret requirement.
Kong JWT secrets are stored in host-only `kong/kong.secrets.yml` and merged into `kong/kong.runtime.yml` during deploy.
Deploy includes a startup guard that fails when `kong/kong.secrets.yml` is missing or empty (override: `KONG_REQUIRE_SECRETS_FILE=0`).

## Traffic Flow

```text
internet
  -> :80/:443 on VPS
  -> nginx (conf.d/*.conf)
  -> upstream apps/services

certbot renew loop
  -> uses the nginx-served /.well-known/acme-challenge/ webroot
  -> writes certs to ./certbot/conf
  -> nginx reads certs and reloads periodically

authelia flow (perplexica, claw, autogen, trade)
  -> request hits nginx protected vhost
  -> nginx auth_request checks authelia
  -> user authenticates on auth.example.com

Authelia supports TOTP, WebAuthn security keys, and Passkeys. For services
behind the Authelia auth-request flow, use a `two_factor` policy to require a
second factor.

kong flow (for bearer JWT endpoints)
  -> request hits nginx and is forwarded to kong (when enabled per-host)
  -> kong validates bearer JWT
  -> kong proxies to upstream service
```

## First-Run Notes

- Authelia bootstrap user is defined in [authelia/users_database.yml](authelia/users_database.yml).
- Use [authelia/users_database.example.yml](authelia/users_database.example.yml) for commands to generate secrets and password hashes.
- Change the bootstrap password immediately after first login.
- Use [bootstrap-vps-proxy-certbot.sh](bootstrap-vps-proxy-certbot.sh) for first-time certificate issuance on the VPS. It uses webroot when nginx is already running and falls back to standalone for a true first boot.
- Kong bearer JWT config instructions are in [kong/README.md](kong/README.md).
- The deploy script [ci-deploy-vps-proxy](../../ci-deploy-scripts/ci-deploy-vps-proxy) now auto-applies `ufw-docker allow nginx_proxy 80/tcp` and `ufw-docker allow nginx_proxy 443/tcp` when `ufw-docker` is installed.

## Deployment

- Workflow: [deploy-vps.yml](../../docs/workflows/deploy-vps.yml)
- Deploy script: [ci-deploy-vps-proxy](../../ci-deploy-scripts/ci-deploy-vps-proxy)
- Host service restarted: vps-proxy.service

## Local Commands

```bash
docker compose -f vps/proxy-stack/docker-compose.yml config
docker compose -f vps/proxy-stack/docker-compose.yml up -d
docker compose -f vps/proxy-stack/docker-compose.yml ps
```
