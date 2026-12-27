"""Prüft CLI-Beispiele, Sprachfassungen und Versionsverweise."""

from pathlib import Path
import re
import shlex
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[1]
SHELL_BLOCK = re.compile(r"^```(?:bash|sh)\n(.*?)^```$", re.MULTILINE | re.DOTALL)
WINDOWS_RELEASE = re.compile(
    r"https://github\.com/DanielMuellerIR/tag_explosion/releases/tag/v(\d+\.\d+\.\d+)"
)


def document(name):
    return (ROOT / name).read_text(encoding="utf-8")


def command_options(blocks):
    """Erfasst den ersten Unterbefehl und die verwendeten Optionen je Beispiel."""
    examples = set()
    for block in blocks:
        for line in block.splitlines():
            arguments = shlex.split(line, comments=True)
            if "tagx" not in arguments:
                continue
            arguments = arguments[arguments.index("tagx") + 1:]
            action = arguments[0] if arguments and not arguments[0].startswith("-") else ""
            options = tuple(word.split("=", 1)[0] for word in arguments if word.startswith("-"))
            examples.add((action, options))
    return examples


class CliDocsTest(unittest.TestCase):
    def test_examples_are_linked_parse_as_shell_and_use_the_same_options(self):
        examples = {}
        for suffix in ("", ".de"):
            readme = document(f"README{suffix}.md")
            reference = f"docs/cli-examples{suffix}.md"
            self.assertIn(f"]({reference})", readme)
            self.assertIn(f"](docs/features{suffix}.md)", readme)
            example_text = document(reference)
            self.assertIn(f"](../README{suffix}.md#cli)", example_text)
            cli = readme.split("## CLI\n", 1)[1].split("\n## ", 1)[0]
            blocks = SHELL_BLOCK.findall(cli) + SHELL_BLOCK.findall(example_text)
            self.assertTrue(blocks)
            for block in SHELL_BLOCK.findall(readme) + SHELL_BLOCK.findall(example_text):
                result = subprocess.run(
                    ["bash", "-n"], input=block, text=True, capture_output=True, timeout=10,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
            examples[suffix] = command_options(blocks)
            self.assertIn(("capabilities", ("--json",)), examples[suffix])
        self.assertEqual(examples[""], examples[".de"])

    def test_fixed_windows_download_is_consistent_with_windows_guide(self):
        guide = document("docs/windows.md")
        versions = set(WINDOWS_RELEASE.findall(guide))
        self.assertEqual(len(versions), 1)
        version = versions.pop()
        self.assertIn(f"TagExplosion-{version}-windows-x64-setup.exe", guide)
        for name in ("README.md", "README.de.md"):
            self.assertEqual(WINDOWS_RELEASE.findall(document(name)), [version], name)

    def test_source_version_has_its_changelog_entry(self):
        version = document("VERSION").strip()
        entry = re.search(r"^## (\d+\.\d+\.\d+)\b", document("CHANGELOG.md"), re.MULTILINE)
        self.assertIsNotNone(entry)
        self.assertEqual(entry.group(1), version)
