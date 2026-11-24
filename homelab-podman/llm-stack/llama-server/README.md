## Overview

This folder contains helper scripts and reference configurations for downloading GGUF models and generating ready-to-paste entries for `llama-swap` (`models.yaml`).

- `init-venv.sh` creates/reuses a persistent Python virtual environment.
- `fetch_model.py` downloads GGUF files, inspects metadata headers, and prints optimized `models.yaml` configuration blocks.
- `models.example.yml` provides reference configurations for dense, MoE, MTP, and embedding models.

---

## Quick start

```bash
# 1) Prepare (or reuse) the persistent venv
./init-venv.sh

# 2) Use the venv Python to fetch a model and generate YAML snippet
~/.local/share/llm-stack/llama-server/venv/bin/python \
  fetch_model.py \
  unsloth/Qwen3.8-27B-GGUF \
  qwen3.8-27b-q4_k_m.gguf \
  --dest ~/.local/share/llm-stack/llamacpp
```

---

## Multi-Token Prediction (MTP) & Speculative Decoding

MTP allows the engine to predict multiple tokens ahead per forward pass, providing a **1.5x–2.2x inference speedup**.

### 1. Separate MTP Draft File (e.g. `MTP/Qwen3.8-27B-MTP-bf16.gguf`)

When MTP draft heads are provided as a separate GGUF file (common in Unsloth repositories), pass the main model via `-m` and the MTP draft via `-md`:

```yaml
models:
  qwen3.8-27b:
    ttl: 3600
    cmd: >
      llama-server
      -m /models/qwen3.8-27b-q4_k_m.gguf
      -md /models/Qwen3.8-27B-MTP-bf16.gguf
      -c 32768
      -ngl 99
      -ngld 99
      --spec-type draft-mtp
      --spec-draft-n-max 3
      --port ${PORT}
      --flash-attn on
```

- `-md`: Path to the MTP draft GGUF file.
- `-ngld 99`: Offloads the draft model to the GPU alongside the base model.
- `--spec-type draft-mtp`: Enables MTP speculative decoding.
- `--spec-draft-n-max 3`: Number of draft tokens to predict ahead (typically 2 to 4).

### 2. Integrated / Baked MTP Models

If the main GGUF file already includes the MTP draft heads, omit `-md`:

```yaml
models:
  qwen3.8-27b:
    ttl: 3600
    cmd: >
      llama-server
      -m /models/qwen3.8-27b-mtp-q4_k_m.gguf
      -c 32768
      -ngl 99
      --spec-type draft-mtp
      --spec-draft-n-max 3
      --port ${PORT}
      --flash-attn on
```

### 3. What if no `bf16` MTP version is available?

- **Quantized MTP files (`Q8_0`, `Q4_K_M`, `f16`) work great**: Speculative draft models only propose token candidates—the base model verifies correctness. Quantized MTP files use less memory bandwidth and are often **faster** than `bf16` with zero loss in output accuracy.
- **Small sibling model draft**: If no MTP file exists, use a tiny model of the same family as a draft:
  ```yaml
  cmd: >
    llama-server
    -m /models/qwen2.5-32b-instruct-q4_k_m.gguf
    -md /models/qwen2.5-0.5b-instruct-q4_k_m.gguf
    --spec-type draft-simple
    --spec-draft-n-max 4
    -ngl 99
    -ngld 99
    --port ${PORT}
  ```
- **Prompt Lookup Decoding**: Uses repetitive prompt context (ideal for code generation):
  ```yaml
  cmd: >
    llama-server
    -m /models/qwen3.8-27b-q4_k_m.gguf
    --spec-type lookup
    -ngl 99
    --port ${PORT}
  ```

---

## Multi-File (Split) GGUFs

`llama.cpp` natively supports multi-part split GGUF files (e.g. `model-00001-of-00004.gguf`, `00002-of-00004.gguf`, etc.):

1. Download all parts into the model directory (`~/.local/share/llm-stack/llamacpp/`).
2. In `models.yaml`, **only specify the first chunk (`...-00001-of-0000X.gguf`)**:

```yaml
models:
  qwen-large:
    ttl: 3600
    cmd: >
      llama-server
      -m /models/Qwen3.8-27B-Q4_K_M-00001-of-00004.gguf
      -c 32768
      -ngl 99
      --port ${PORT}
      --flash-attn on
```

`llama-server` automatically detects the chunk headers and loads all remaining parts in memory. No manual merging is required.

---

## Mixture of Experts (MoE) on Shared Memory / APUs

On systems with shared memory (e.g. AMD APUs with unified system RAM), combine `-ngl 99` with `--cpu-moe`:

```yaml
models:
  mixtral-moe:
    ttl: 3600
    cmd: >
      llama-server
      -m /models/mixtral-8x7b-instruct-q4_k_m.gguf
      -c 32768
      -ngl 99
      --cpu-moe  # Offloads sparse expert weights to CPU RAM while keeping attention on GPU
      --port ${PORT}
      --flash-attn on
```

- **`-ngl 99`**: Offloads compute-bound Attention ($Q, K, V, O$) and layer norms to GPU compute shaders (Vulkan/ROCm).
- **`--cpu-moe`**: Routes memory-bound sparse expert tensors to CPU system RAM where CPU vector units pull active experts directly.
- **`--n-cpu-moe <N>`**: Offloads experts for only the first `N` layers to CPU RAM (hybrid split).

---

## Routing Multiple Engines Behind `llama-swap`

`llama-swap` is backend-agnostic and acts as a single OpenAI-compatible gateway (`http://llama-proxy:5002/v1`):

```yaml
models:
  # 1. Native GGUF via llama-server
  qwen-coder:
    cmd: llama-server -m /models/qwen2.5-coder.gguf -c 32768 -ngl 99 --port ${PORT}

  # 2. Existing Ollama service
  ollama-model:
    proxy: http://ollama:11434

  # 3. KTransformers on-demand container (for giant 671B MoE models, unloads after idle)
  deepseek-r1:
    ttl: 1800
    cmd: >
      docker run --rm --name kt-deepseek-r1
      --device /dev/kfd --device /dev/dri
      -v $HOME/.local/share/llm-stack/llamacpp:/models:Z
      -p ${PORT}:${PORT}
      ghcr.io/<your-ghcr-user>/ktransformers:latest
      --model_path /models/deepseek-r1
      --gguf_path /models/deepseek-r1
      --optimize_rule_path /app/ktransformers/ktransformers/optimize/optimize_rules/DeepSeek-V3-Chat-serve.yaml
      --cpu_infer 16
      --port ${PORT}
      --host 0.0.0.0

matrix:
  vars:
    coder: qwen-coder
    reasoner: deepseek-r1
```

---

## Helpful options

`fetch_model.py` supports:

- `--model-key`: override autogenerated key used in `models:`
- `--ttl`: set idle model TTL in seconds (default: `3600`)
- `--dest`: choose host download directory (default:
  `~/.local/share/llm-stack/llamacpp`)
