"""hush-anon end to end on a made-up Word document: extract, apply a map,
then check finds no leak in the result and does find the names in the
original. No model needed. Needs the sandbox's Python packages
(kit/hush-sandbox/files/requirements.lock); skipped without them.

    python -m unittest discover tests
"""

import json
import os
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ANON = os.path.join(ROOT, "kit", "hush-sandbox", "files", "hush-anon")

try:
    import docx  # python-docx
    import lxml  # noqa: F401
except ImportError:
    docx = None


@unittest.skipUnless(docx, "needs the sandbox's packages (requirements.lock)")
class Anon(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        d = cls.tmp.name
        cls.doc = os.path.join(d, "Acme Widgets plan.docx")
        doc = docx.Document()
        doc.core_properties.author = "Alice Smith"
        doc.core_properties.comments = "for Acme Widgets"
        doc.sections[0].header.paragraphs[0].text = "Confidential: Acme Widgets"
        doc.add_paragraph("Alice Smith leads the project at Acme Widgets.")
        p = doc.add_paragraph("Questions to ")
        p.add_run("Ali")  # a name split across two runs, as Word often stores it
        p.add_run("ce Smith")
        p.add_run(", or to Smith's team at acme.")
        doc.add_paragraph("Bob Jones (Acme) agreed.")
        doc.save(cls.doc)
        cls.map = os.path.join(d, "plan.map.json")
        with open(cls.map, "w") as f:
            json.dump({"entities": [
                {"placeholder": "PERSON-1", "variants": ["Alice Smith", "Alice", "Smith"]},
                {"placeholder": "PERSON-2", "variants": ["Bob Jones", "Bob"]},
                {"placeholder": "COMPANY-1", "variants": ["Acme Widgets", "Acme"]},
            ]}, f)
        cls.out = os.path.join(d, "plan_ANON.docx")

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def anon(self, *args):
        return subprocess.run([sys.executable, ANON, *args], capture_output=True, text=True, timeout=300)

    def test_1_extract(self):
        r = self.anon("extract", self.doc)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(self.doc + ".text.md") as f:
            text = f.read()
        for s in ("Alice Smith leads the project", "Confidential: Acme Widgets", "Bob Jones (Acme) agreed."):
            self.assertIn(s, text)
        self.assertTrue(os.path.exists(self.doc + ".candidates.json"))

    def test_2_apply_then_check_passes(self):
        r = self.anon("apply", self.doc, self.map, "-o", self.out)
        self.assertEqual(r.returncode, 0, r.stderr)
        r = self.anon("check", self.out, self.map)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("PASS", r.stdout)
        text = "\n".join(p.text for p in docx.Document(self.out).paragraphs)
        self.assertIn("PERSON-1 leads the project at COMPANY-1.", text)
        self.assertIn("Questions to PERSON-1", text)  # the split run
        self.assertIn("PERSON-2 (COMPANY-1) agreed.", text)
        with zipfile.ZipFile(self.out) as z:
            self.assertNotIn("Alice", z.read("docProps/core.xml").decode())

    def test_3_check_catches_the_original(self):
        r = self.anon("check", self.doc, self.map)
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("LEAKS", r.stdout)


if __name__ == "__main__":
    unittest.main()
