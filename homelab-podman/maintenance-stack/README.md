# Podman Maintenance Stack (Manual)

Homelab-only maintenance stack for the rootless Podman runner.

This stack is intentionally excluded from CI auto-deploy because it hosts runner infrastructure.

## Component

- github-runner-podman (myoung34/github-runner)

## Why Manual

If CI updates the runner that is currently executing jobs, deployment can self-interrupt. Manual updates avoid that failure mode.

## Manual Update Flow

```text
update files on host
  -> podman compose pull
  -> podman compose up -d --remove-orphans
  -> (optional) restart systemctl --user service
  -> verify runner logs
```

## Procedure (Homelab Podman Host)

1. Update stack files (git pull or rsync).
2. Go to stack directory (example: ~/.config/containers/maintenance-stack).
3. Recreate containers:

```bash
podman compose pull
podman compose up -d --remove-orphans
```

4. If wrapped by a user unit:

```bash
systemctl --user daemon-reload
systemctl --user restart <maintenance-service-name>
systemctl --user status <maintenance-service-name>
```

5. Verify:

```bash
podman compose ps
podman logs github-runner-podman --tail 100
```

## Required Host Files

- .env with REPO_URL, RUNNER_NAME_PREFIX, RUNNER_TOKEN, RUNNER_LABELS
- runner_id_ed25519 in stack directory (mounted as /runner_ssh_key)
- rootless Podman socket at /run/user/1000/podman/podman.sock

## Example .env

```bash
REPO_URL=https://github.com/your-org/your-repo
RUNNER_NAME_PREFIX=homelab-podman
RUNNER_TOKEN=ghp_or_github_pat_token_here
RUNNER_LABELS=homelab-podman
```

## Troubleshooting Runner Registration

Symptom: runner logs show 404 on /actions/runner-registration.

Checklist:

1. Validate config resolution:

```bash
podman compose config
```

2. Recreate after .env edits:

```bash
podman compose down
podman compose up -d
```

3. Re-check logs:

```bash
podman logs github-runner-podman --tail 200
```

4. Confirm token and repository alignment:
   REPO_URL must match https://github.com/<owner>/<repo> and token must have admin-level repo access.
