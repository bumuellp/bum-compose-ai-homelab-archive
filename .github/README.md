# GitHub Automation

This folder contains reusable composite actions. The deployment/test workflows that used them are
archived in [docs/workflows](../docs/workflows), where GitHub Actions does not run them.

## Structure

```text
.github/
`-- actions/
    |-- build-ghcr-image/          # Build + push image to GHCR
    |-- run-authorized-ssh-script/ # Pipe env payload and run remote script
    |-- run-deploy-script-tests/   # Execute deploy-script test suite
    `-- sync-rsync-path/           # Rsync local path to remote host

docs/
`-- workflows/                     # Inactive, reference only
    |-- ci.yml                     # Shared lint/CI workflow call
    |-- deploy-host-foundations.yml # Deploys systemd units & deploy scripts
    |-- deploy-vps.yml             # Deploys VPS proxy & logging stacks
    |-- deploy-homelab-docker.yml  # Deploys Homelab logging stack
    |-- deploy-homelab-podman.yml  # Deploys Homelab LLM stack
    |-- test-deploy-scripts.yml    # CI test suite for deploy scripts
    `-- trivy-scan.yml             # Security scanning & SBOMs
```

## GitHub Secrets and Variables Configuration

Configure these values in GitHub under **Repository Settings > Secrets and variables > Actions**:

### 1. Repository Secrets (`Secrets` tab)

| Secret Name               | Purpose / Scope                                |
| :------------------------ | :--------------------------------------------- |
| `VPS_SSH_USER`            | Remote SSH deploy user for VPS host            |
| `VPS_PROXY_ENV`           | Environment payload for VPS proxy stack        |
| `VPS_LOGGING_ENV`         | Environment payload for VPS logging stack      |
| `HOMELAB_DOCKER_SSH_USER` | Remote SSH deploy user for Homelab Docker host |
| `HOMELAB_LOGGING_ENV`     | Environment payload for Homelab logging stack  |
| `HOMELAB_PODMAN_SSH_USER` | Remote SSH deploy user for Homelab Podman host |
| `HOMELAB_LLM_ENV`         | Environment payload for Homelab LLM stack      |
| `GHCR_USERNAME`           | Registry username for GHCR image operations    |
| `GHCR_PAT`                | Personal Access Token with package permissions |

### 2. Repository Variables (`Variables` tab)

| Variable Name             | Purpose / Scope                                               | Default Value              |
| :------------------------ | :------------------------------------------------------------ | :------------------------- |
| `VPS_SSH_HOST`            | Host IP / hostname for VPS SSH connection                     | `172.17.0.1`               |
| `VPS_SSH_PORT`            | SSH port for VPS                                              | `<your-ssh-port>`          |
| `HOMELAB_DOCKER_SSH_HOST` | Host IP / hostname for Homelab Docker SSH                     | `172.17.0.1`               |
| `HOMELAB_DOCKER_SSH_PORT` | SSH port for Homelab Docker (leave empty for default port 22) | `""`                       |
| `HOMELAB_PODMAN_SSH_HOST` | Host IP / hostname for Homelab Podman SSH                     | `host.containers.internal` |
| `HOMELAB_PODMAN_SSH_PORT` | SSH port for Homelab Podman                                   | `22`                       |
