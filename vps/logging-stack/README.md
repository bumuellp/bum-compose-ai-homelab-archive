# VPS Logging Stack

VPS-side observability exporters and log forwarding.

## Services

| Service       | Purpose                            | Bindings                                            |
| ------------- | ---------------------------------- | --------------------------------------------------- |
| node-exporter | Host metrics export                | 10.99.0.1:9100                                     |
| cadvisor      | Container metrics export           | 10.99.0.1:8080                                     |
| vector        | Docker + Nginx log shipping        | internal health on 8686                             |
| crowdsec      | Security Engine (IPS / ban engine) | 127.0.0.1:8080 (LAPI), 10.99.0.1:6060 (Prometheus) |
| endlessh      | SSH Tarpit honeypot (Go)           | 22, 2222, 22222                                     |

## Data Flow

```text
host & container logs (auth.log, ufw, nginx, authelia, kong, endlessh)
  -> CrowdSec engine (LAPI)
  -> Host crowdsec-firewall-bouncer (drops malicious IPs via kernel ipset)
  -> Prometheus scrapes CrowdSec metrics (:6060) over WireGuard
  -> Vector ships container & Nginx logs to Loki on Homelab
```

## Important Files

- [docker-compose.yml](docker-compose.yml)
- [.rsync-ignore](.rsync-ignore)
- [crowdsec-firewall-bouncer.yaml.template](crowdsec-firewall-bouncer.yaml.template)
- [crowdsec/config/acquis.yaml](crowdsec/config/acquis.yaml)
- [crowdsec/config/parsers/s02-enrich/whitelists.yaml](crowdsec/config/parsers/s02-enrich/whitelists.yaml)
- [vector-vps.yaml](vector-vps.yaml)

## Deployment

- Workflow: [deploy-vps.yml](../../docs/workflows/deploy-vps.yml)
- Deploy script: [ci-deploy-vps-logging](../../ci-deploy-scripts/ci-deploy-vps-logging)

## Host Setup (Firewall Bouncer)

Before deploying the stack, install the CrowdSec firewall bouncer on the VPS host once:

```bash
# 1. Add CrowdSec official repository
curl -s https://install.crowdsec.net | sudo sh

# 2. Install firewall bouncer (iptables / ipset)
sudo apt-get update
sudo apt-get install -y crowdsec-firewall-bouncer-iptables ipset

# 3. Enable bouncer systemd service
sudo systemctl enable crowdsec-firewall-bouncer
```

The deploy script (`ci-deploy-vps-logging`) will automatically render `/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml` with the `CROWDSEC_BOUNCER_KEY_FIREWALL` secret and restart the service on every deploy.

## Local Commands

```bash
docker compose -f vps/logging-stack/docker-compose.yml config
docker compose -f vps/logging-stack/docker-compose.yml up -d
docker compose -f vps/logging-stack/docker-compose.yml ps
```
