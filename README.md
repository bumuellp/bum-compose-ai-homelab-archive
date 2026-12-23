# Homelab Infrastructure (Legacy Compose Archive)

> [!NOTE]
> **Archived Repository**: This repository is a sanitized, read-only archive of the retired v1 homelab setup (Docker Compose + rootless Podman + Nginx/Kong/Authelia/CrowdSec on bare-metal Linux and a single VPS).
> It has been superseded by a declarative Proxmox VE + K3s GitOps architecture.

A self-hosted homelab as it ran in production: a public VPS reverse proxy with SSO and intrusion detection, connected over WireGuard to a home server running local LLMs and central monitoring, all deployed through GitHub Actions.

Published as a reference for ideas and examples. It is not maintained, and domains, users and image names are placeholders, so it won't run as is.

Infrastructure-as-code repository for a mixed Docker + Podman environment across:

- VPS host (proxy and shipping logs/metrics)
- Homelab Docker host (central observability stack)
- Homelab Podman host (LLM + agent stack)
- Maintenance runner stacks (manual lifecycle)

## At a Glance

```text
                       GitHub Actions
                             |
                  +----------+----------+
                  |                     |
            reusable actions      deploy-script tests
                  |                     |
            rsync + ssh           ci-deploy-scripts/tests
                  |
        +---------+----------------------------------------+
        |                  remote hosts                    |
        |                                                  |
  VPS Docker host                                Homelab hosts
  - vps/proxy-stack                              - Docker logging stack
  - vps/logging-stack                            - Podman llm-stack
        |                                                  |
   systemd restart                               systemd / systemd --user restart
```

## Repository Layout

```text
.
|-- .github/
|   `-- actions/                    # Reusable composite actions
|-- ci-deploy-scripts/              # Authorized host-side deploy entrypoints
|-- docs/
|   `-- workflows/                  # Deploy + test workflows (reference only, inactive)
|-- homelab-docker/
|   `-- logging-stack/              # Grafana, Prometheus, Loki, Vector, exporters
|-- homelab-podman/
|   |-- llm-stack/                  # Ollama, Open WebUI, SearxNG, OpenClaw, MCPO
|   `-- maintenance-stack/          # Podman GitHub runner (manual ops)
|-- maintenance-stack-docker/       # Docker GitHub runner + autoheal (manual ops)
|-- systemd-units-docker/           # System + user unit templates
`-- vps/
    |-- logging-stack/              # VPS metrics + log shipping
    `-- proxy-stack/                # Nginx + certbot reverse proxy
```

## Deployment Model

> [!NOTE]
> The workflows live in [docs/workflows](docs/workflows) so that GitHub Actions does not run them in this archive.
> The sections below describe how they behaved when they were active in `.github/workflows/`.

### Push-triggered workflows

- [deploy-vps.yml](docs/workflows/deploy-vps.yml)
  - Triggers on [vps/proxy-stack](vps/proxy-stack) and [vps/logging-stack](vps/logging-stack)
  - Detects changed paths and deploys only affected stack(s)
- [deploy-homelab-docker.yml](docs/workflows/deploy-homelab-docker.yml)
  - Triggers on [homelab-docker/logging-stack](homelab-docker/logging-stack)
- [deploy-homelab-podman.yml](docs/workflows/deploy-homelab-podman.yml)
  - Triggers on [homelab-podman/llm-stack](homelab-podman/llm-stack)
  - Can rebuild/push GHCR images from stack Dockerfiles

### Security & Test Gates

- [test-deploy-scripts.yml](docs/workflows/test-deploy-scripts.yml) runs deploy-script tests on PRs and pushes touching [ci-deploy-scripts](ci-deploy-scripts)
- [trivy-scan.yml](docs/workflows/trivy-scan.yml) runs automated Trivy scans (IaC misconfigurations, secret scanning, vulnerabilities) on PRs, main branch pushes, and weekly schedule.

### Runtime flow

```text
workflow job
  -> sync-rsync-path action
  -> run-authorized-ssh-script action
  -> /usr/local/sbin/ci-deploy-<stack>
  -> pull images
  -> restart service
  -> health check
  -> conservative cleanup (optional)
```

## Security Posture

- Automated vulnerability, secret, and IaC misconfiguration scanning via Trivy (`aquasecurity/trivy-action`).
- Deploy runners execute narrow, pre-authorized scripts instead of broad sudo commands.
- Secrets are streamed through stdin into host .env files at deploy time.
- Host defaults can be controlled via /etc/default/ci-deploy (root-owned).
- Cleanup routines are best-effort and intentionally avoid destructive volume/network pruning.

Detailed setup and hardening: [ci-deploy-scripts/README.md](ci-deploy-scripts/README.md)

## Manual Stacks

These are intentionally not auto-deployed from CI:

- [maintenance-stack-docker](maintenance-stack-docker)
- [homelab-podman/maintenance-stack](homelab-podman/maintenance-stack)

Reason: they include the self-hosted runners used by automation, so updates are performed manually to avoid self-interruption.

## Documentation Index

- [.github/README.md](.github/README.md)
- [ci-deploy-scripts/README.md](ci-deploy-scripts/README.md)
- [vps/proxy-stack/README.md](vps/proxy-stack/README.md)
- [vps/logging-stack/README.md](vps/logging-stack/README.md)
- [homelab-docker/logging-stack/README.md](homelab-docker/logging-stack/README.md)
- [homelab-podman/llm-stack/README.md](homelab-podman/llm-stack/README.md)
- [systemd-units-docker/README.md](systemd-units-docker/README.md)
- [maintenance-stack-docker/README.md](maintenance-stack-docker/README.md)
- [homelab-podman/maintenance-stack/README.md](homelab-podman/maintenance-stack/README.md)

## Notes

- Replace placeholder values and templates before production use.
- Keep secrets out of versioned files; prefer environment payloads and host-side rendering.

## License

The files in this repository are released under the [MIT License](LICENSE). The third-party software the stacks use keeps its own licenses.
