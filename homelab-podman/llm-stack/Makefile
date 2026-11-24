.PHONY: help ollama-install-llama3.2 ollama-install-llama3-70b openclaw-recreate openclaw-logs openclaw-status openclaw-onboarding openclaw-list-pending openclaw-approve-pending free-ghost-memory

LLM_STACK_DATA_ROOT ?= /home/homelab/.local/share/llm-stack

help:
	@echo "Known commands:"
	@cat Makefile

ollama-install-llama3.2:
	podman compose exec -it ollama ollama run llama3.2

ollama-install-llama3-70b:
	podman compose exec -it ollama ollama run llama3:70b

openclaw-recreate:
	podman compose up -d --force-recreate openclaw

openclaw-logs:
	podman compose logs -f openclaw

openclaw-status:
	podman compose stats openclaw

openclaw-onboarding:
	podman compose exec -it openclaw node dist/index.js onboard

openclaw-list-pending:
	cat $(LLM_STACK_DATA_ROOT)/openclaw/data/devices/pending.json

openclaw-approve-pending:
	podman compose exec -it openclaw node dist/index.js devices approve $(REQUEST_ID)

free-ghost-memory:
	sync; echo 3 | sudo tee /proc/sys/vm/drop_caches
