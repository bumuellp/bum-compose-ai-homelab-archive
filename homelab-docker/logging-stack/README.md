# Homelab Docker Logging Stack

Central observability stack running on the homelab Docker host.

## Services

| Service       | Role                    | Default Port |
| ------------- | ----------------------- | ------------ |
| grafana       | Dashboards/UI           | 4000         |
| prometheus    | Metrics TSDB            | 9090         |
| loki          | Log store               | 3100         |
| vector        | Log collector/forwarder | 8686 health  |
| node-exporter | Host metrics            | 9100         |
| cadvisor      | Container metrics       | 8080         |

## Architecture

```text
VPS exporters/logs --------+
                           |
homelab host metrics/logs -+--> Prometheus + Loki --> Grafana
                           |
                    Vector ingestion/routing
```

## Important Files

- [docker-compose.yml](docker-compose.yml)
- [prometheus.yml](prometheus.yml)
- [loki-config.yaml](loki-config.yaml)
- [vector-home.yaml](vector-home.yaml)
- [amdgpu_metrics.sh](amdgpu_metrics.sh)
- [crontab.txt](crontab.txt) (manual template for host cron)

## Deployment

- Workflow: [deploy-homelab-docker.yml](../../docs/workflows/deploy-homelab-docker.yml)
- Deploy script: [ci-deploy-homelab-logging](../../ci-deploy-scripts/ci-deploy-homelab-logging)
- Host service restarted: homelab-logging.service

## Local Commands

```bash
docker compose -f homelab-docker/logging-stack/docker-compose.yml config
docker compose -f homelab-docker/logging-stack/docker-compose.yml up -d
docker compose -f homelab-docker/logging-stack/docker-compose.yml ps
```

## Cron Job Management (amdgpu_metrics.sh)

The file [crontab.txt](crontab.txt) is a template for the host cron entry that runs:

```cron
* * * * * /opt/stacks/logging-stack/amdgpu_metrics.sh
```

This repository does not auto-apply crontab changes during CI deploy. Apply changes manually on the host as root.

Recommended update flow:

```bash
sudo crontab -e
# paste/update the entry from crontab.txt
sudo crontab -l
```

Why manual: auto-installing root cron from a CI deploy script increases blast radius if repo or workflow execution is compromised (an attacker could persist arbitrary root-scheduled commands). Keeping cron installation as a manual, privileged host operation is safer for this stack.
