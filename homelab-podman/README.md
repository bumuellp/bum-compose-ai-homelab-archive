# Homelab Podman Stacks

Rootless Podman stacks for homelab workloads.

## Layout

```text
homelab-podman/
|-- llm-stack/          # LLM + agent services (auto-deployed)
`-- maintenance-stack/  # Podman GitHub runner (manual)
```

## Deployment Split

- Auto deploy: [llm-stack](llm-stack)
  - Workflow: [deploy-homelab-podman.yml](../docs/workflows/deploy-homelab-podman.yml)
- Manual only: [maintenance-stack](maintenance-stack)

## Runtime Context

Stacks are expected under ~/.config/containers on the host.
