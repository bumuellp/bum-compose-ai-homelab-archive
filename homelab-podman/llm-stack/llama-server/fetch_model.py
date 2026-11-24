#!/usr/bin/env python3
# type: ignore
import argparse
import os
import re
from huggingface_hub import hf_hub_download


def to_model_key(filename_stem: str) -> str:
    # Clean split suffixes like -00001-of-00002 or .part1
    cleaned = re.sub(r"-\d{5}-of-\d{5}$", "", filename_stem, flags=re.IGNORECASE)
    cleaned = re.sub(r"\.part\d+$", "", cleaned, flags=re.IGNORECASE)
    key = cleaned.lower().replace("_", "-")
    key = re.sub(r"[^a-z0-9-]", "-", key)
    key = re.sub(r"-+", "-", key).strip("-")
    return key or "model"


def read_architecture(reader) -> str:
    if "general.architecture" not in reader.fields:
        return "unknown"
    try:
        part = reader.fields["general.architecture"].parts[-1]
        if hasattr(part, "tobytes"):
            return part.tobytes().decode("utf-8")
        return bytes(part).decode("utf-8")
    except Exception:
        return "unknown"


def read_ctx_size(reader, arch: str) -> tuple[int, str]:
    ctx_key = f"{arch}.context_length"
    fallback_key = "fallback(default)"

    if ctx_key in reader.fields:
        try:
            val = reader.fields[ctx_key].parts[-1]
            if isinstance(val, (list, tuple)) or hasattr(val, "__getitem__"):
                return int(val[0]), ctx_key
            return int(val), ctx_key
        except Exception:
            pass

    return 32768, fallback_key


def inspect_gguf(file_path: str):
    """
    Safely inspect GGUF metadata headers with graceful fallback to heuristic analysis.
    """
    try:
        from gguf import GGUFReader
        reader = GGUFReader(file_path)
        arch = read_architecture(reader)
        ctx_size, ctx_key = read_ctx_size(reader, arch)

        is_moe = (
            "moe" in arch.lower()
            or "mixtral" in arch.lower()
            or f"{arch}.expert_count" in reader.fields
            or any("expert_count" in k for k in reader.fields)
        )
        supports_mtp = arch.lower() in ["gemma2", "gemma", "qwen2", "qwen", "qwen3"]
        return arch, ctx_size, ctx_key, is_moe, supports_mtp
    except Exception as e:
        # Graceful heuristic fallback if header parsing fails (e.g. chunk 2 of split files or numpy/memmap mismatch)
        fn_lower = os.path.basename(file_path).lower()
        is_moe = "moe" in fn_lower or "mixtral" in fn_lower or "deepseek" in fn_lower
        supports_mtp = "qwen" in fn_lower or "gemma" in fn_lower or "mtp" in fn_lower

        ctx_size = 32768
        if "qwen3" in fn_lower or "gemma-4" in fn_lower or "262k" in fn_lower:
            ctx_size = 65536

        return "heuristic", ctx_size, f"heuristic({e.__class__.__name__})", is_moe, supports_mtp


def main():
    host_models_dir = os.path.expanduser("~/.local/share/llm-stack/llamacpp")
    os.makedirs(host_models_dir, exist_ok=True)
    parser = argparse.ArgumentParser(description="Fetch GGUF model and generate models.yaml snippet.")
    parser.add_argument("repo", help="Hugging Face repo ID (e.g., unsloth/Qwen3.8-27B-GGUF)")
    parser.add_argument("filename", help="Exact filename (e.g., BF16/Qwen3.8-27B-BF16-00001-of-00002.gguf)")
    parser.add_argument("--dest", default=host_models_dir, help="Destination folder (e.g., your podman volume)")
    parser.add_argument("--model-key", default="", help="Optional models.yaml key (default: derived from filename)")
    parser.add_argument("--ttl", type=int, default=3600, help="Model idle TTL seconds in llama-swap")

    args = parser.parse_args()

    # Enable Rust-based high-speed transfers
    os.environ["HF_HUB_ENABLE_HF_TRANSFER"] = "1"

    dest_dir = os.path.abspath(os.path.expanduser(args.dest))
    os.makedirs(dest_dir, exist_ok=True)

    print(f"[*] Fetching {args.filename} from {args.repo}...")
    try:
        file_path = hf_hub_download(
            repo_id=args.repo,
            filename=args.filename,
            local_dir=dest_dir,
        )
        print(f"[+] Download complete: {file_path}")

        # Determine relative container path inside /models
        rel_path = os.path.relpath(file_path, dest_dir)
        container_model_path = f"/models/{rel_path}".replace("\\", "/")

        # Check if this is part of a split GGUF (e.g., ...-00002-of-00002.gguf)
        split_match = re.search(r"^(.*?)-(\d{5})-of-(\d{5})\.gguf$", rel_path, re.IGNORECASE)
        inspection_file = file_path
        companion_mtp_hint = None

        if split_match:
            base_part = split_match.group(1)
            chunk_num = int(split_match.group(2))
            total_chunks = int(split_match.group(3))

            # Point primary -m command to part 1
            part1_rel = f"{base_part}-00001-of-{split_match.group(3)}.gguf"
            container_model_path = f"/models/{part1_rel}".replace("\\", "/")
            part1_abs = os.path.join(dest_dir, part1_rel)

            if os.path.exists(part1_abs):
                inspection_file = part1_abs
            elif chunk_num != 1:
                print(f"[*] Note: Downloaded chunk {chunk_num}/{total_chunks}.")
                print(f"    Make sure chunk 1 is also downloaded: {part1_rel}")

        # Read metadata or inspect headers
        print("[*] Inspecting GGUF binary headers for parameters...")
        arch, ctx_size, ctx_key, is_moe, supports_mtp = inspect_gguf(inspection_file)

        # Derive clean model key
        stem = os.path.splitext(os.path.basename(file_path))[0]
        model_key = args.model_key.strip() or to_model_key(stem)

        print("\n" + "=" * 55)
        print("SUGGESTED MODELS.YAML BLOCK")
        print("=" * 55)
        print("Paste this block under 'models:' in your models.yaml\n")
        print(f"  {model_key}:")
        print(f"    ttl: {args.ttl}")
        print("    cmd: >")
        print("      llama-server")
        print(f"      -m {container_model_path}")
        print(f"      -c {ctx_size}  # from {ctx_key}")
        print("      -ngl 99")

        if is_moe:
            print("      --cpu-moe  # MoE detected: offloads expert tensors to CPU system RAM while keeping attention on GPU (-ngl 99)")

        if supports_mtp:
            print("      --spec-type draft-mtp")
            print("      --spec-draft-n-max 3")
            print("      # If using a separate MTP draft file, add:")
            print(f"      # -md /models/MTP/{model_key}-MTP.gguf")

        print("      --port ${PORT}")
        print("      --flash-attn on")

        print("\nOptional matrix aliases")
        print(f"  vars:\n    {model_key}: {model_key}")
        print("=" * 55 + "\n")

    except Exception as e:
        print(f"[!] Error: {e}")


if __name__ == "__main__":
    main()
