"""pi_models.py against a made-up model library: which folders are offered to
Pi, which are skipped and why, and the default first. Standard library only,
so it runs with the Mac's /usr/bin/python3, as hush does.

    python3 -m unittest discover tests
"""

import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PI_MODELS = os.path.join(ROOT, "pi_models.py")


def model(root, name, config=None, template=None, weights=True, gguf=False):
    d = os.path.join(root, "publisher", name)
    os.makedirs(d)
    if config is not None:
        with open(os.path.join(d, "config.json"), "w") as f:
            json.dump(config, f)
    if template is not None:
        with open(os.path.join(d, "tokenizer_config.json"), "w") as f:
            json.dump({"chat_template": template}, f)
    if weights:
        with open(os.path.join(d, "model.safetensors"), "wb") as f:
            f.write(b"\0" * 1024)
    if gguf:
        open(os.path.join(d, "model.gguf"), "wb").close()
    return d


class PiModels(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        r = cls.root = cls.tmp.name
        cls.moe = model(r, "Moe-Thinker", {"model_type": "qwen3_moe", "num_experts": 128, "max_position_embeddings": 262144},
                        "{% if tools %}...{% endif %}{% if enable_thinking %}<think>{% endif %}")
        cls.dense = model(r, "Dense-Tools", {"model_type": "llama", "max_position_embeddings": 8192},
                          "{% for tool in tools %}{{ tool }}{% endfor %}")
        model(r, "No-Tools", {"model_type": "gemma3"}, "{{ messages }}")
        model(r, "Embedder", {"model_type": "bert"}, "{{ tools }}")
        model(r, "Llama-GGUF", weights=False, gguf=True)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def run_pi(self, *flags, default=None):
        out = subprocess.run([sys.executable, "-I", PI_MODELS, self.root, default or self.dense, *flags],
                             capture_output=True, text=True, timeout=30)
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout

    def test_json(self):
        models = json.loads(self.run_pi())["providers"]["mlx"]["models"]
        self.assertEqual([m["id"] for m in models], ["default_model", self.moe])
        default, moe = models
        self.assertTrue(default["name"].startswith("Default: Dense-Tools (dense"))
        self.assertFalse(default["reasoning"])
        self.assertEqual(default["contextWindow"], 8192)
        self.assertTrue(moe["reasoning"])
        self.assertIn("thinkingLevelMap", moe)
        self.assertEqual(moe["contextWindow"], 65536)  # capped
        self.assertIn("MoE", moe["name"])

    def test_list_says_why_skipped(self):
        out = self.run_pi("--list")
        self.assertIn("skipped No-Tools: no tool calling in chat template", out)
        self.assertIn("skipped Embedder: not a chat model", out)
        self.assertIn("skipped Llama-GGUF: GGUF (llama.cpp only)", out)
        self.assertIn("* Default: Dense-Tools", out)

    def test_pick_default_first(self):
        lines = self.run_pi("--pick", default=self.moe).splitlines()
        self.assertEqual([line.split("\t")[0] for line in lines], [self.moe, self.dense])
        self.assertTrue(lines[0].endswith("[thinking]"))


if __name__ == "__main__":
    unittest.main()
