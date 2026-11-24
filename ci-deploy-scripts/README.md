# CI Deploy Scripts

Host-side deployment entrypoints used by GitHub Actions workflows.

These scripts implement a strict privilege boundary: CI runners call a small, fixed set of scripts instead of running broad root-capable commands directly.

## Security Model

```text
runner job
  -> ssh + stdin payload
  -> one authorized script
  -> controlled operations only

instead of:
runner job
  -> generic sudo rsync/bash/systemctl commands
```

Design goals:

- Keep sudo surface minimal and auditable
- Keep deploy logic on the target host, near container runtime
- Keep secrets in transient env payloads, not committed files

## Deploy Flow

```text
workflow
  -> sync-rsync-path action
      -> host staging path (or direct stack path)
  -> run-authorized-ssh-script action
      -> cat env payload to script stdin
  -> ci-deploy-<stack>
      -> write .env
      -> pull images
      -> restart service
      -> health check
      -> optional safe cleanup
```

## Script Inventory

| Script                                                                   | Host runtime                  | Expected caller                  | Stack path                     | Service restart                                |
| ------------------------------------------------------------------------ | ----------------------------- | -------------------------------- | ------------------------------ | ---------------------------------------------- |
| [ci-deploy-vps-proxy](ci-deploy-vps-proxy)                               | Docker (root)                 | `<vps-deploy-user>` via sudo     | /opt/stacks/proxy-stack        | vps-proxy.service                              |
| [ci-deploy-vps-logging](ci-deploy-vps-logging)                           | Docker (root)                 | `<vps-deploy-user>` via sudo     | /opt/stacks/logging-stack      | vps-logging.service                            |
| [ci-deploy-homelab-logging](ci-deploy-homelab-logging)                   | Docker (root)                 | `<homelab-deploy-user>` via sudo | /opt/stacks/logging-stack      | homelab-logging.service                        |
| [ci-deploy-homelab-llm](ci-deploy-homelab-llm)                           | Podman (rootless)             | `<podman-deploy-user>`, no sudo  | ~/.config/containers/llm-stack | systemctl --user llm-compose.service           |
| [ci-deploy-homelab-llm-agent-update](ci-deploy-homelab-llm-agent-update) | Podman (rootless)             | `<podman-deploy-user>`, no sudo  | ~/.config/containers/llm-stack | podman compose up -d --no-deps agent-framework |
| [ci-update-host-foundations](ci-update-host-foundations)                 | Docker (root) / Podman (user) | deploy user (sudo or user)       | N/A (Host setup)               | systemctl (daemon-reload)                      |

Podman-specific behavior in [ci-deploy-homelab-llm](ci-deploy-homelab-llm):

- Renders templates from .env placeholders into:
  - searxng/settings.yml
  - mcpo/config.json
  - openclaw_data/openclaw.json
- Authenticates to GHCR and pulls private images before restart

## Host Setup

### 1. Install scripts

```bash
# VPS Docker host
sudo cp ci-deploy-vps-proxy /usr/local/sbin/
sudo cp ci-deploy-vps-logging /usr/local/sbin/
sudo cp ci-update-host-foundations /usr/local/sbin/
sudo chmod 755 /usr/local/sbin/ci-deploy-vps-proxy /usr/local/sbin/ci-deploy-vps-logging /usr/local/sbin/ci-update-host-foundations

# Homelab Docker host
sudo cp ci-deploy-homelab-logging /usr/local/sbin/
sudo cp ci-update-host-foundations /usr/local/sbin/
sudo chmod 755 /usr/local/sbin/ci-deploy-homelab-logging /usr/local/sbin/ci-update-host-foundations

# Homelab Podman host (install as the deploy user, not via sudo)
install -d -m 0755 "$HOME/.local/bin"
install -m 755 ci-deploy-homelab-llm "$HOME/.local/bin/"
install -m 755 ci-deploy-homelab-llm-agent-update "$HOME/.local/bin/"
install -m 755 ci-update-host-foundations "$HOME/.local/bin/"
```

### 2. Create Staging Paths

```bash
sudo mkdir -p /var/tmp/ci-deploy
sudo chmod 1777 /var/tmp/ci-deploy
```

### 3. Configure sudoers

Template file: [sudoers.d-ci-runner](sudoers.d-ci-runner)

VPS example (`<vps-deploy-user>`, configured via `secrets.VPS_SSH_USER`):

```sudoers
<vps-deploy-user> ALL=(root) NOPASSWD: /usr/local/sbin/ci-deploy-vps-proxy, /usr/local/sbin/ci-deploy-vps-logging, /usr/local/sbin/ci-update-host-foundations
```

Homelab Docker example (`<homelab-deploy-user>`, configured via `secrets.HOMELAB_DOCKER_SSH_USER`):

```sudoers
<homelab-deploy-user> ALL=(root) NOPASSWD: /usr/local/sbin/ci-deploy-homelab-logging, /usr/local/sbin/ci-update-host-foundations
```

Homelab Podman deploy scripts run as the rootless Podman user and do not require sudo.
The workflow expects `HOMELAB_PODMAN_SSH_USER` to be provided as a GitHub secret for that host account.

### 4. Validate

```bash
sudo visudo -c -f /etc/sudoers.d/ci-runner
sudo -u <deploy-user> sudo -l
```

## Cleanup Policy

Scripts include conservative post-deploy cleanup after successful health checks.

Supported controls:

- ENABLE_CLEANUP (default: 1)
- IMAGE_PRUNE_UNTIL (default: 240h)
- CONTAINER_PRUNE_UNTIL (default: 168h)
- BUILDER_PRUNE_UNTIL (Docker scripts, default: 240h)
- CI_DEPLOY_GHCR_USERNAME (Podman script fallback for GHCR username)
- HOMELAB_PODMAN_SSH_USER (workflow SSH account for the rootless Podman host)

Precedence:

1. Runtime env vars
2. /etc/default/ci-deploy via CI_DEPLOY_* keys
3. Script defaults

Install defaults file:

```bash
sudo install -m 0644 -o root -g root ci-deploy-scripts/ci-deploy.defaults /etc/default/ci-deploy
```

Safety rules:

- No volume prune
- No network prune
- Cleanup failures do not fail deployment
- Best-effort flock lock to avoid concurrent prune races

## Test Suite

Run all deploy-script tests:

```bash
ci-deploy-scripts/tests/run-tests.sh
```

Covered scripts:

- ci-deploy-vps-proxy
- ci-deploy-vps-logging
- ci-deploy-homelab-logging
- ci-deploy-homelab-llm
- ci-deploy-homelab-llm-agent-update
- ci-update-host-foundations

## Troubleshooting Quick Hits

Script missing or not executable:

```bash
sudo ls -la /usr/local/sbin/ci-deploy-vps-proxy
```

Permission denied / sudo mismatch:

```bash
sudo visudo -c -f /etc/sudoers.d/ci-runner
sudo -u <deploy-user> sudo -l | grep ci-deploy
```

Manual health check of target service:

```bash
sudo systemctl status vps-proxy.service
sudo systemctl status vps-logging.service
sudo systemctl status homelab-logging.service
systemctl --user status llm-compose.service
```
