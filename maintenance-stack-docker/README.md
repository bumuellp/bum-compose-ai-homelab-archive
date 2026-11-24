# Docker Maintenance Stack (Manual)

Shared maintenance stack for Docker-based hosts (VPS and homelab Docker).

This stack is intentionally managed manually because it includes CI runner infrastructure.

## Components

- github-runner-docker (myoung34/github-runner)
- autoheal (willfarrell/autoheal)

## Why Manual

Updating the runner stack from CI can break the same runner currently executing workflows. Manual rollout avoids self-interruption.

## Manual Update Flow

```text
pull/sync updated files
  -> docker compose pull
  -> docker compose up -d --remove-orphans
  -> (optional) restart systemd wrapper service
  -> verify containers/logs
```

## Procedure (Run on Each Docker Host)

1. Update files on host (git pull or rsync).
2. Go to stack directory (example: /opt/stacks/maintenance-stack).
3. Recreate containers:

```bash
docker compose pull
docker compose up -d --remove-orphans
```

4. If wrapped by systemd, restart and verify:

```bash
sudo systemctl daemon-reload
sudo systemctl restart <maintenance-service-name>
sudo systemctl status <maintenance-service-name>
```

5. Verify runtime:

```bash
docker compose ps
docker logs github-runner-docker --tail 100
docker logs autoheal --tail 100
```

## Required Host Files

- .env (runner configuration such as REPO_URL, RUNNER_NAME_PREFIX, RUNNER_TOKEN, RUNNER_LABELS)
- runner_id_ed25519 in stack directory (mounted as /runner_ssh_key)

Apply changes independently on VPS Docker and homelab Docker.
