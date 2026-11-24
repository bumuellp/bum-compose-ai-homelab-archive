# Systemd Unit Templates (Docker + Podman)

Service unit files used by deployment scripts to restart stacks.

## Unit Map

```text
Docker system scope (/etc/systemd/system)
  - homelab-logging.service  -> /opt/stacks/logging-stack
  - vps-proxy.service        -> /opt/stacks/proxy-stack
  - vps-proxy-ufw-docker-rules.service -> boot-time ufw-docker rules for nginx_proxy
  - vps-logging.service      -> /opt/stacks/logging-stack

Podman user scope (~/.config/systemd/user)
  - llm-compose.service      -> ~/.config/containers/llm-stack
```

## Why This Folder Exists

These files are versioned centrally and deployed to hosts automatically by the Host Foundations workflow (`deploy-host-foundations.yml`) when changes to `systemd-units-docker/**` or `ci-deploy-scripts/**` occur, avoiding drift between repo definitions and host runtime state.

## Automated vs Manual Installation

Unit files are automatically synchronized and reloaded (`systemctl daemon-reload`) by CI. The manual instructions below serve as bootstrap reference.

1. Copy the desired service file to /etc/systemd/system.

```bash
sudo cp systemd-units-docker/vps-proxy.service /etc/systemd/system/
sudo cp systemd-units-docker/vps-proxy-ufw-docker-rules.service /etc/systemd/system/
```

2. Reload units and enable service.

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now vps-proxy-ufw-docker-rules.service
sudo systemctl enable --now vps-proxy.service
```

3. Verify service and compose state.

```bash
sudo systemctl status vps-proxy.service
docker compose -f /opt/stacks/proxy-stack/docker-compose.yml ps
```

## Install: Podman User Services

1. Copy user unit.

```bash
mkdir -p ~/.config/systemd/user
cp systemd-units-docker/llm-compose.service ~/.config/systemd/user/
```

2. Enable lingering (one-time, as root).

```bash
sudo loginctl enable-linger <username>
```

3. Reload and start.

```bash
systemctl --user daemon-reload
systemctl --user enable --now llm-compose.service
systemctl --user status llm-compose.service
podman compose -f ~/.config/containers/llm-stack/compose.yml ps
```

## Troubleshooting

Error code=exited, status=203/EXEC:

- Unit likely references the wrong Podman compose binary path.
- Recopy [llm-compose.service](llm-compose.service) and reload:

```bash
systemctl --user daemon-reload
systemctl --user restart llm-compose.service
```

## Migration Checklist

When replacing old unit names or paths:

1. Stop, disable, and mask old unit.
2. Install/enable new unit.
3. Bring down old compose resources with --remove-orphans.

Docker:

```bash
sudo systemctl stop <old-unit-name>
sudo systemctl disable <old-unit-name>
sudo systemctl mask <old-unit-name>
docker compose -f <old-compose-path> down --remove-orphans
```

Podman user:

```bash
systemctl --user stop <old-unit-name>
systemctl --user disable <old-unit-name>
systemctl --user mask <old-unit-name>
podman compose -f <old-compose-path> down --remove-orphans
```

Avoid -v during migration if persistent volumes should be retained.
