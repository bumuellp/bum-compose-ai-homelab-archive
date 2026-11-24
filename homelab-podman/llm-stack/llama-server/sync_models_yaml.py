#!/usr/bin/env python3
"""
Synchronizes master models.yaml with physically downloaded GGUFs on the host.
Discards missing GGUFs with warnings, validates MTP drafts with graceful fallback,
and outputs a sanitized, active models.yaml for llama-swap.
"""
import argparse
import os
import re
import sys
import yaml


def extract_model_path(cmd_str: str) -> tuple[str | None, str | None]:
    """
    Extracts primary model path (-m) and optional MTP draft path (-md) from cmd string.
    """
    m_match = re.search(r"-m\s+([^\s]+)", cmd_str)
    model_path = m_match.group(1) if m_match else None

    # Check for docker run --model_path or --gguf_path
    if not model_path:
        kt_match = re.search(r"--(?:model_path|gguf_path)\s+([^\s]+)", cmd_str)
        if kt_match:
            model_path = kt_match.group(1)

    md_match = re.search(r"-md\s+([^\s]+)", cmd_str)
    mtp_path = md_match.group(1) if md_match else None

    return model_path, mtp_path


def resolve_local_path(container_path: str, models_dir: str) -> str:
    """
    Maps container /models/path/to/file to host local path.
    """
    clean_path = container_path.strip()
    if clean_path.startswith("/models/"):
        rel_path = clean_path[len("/models/"):]
    elif clean_path.startswith("/models"):
        rel_path = clean_path[len("/models"):]
    else:
        rel_path = clean_path.lstrip("/")

    return os.path.join(models_dir, rel_path)


def strip_mtp_draft(cmd_str: str, draft_container_path: str) -> str:
    """
    Strips missing -md flag and -ngld from command string for graceful fallback.
    """
    cleaned = re.sub(rf"-md\s+{re.escape(draft_container_path)}", "", cmd_str)
    cleaned = re.sub(r"-ngld\s+\d+", "", cleaned)
    cleaned = re.sub(r"--spec-type\s+draft-mtp", "", cleaned)
    cleaned = re.sub(r"--spec-draft-n-max\s+\d+", "", cleaned)
    # Clean up excess spaces/newlines
    return " ".join(cleaned.split())


def sync_models(source_path: str, models_dir: str, dest_path: str | None = None) -> tuple[dict, list[str], list[str]]:
    """
    Core sync logic: returns (active_config, active_summary, warnings).
    """
    if not os.path.exists(source_path):
        raise FileNotFoundError(f"Source configuration not found: {source_path}")

    with open(source_path, "r", encoding="utf-8") as f:
        master_cfg = yaml.safe_load(f) or {}

    raw_models = master_cfg.get("models", {})
    active_models = {}
    active_summary = []
    warnings = []

    for model_id, model_cfg in raw_models.items():
        if not isinstance(model_cfg, dict):
            continue

        # Proxy models (e.g. proxy: http://ollama:11434) are always active
        if "proxy" in model_cfg:
            active_models[model_id] = model_cfg
            active_summary.append(f"[✓] Active (Proxy): {model_id} -> {model_cfg['proxy']}")
            continue

        cmd = model_cfg.get("cmd", "")
        model_path, mtp_path = extract_model_path(cmd)

        if not model_path:
            warnings.append(f"[!] Warning: Model '{model_id}' has no detectable model path; skipping.")
            continue

        local_model_path = resolve_local_path(model_path, models_dir)

        # Check if primary model file/directory exists
        if not os.path.exists(local_model_path):
            warnings.append(f"[!] Inactive (GGUF missing): '{model_id}' (file not found: {local_model_path})")
            continue

        # Validate MTP companion draft file if specified
        active_cmd = cmd
        mtp_status = ""

        if mtp_path:
            local_mtp_path = resolve_local_path(mtp_path, models_dir)
            if os.path.exists(local_mtp_path):
                mtp_status = f" (with MTP draft: {os.path.basename(mtp_path)})"
            else:
                warnings.append(
                    f"[!] Notice: Model '{model_id}' MTP draft missing on disk ({local_mtp_path}). "
                    f"Falling back to standard execution."
                )
                active_cmd = strip_mtp_draft(cmd, mtp_path)

        # Clone and update model configuration
        model_entry = dict(model_cfg)
        model_entry["cmd"] = " ".join(active_cmd.split())
        active_models[model_id] = model_entry
        active_summary.append(f"[✓] Active: {model_id}{mtp_status}")

    # Process and filter matrix section
    matrix = master_cfg.get("matrix", {})
    active_matrix = {}

    if isinstance(matrix, dict):
        raw_vars = matrix.get("vars", {})
        active_vars = {}
        if isinstance(raw_vars, dict):
            for var_name, target_model in raw_vars.items():
                if target_model in active_models:
                    active_vars[var_name] = target_model
                else:
                    warnings.append(f"[!] Matrix: Removed alias '{var_name}: {target_model}' (target model inactive)")

        raw_sets = matrix.get("sets", {})
        active_sets = {}
        if isinstance(raw_sets, dict):
            for set_name, rule_expr in raw_sets.items():
                # Check if all referenced variables in rule exist in active_vars
                tokens = re.findall(r"[a-zA-Z0-9_-]+", rule_expr)
                if all(t in active_vars or t in ["&", "|", "!"] for t in tokens):
                    active_sets[set_name] = rule_expr
                else:
                    warnings.append(f"[!] Matrix: Disabled set '{set_name}' (references inactive models)")

        if active_vars:
            active_matrix["vars"] = active_vars
        if active_sets:
            active_matrix["sets"] = active_sets

    rendered_cfg = {"models": active_models}
    if active_matrix:
        rendered_cfg["matrix"] = active_matrix

    if dest_path:
        os.makedirs(os.path.dirname(os.path.abspath(dest_path)), exist_ok=True)
        with open(dest_path, "w", encoding="utf-8") as f:
            yaml.dump(rendered_cfg, f, default_flow_style=False, sort_keys=False)

    return rendered_cfg, active_summary, warnings


def main():
    default_models_dir = os.path.expanduser("~/.local/share/llm-stack/llamacpp")
    parser = argparse.ArgumentParser(description="Synchronize master models.yaml with host GGUF storage.")
    parser.add_argument("--source", default=os.path.join(os.path.dirname(__file__), "models.yaml"),
                        help="Path to master models.yaml registry")
    parser.add_argument("--models-dir", default=default_models_dir,
                        help="Host directory containing downloaded GGUF models")
    parser.add_argument("--dest", default=os.path.join(default_models_dir, "models.yaml"),
                        help="Output destination path for rendered active models.yaml")

    args = parser.parse_args()

    print("=" * 60)
    print("LLM Model Registry Synchronization")
    print(f"Master Config: {args.source}")
    print(f"GGUF Storage:  {args.models_dir}")
    print(f"Active Output: {args.dest}")
    print("=" * 60)

    try:
        active_cfg, summary, warnings = sync_models(
            source_path=args.source,
            models_dir=args.models_dir,
            dest_path=args.dest
        )

        for item in summary:
            print(f"  {item}")

        if warnings:
            print("\nWarnings / Inactive Models:")
            for w in warnings:
                print(f"  {w}")

        print("\n" + "-" * 60)
        print(f"[+] Rendered active models.yaml with {len(active_cfg.get('models', {}))} models.")
        print("-" * 60)

    except Exception as e:
        print(f"[!] Synchronization Error: {e}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
