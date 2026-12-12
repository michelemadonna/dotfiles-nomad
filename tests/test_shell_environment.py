#!/usr/bin/env python3
"""Isolated tests for the generated Zsh environment template."""

from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
TEMPLATE = ROOT / "zsh" / ".zshenv.init"


class ShellEnvironmentTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        self.shims = str(root / "mise data" / "shims")
        self.log = root / "invoked"
        (root / "bin").mkdir()
        mise = root / "bin" / "mise"
        mise.write_text("#!/bin/sh\nprintf invoked > \"$MISE_TEST_LOG\"\n")
        mise.chmod(0o755)
        self.env = {
            "HOME": str(root),
            "DOTFILES_DIR": str(ROOT),
            "MISE_DATA_DIR": str(root / "mise data"),
            "MISE_TEST_LOG": str(self.log),
            "PATH": f"{root / 'bin'}:/usr/bin:/bin",
            "DOTSH_AGENT": "0",
        }

    def shell_path(self, interactive=False, **variables):
        env = dict(self.env, **variables)
        command = ["zsh", "-f"]
        if interactive:
            command.append("-i")
        command += ["-c", 'source "$1"; print -r -- "$PATH"', "test", str(TEMPLATE)]
        result = subprocess.run(command, env=env, text=True, capture_output=True, check=True)
        self.assertFalse(self.log.exists(), "environment initialization invoked mise")
        return result.stdout.strip().split(":")

    def test_default_does_not_inject_shims_or_invoke_mise(self):
        self.assertNotIn(self.shims, self.shell_path())

    def test_agent_does_not_enable_shims(self):
        self.assertNotIn(self.shims, self.shell_path(DOTSH_AGENT="1"))

    def test_absent_mise(self):
        (Path(self.tmp.name) / "bin" / "mise").unlink()
        self.assertNotIn(self.shims, self.shell_path())

    def test_default_retains_inherited_shims(self):
        path = self.shims + ":" + self.env["PATH"]
        self.assertIn(self.shims, self.shell_path(PATH=path))

    def test_inherited_runtime_precedes_shell_fallbacks(self):
        runtime = str(Path(self.tmp.name) / "runtime" / "bin")
        parts = self.shell_path(PATH=runtime + ":" + self.env["PATH"])
        self.assertEqual(parts[0], runtime)

    def test_explicit_shims_are_first_and_unique(self):
        path = self.shims + ":" + self.env["PATH"] + ":" + self.shims
        parts = self.shell_path(PATH=path, DOTSH_MISE_SHIMS="1")
        self.assertEqual(parts[0], self.shims)
        self.assertEqual(parts.count(self.shims), 1)

    def test_interactive_removes_inherited_shims_even_for_agents(self):
        path = self.shims + ":" + self.env["PATH"]
        parts = self.shell_path(interactive=True, PATH=path, DOTSH_AGENT="1",
                                DOTSH_MISE_SHIMS="1")
        self.assertNotIn(self.shims, parts)

    def test_interactive_removes_shims_when_mise_is_disabled(self):
        path = self.shims + ":" + self.env["PATH"]
        parts = self.shell_path(interactive=True, PATH=path, DOTSH_USE_MISE="false")
        self.assertNotIn(self.shims, parts)

    def test_custom_uv_tool_bin_is_exposed(self):
        uv_bin = str(Path(self.tmp.name) / "custom uv bin")
        self.assertIn(uv_bin, self.shell_path(UV_TOOL_BIN_DIR=uv_bin))

    def test_xdg_mise_shims_directory(self):
        data = str(Path(self.tmp.name) / "xdg data")
        env = dict(self.env, XDG_DATA_HOME=data, DOTSH_MISE_SHIMS="1")
        del env["MISE_DATA_DIR"]
        result = subprocess.run(
            ["zsh", "-f", "-c", 'source "$1"; print -r -- "$PATH"',
             "test", str(TEMPLATE)],
            env=env, text=True, capture_output=True, check=True,
        )
        self.assertEqual(result.stdout.strip().split(":")[0], data + "/mise/shims")
        self.assertFalse(self.log.exists())

    def test_login_environment_does_not_invoke_mise(self):
        subprocess.run(
            ["zsh", "-f", "-l", "-c", 'source "$1"', "test", str(TEMPLATE)],
            env=self.env, text=True, capture_output=True, check=True,
        )
        self.assertFalse(self.log.exists())

    def test_interactive_agent_uses_one_native_activation(self):
        launcher = Path(self.tmp.name) / ".config" / "opencode" / "launcher.zsh"
        launcher.parent.mkdir(parents=True)
        launcher.write_text(":\n")
        mise = Path(self.tmp.name) / "bin" / "mise"
        mise.write_text(
            '#!/bin/sh\nprintf "%s\\n" "$*" >> "$MISE_TEST_LOG"\n'
            "printf 'export DOTSH_TEST_ACTIVATED=1\\n'\n"
        )
        result = subprocess.run(
            ["zsh", "-f", "-i", "-c",
             'source "$1"; print -r -- "${DOTSH_TEST_ACTIVATED-}:${MISE_ACTIVATE_SHIMS-}"',
             "test", str(ROOT / "zsh" / "home" / ".zshrc")],
            env=dict(self.env, DOTSH_AGENT="1"), text=True,
            capture_output=True, check=True,
        )
        self.assertEqual(self.log.read_text().splitlines(), ["activate zsh"])
        self.assertEqual(result.stdout.strip(), "1:false")


if __name__ == "__main__":
    unittest.main()
