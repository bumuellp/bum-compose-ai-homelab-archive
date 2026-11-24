# Homelab Podman LLM Stack

Rootless Podman compose stack for local LLM inference, web UI, search, tool orchestration, and agent execution.

## Services

| Service         | Role                                             | Port                  |
| --------------- | ------------------------------------------------ | --------------------- |
| ollama          | LLM inference engine (ROCm)                      | 11434                 |
| llama-proxy     | Model-swapping LLM proxy / llama-server (Vulkan) | 5002                  |
| comfyui         | Image/workflow UI                                | 8188                  |
| open-webui      | Main chat/web UI                                 | 3000 (container 8080) |
| docling         | Document processing API                          | 5001                  |
| searxng         | Metasearch service                               | 8000                  |
| openclaw        | Agent runtime service                            | 18789                 |
| mcpo            | MCP orchestration gateway                        | 9000                  |
| agent-framework | Multi-agent service                              | 8081                  |
| perplexica      | AI search (Vane slim)                            | 3010 (container 3000) |
| vibe-trading    | AI finance research & backtesting (HKUDS)        | 8899                  |

## Service Hierarchy

```text
open-webui
  -> llama-proxy (or ollama)
  -> docling
  -> searxng
  -> mcpo

agent-framework
  -> llama-proxy (or ollama)
  -> podman socket (mounted as docker.sock)
  -> shared workspace

perplexica
  -> searxng

vibe-trading
  -> llama-proxy (or ollama)
```

## Security and Config Notes

- Secret values are injected via deploy env payload into .env.
- During deploy, templates are rendered from .env placeholders in:
  - searxng/settings.yml
  - mcpo/config.json
  - openclaw_data/openclaw.json
- Private GHCR images are pulled by deploy script using PAT auth.

## Deployment

- Workflow: [deploy-homelab-podman.yml](../../docs/workflows/deploy-homelab-podman.yml)
- Host-installed deploy script: [ci-deploy-homelab-llm](../../ci-deploy-scripts/ci-deploy-homelab-llm) at `~/.local/bin/ci-deploy-homelab-llm`
- Host-installed agent update script: [ci-deploy-homelab-llm-agent-update](../../ci-deploy-scripts/ci-deploy-homelab-llm-agent-update) at `~/.local/bin/ci-deploy-homelab-llm-agent-update`
- Host user service restarted: llm-compose.service

## Important Files

- [compose.yml](compose.yml)
- [llama-server/README.md](llama-server/README.md)
- [openclaw.dockerfile](openclaw.dockerfile)
- [mcpo.dockerfile](mcpo.dockerfile)
- [vibe-trading.dockerfile](vibe-trading.dockerfile)
- [searxng/settings.yml](searxng/settings.yml)
- [mcpo/config.json](mcpo/config.json)
- [openclaw_data/openclaw.json](openclaw_data/openclaw.json)
- [.rsync-ignore](.rsync-ignore)

## Local Commands

```bash
podman compose -f homelab-podman/llm-stack/compose.yml config
podman compose -f homelab-podman/llm-stack/compose.yml up -d
podman compose -f homelab-podman/llm-stack/compose.yml ps
```

## MCPO Cache Strategy

MCPO installs Python packages and MCP servers on startup. To speed up subsequent deploys, the following directories are cached via persistent volumes:

- `${LLM_STACK_DATA_ROOT}/mcpo/.cache/` → `/root/.cache` (pip/uv package cache)
- `${LLM_STACK_DATA_ROOT}/mcpo/.local/` → `/root/.local` (installed tools and MCPs)

### Benefits

- **First run**: Full installation (~45s startup time)
- **Subsequent runs**: Skip installation, use cached packages (~10-15s startup time)
- **Bandwidth**: Reduced pull of package indices and downloads

### Tradeoffs & Invalidation

⚠️ **Cached packages are not automatically updated.** If an MCP or dependency has a security update, the cached version will not pick it up.

**Cache invalidation strategy:**

- Clear cache **weekly** or on security advisories: `rm -rf ~/.local/share/llm-stack/mcpo/.cache ~/.local/share/llm-stack/mcpo/.local`
- **Full rebuild** forces fresh package install: `podman compose down mcpo && podman image rm ghcr.io/<your-ghcr-user>/mcpo:latest && podman compose up -d mcpo`
- **CI/deploy runs** should always pull fresh images (they rebuild from scratch)

### Healthcheck Timeout

The MCPO healthcheck has a **90-second grace period** (`start_period: 90s`) to account for MCP initialization. If you increase the number of MCPs in `config.json`, you may need to extend this further.

Check actual startup time in logs:

```bash
podman logs mcpo | grep "Application startup complete"
```
