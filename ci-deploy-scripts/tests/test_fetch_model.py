#!/usr/bin/env python3
"""
Unit and integration tests for fetch_model.py
Covers standard, crude, and special edge cases.
"""
import io
import os
import sys
import unittest
from unittest.mock import patch, MagicMock

# Import the module under test
LLAMA_SERVER_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../homelab-podman/llm-stack/llama-server"))
sys.path.insert(0, LLAMA_SERVER_DIR)

import fetch_model


class TestModelKeySanitization(unittest.TestCase):
    """Tests for to_model_key sanitization function"""

    def test_standard_filename(self):
        self.assertEqual(fetch_model.to_model_key("gemma-4-31b-it-bf16"), "gemma-4-31b-it-bf16")
        self.assertEqual(fetch_model.to_model_key("qwen2.5-coder-32b-instruct"), "qwen2-5-coder-32b-instruct")

    def test_crude_and_messy_names(self):
        # Multiple underscores, uppercase, special symbols
        self.assertEqual(fetch_model.to_model_key("QWEN__3.8___27B!!$$INSTRUCT"), "qwen-3-8-27b-instruct")
        # Leading and trailing hyphens/underscores
        self.assertEqual(fetch_model.to_model_key("___model_name___"), "model-name")
        # Empty or symbol-only string falls back to 'model'
        self.assertEqual(fetch_model.to_model_key("$$$###"), "model")
        self.assertEqual(fetch_model.to_model_key(""), "model")

    def test_split_file_suffix_stripping(self):
        # Suffix like -00001-of-00002 should be cleanly stripped from the model key
        self.assertEqual(
            fetch_model.to_model_key("Qwen3.8-27B-BF16-00001-of-00002"),
            "qwen3-8-27b-bf16"
        )
        self.assertEqual(
            fetch_model.to_model_key("Qwen3.8-27B-BF16-00002-of-00002"),
            "qwen3-8-27b-bf16"
        )
        self.assertEqual(
            fetch_model.to_model_key("DeepSeek-R1-Q4_K_M-00009-of-00009"),
            "deepseek-r1-q4-k-m"
        )

    def test_part_suffix_stripping(self):
        self.assertEqual(fetch_model.to_model_key("model_name.part1"), "model-name")
        self.assertEqual(fetch_model.to_model_key("model_name.part12"), "model-name")


class TestGGUFInspectionAndFallbacks(unittest.TestCase):
    """Tests for inspect_gguf header reading and heuristic fallbacks"""

    def test_heuristic_fallback_on_corrupted_or_non_gguf_file(self):
        # Non-existent or dummy non-GGUF file
        arch, ctx_size, ctx_key, is_moe, supports_mtp = fetch_model.inspect_gguf("/tmp/non_existent_file.gguf")
        self.assertEqual(arch, "heuristic")
        self.assertEqual(ctx_size, 32768)
        self.assertFalse(is_moe)
        self.assertFalse(supports_mtp)

    def test_heuristic_detection_from_filename(self):
        # MoE model detection from filename
        _, _, _, is_moe, _ = fetch_model.inspect_gguf("/tmp/mixtral-8x7b-instruct-q4_k_m.gguf")
        self.assertTrue(is_moe)

        _, _, _, is_moe_ds, _ = fetch_model.inspect_gguf("/tmp/deepseek-v3-q4_k_m.gguf")
        self.assertTrue(is_moe_ds)

        # MTP model detection from filename
        _, ctx_size, _, _, supports_mtp = fetch_model.inspect_gguf("/tmp/qwen3.8-27b-bf16.gguf")
        self.assertTrue(supports_mtp)
        self.assertEqual(ctx_size, 65536)


class TestMainExecutionAndConfigGeneration(unittest.TestCase):
    """Integration tests for main() argument parsing, download flow, and YAML output"""

    @patch("fetch_model.hf_hub_download")
    def test_single_file_standard_model(self, mock_download):
        dest_dir = "/tmp/test_models"
        mock_download.return_value = os.path.join(dest_dir, "qwen2.5-coder-7b.gguf")

        test_args = [
            "fetch_model.py",
            "Qwen/Qwen2.5-Coder-7B-Instruct-GGUF",
            "qwen2.5-coder-7b.gguf",
            "--dest", dest_dir,
            "--ttl", "1800"
        ]

        with patch.object(sys, "argv", test_args):
            with patch("sys.stdout", new=io.StringIO()) as fake_out:
                fetch_model.main()
                output = fake_out.getvalue()

        self.assertIn("SUGGESTED MODELS.YAML BLOCK", output)
        self.assertIn("-m /models/qwen2.5-coder-7b.gguf", output)
        self.assertIn("ttl: 1800", output)
        self.assertIn("-ngl 99", output)
        self.assertIn("--flash-attn", output)

    @patch("fetch_model.hf_hub_download")
    def test_split_file_chunk_2_redirects_to_chunk_1(self, mock_download):
        dest_dir = "/tmp/test_models"
        # Simulate downloading chunk 2 of a 2-part split in a subfolder
        downloaded_path = os.path.join(dest_dir, "BF16", "Qwen3.8-27B-BF16-00002-of-00002.gguf")
        mock_download.return_value = downloaded_path

        test_args = [
            "fetch_model.py",
            "unsloth/Qwen3.8-27B-GGUF",
            "BF16/Qwen3.8-27B-BF16-00002-of-00002.gguf",
            "--dest", dest_dir
        ]

        with patch.object(sys, "argv", test_args):
            with patch("sys.stdout", new=io.StringIO()) as fake_out:
                fetch_model.main()
                output = fake_out.getvalue()

        # The command block must point to chunk 00001, not 00002!
        self.assertIn("-m /models/BF16/Qwen3.8-27B-BF16-00001-of-00002.gguf", output)
        # Should detect Qwen3.8 MTP capability
        self.assertIn("--spec-type draft-mtp", output)
        self.assertIn("--spec-draft-n-max 3", output)
        # Model key should be clean without split chunk numbering
        self.assertIn("qwen3-8-27b-bf16:", output)

    @patch("fetch_model.hf_hub_download")
    def test_custom_model_key_override(self, mock_download):
        dest_dir = "/tmp/test_models"
        mock_download.return_value = os.path.join(dest_dir, "custom_model.gguf")

        test_args = [
            "fetch_model.py",
            "some/repo",
            "custom_model.gguf",
            "--dest", dest_dir,
            "--model-key", "my-super-model"
        ]

        with patch.object(sys, "argv", test_args):
            with patch("sys.stdout", new=io.StringIO()) as fake_out:
                fetch_model.main()
                output = fake_out.getvalue()

        self.assertIn("my-super-model:", output)
        self.assertIn("my-super-model: my-super-model", output)

    @patch("fetch_model.hf_hub_download")
    def test_moe_model_flags_generation(self, mock_download):
        dest_dir = "/tmp/test_models"
        mock_download.return_value = os.path.join(dest_dir, "mixtral-8x7b-instruct-v0.1.Q4_K_M.gguf")

        test_args = [
            "fetch_model.py",
            "TheBloke/Mixtral-8x7B-Instruct-v0.1-GGUF",
            "mixtral-8x7b-instruct-v0.1.Q4_K_M.gguf",
            "--dest", dest_dir
        ]

        with patch.object(sys, "argv", test_args):
            with patch("sys.stdout", new=io.StringIO()) as fake_out:
                fetch_model.main()
                output = fake_out.getvalue()

        self.assertIn("--cpu-moe", output)
        self.assertIn("-ngl 99", output)


class TestSyncModelsYaml(unittest.TestCase):
    """Unit and integration tests for sync_models_yaml.py"""

    def setUp(self):
        import tempfile
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.models_dir = os.path.join(self.tmp_dir.name, "models")
        os.makedirs(self.models_dir, exist_ok=True)

        # Create a sample master models.yaml
        self.master_yaml_path = os.path.join(self.tmp_dir.name, "master_models.yaml")
        sample_cfg = """
models:
  qwen3.8-27b:
    ttl: 3600
    cmd: >
      llama-server
      -m /models/BF16/Qwen3.8-27B-BF16-00001-of-00002.gguf
      -md /models/MTP/Qwen3.8-27B-MTP-bf16.gguf
      -c 65536
      -ngl 99
      -ngld 99
      --spec-type draft-mtp
      --spec-draft-n-max 3
      --port ${PORT}

  deepseek-r1-70b:
    ttl: 1800
    cmd: >
      llama-server
      -m /models/DeepSeek-R1-Distill-Llama-70B-Q8_0.gguf
      -c 32768
      -ngl 99
      --port ${PORT}

  nomic-embed:
    ttl: 3600
    cmd: >
      llama-server
      -m /models/nomic-embed-text-v1.5.gguf
      -c 8192
      --port ${PORT}
      --embedding-only

  external-ollama:
    proxy: http://ollama:11434

matrix:
  vars:
    embed: nomic-embed
    coder: qwen3.8-27b
    reasoner: deepseek-r1-70b
    gpt-4o: qwen3.8-27b
  sets:
    coding_stack: "embed & coder"
    reasoning_stack: "embed & reasoner"
"""
        with open(self.master_yaml_path, "w", encoding="utf-8") as f:
            f.write(sample_cfg)

    def tearDown(self):
        self.tmp_dir.cleanup()

    def test_sync_filters_missing_models(self):
        import sync_models_yaml

        # Only create the nomic-embed file and the Qwen base file (no MTP draft, no deepseek)
        os.makedirs(os.path.join(self.models_dir, "BF16"), exist_ok=True)
        open(os.path.join(self.models_dir, "BF16", "Qwen3.8-27B-BF16-00001-of-00002.gguf"), "w").close()
        open(os.path.join(self.models_dir, "nomic-embed-text-v1.5.gguf"), "w").close()

        dest_yaml = os.path.join(self.models_dir, "models.yaml")
        rendered, summary, warnings = sync_models_yaml.sync_models(
            source_path=self.master_yaml_path,
            models_dir=self.models_dir,
            dest_path=dest_yaml
        )

        # Active models should contain qwen3.8-27b, nomic-embed, and external-ollama
        self.assertIn("qwen3.8-27b", rendered["models"])
        self.assertIn("nomic-embed", rendered["models"])
        self.assertIn("external-ollama", rendered["models"])
        # Missing model deepseek-r1-70b must be excluded
        self.assertNotIn("deepseek-r1-70b", rendered["models"])

        # MTP draft was missing -> cmd should gracefully strip -md and --spec-type draft-mtp
        qwen_cmd = rendered["models"]["qwen3.8-27b"]["cmd"]
        self.assertNotIn("-md", qwen_cmd)
        self.assertNotIn("--spec-type draft-mtp", qwen_cmd)
        self.assertIn("-m /models/BF16/Qwen3.8-27B-BF16-00001-of-00002.gguf", qwen_cmd)

        # Matrix vars should retain embed and coder, but remove reasoner
        self.assertIn("embed", rendered["matrix"]["vars"])
        self.assertIn("coder", rendered["matrix"]["vars"])
        self.assertNotIn("reasoner", rendered["matrix"]["vars"])

        # Matrix sets: coding_stack should be kept, reasoning_stack should be disabled
        self.assertIn("coding_stack", rendered["matrix"]["sets"])
        self.assertNotIn("reasoning_stack", rendered.get("matrix", {}).get("sets", {}))

    def test_sync_keeps_mtp_when_draft_present(self):
        import sync_models_yaml

        os.makedirs(os.path.join(self.models_dir, "BF16"), exist_ok=True)
        os.makedirs(os.path.join(self.models_dir, "MTP"), exist_ok=True)
        open(os.path.join(self.models_dir, "BF16", "Qwen3.8-27B-BF16-00001-of-00002.gguf"), "w").close()
        open(os.path.join(self.models_dir, "MTP", "Qwen3.8-27B-MTP-bf16.gguf"), "w").close()

        rendered, _, _ = sync_models_yaml.sync_models(
            source_path=self.master_yaml_path,
            models_dir=self.models_dir
        )

        qwen_cmd = rendered["models"]["qwen3.8-27b"]["cmd"]
        self.assertIn("-md /models/MTP/Qwen3.8-27B-MTP-bf16.gguf", qwen_cmd)
        self.assertIn("--spec-type draft-mtp", qwen_cmd)


if __name__ == "__main__":
    unittest.main()
