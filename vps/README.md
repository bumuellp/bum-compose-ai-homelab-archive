# VPS Stacks

This folder contains Docker stacks deployed to the VPS host.

## Layout

```text
vps/
|-- proxy-stack/    # Public reverse proxy + certbot
`-- logging-stack/  # Metrics exporters + log shipper (Vector)
```

## Deployment Mapping

- Workflow: [deploy-vps.yml](../docs/workflows/deploy-vps.yml)
- Authorized scripts:
  - [ci-deploy-vps-proxy](../ci-deploy-scripts/ci-deploy-vps-proxy)
  - [ci-deploy-vps-logging](../ci-deploy-scripts/ci-deploy-vps-logging)

## Runtime Flow

```text
push to vps/*
  -> workflow detects changed path
  -> sync stack to /var/tmp/ci-deploy/vps/<stack>
  -> run authorized deploy script via ssh
  -> script syncs into /opt/stacks/<stack>
  -> docker compose pull + systemd restart
```

## Stack Docs

- [proxy-stack/README.md](proxy-stack/README.md)
- [logging-stack/README.md](logging-stack/README.md)
