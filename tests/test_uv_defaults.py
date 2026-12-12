#!/usr/bin/env python3
"""Verify that installer UV defaults never replace user configuration."""

from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
INSTALLER = (ROOT / "install.sh").read_text()
FUNCTION = "install_uv_defaults() {" + INSTALLER.split("install_uv_defaults() {", 1)[1].split(
    "\n}", 1
)[0] + "\n}"


class UVDefaultsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.bindir = self.home / "bin"
        self.bindir.mkdir()
        uv = self.bindir / "uv"
        uv.write_text("#!/bin/sh\nexit 0\n")
        uv.chmod(0o755)
        self.config = self.home / "config" / "uv" / "uv.toml"
        self.env = {
            "HOME": str(self.home),
            "XDG_CONFIG_HOME": str(self.home / "config"),
            "PATH": f"{self.bindir}:/usr/bin:/bin",
            "DOTFILES_DIR": str(ROOT),
        }

    def run_installer_function(self, **env):
        subprocess.run(
            ["sh", "-eu", "-c", "info() { :; }\n" + FUNCTION + "\ninstall_uv_defaults"],
            env=dict(self.env, **env),
            text=True,
            capture_output=True,
            check=True,
        )

    def test_creates_defaults_if_uv_is_present(self):
        self.run_installer_function()
        self.assertEqual(self.config.read_text(), (ROOT / "uv" / "uv.toml").read_text())

    def test_preserves_existing_config(self):
        self.config.parent.mkdir(parents=True)
        self.config.write_text("custom = true\n")
        self.run_installer_function()
        self.assertEqual(self.config.read_text(), "custom = true\n")

    def test_preserves_existing_symlink(self):
        self.config.parent.mkdir(parents=True)
        target = self.home / "custom.toml"
        target.write_text("custom = true\n")
        self.config.symlink_to(target)
        self.run_installer_function()
        self.assertTrue(self.config.is_symlink())
        self.assertEqual(target.read_text(), "custom = true\n")

    def test_respects_explicit_config(self):
        self.run_installer_function(UV_CONFIG_FILE=str(self.home / "custom.toml"))
        self.assertFalse(self.config.exists())

    def test_skips_when_uv_absent(self):
        (self.bindir / "uv").unlink()
        self.run_installer_function(PATH="/usr/bin:/bin")
        self.assertFalse(self.config.exists())


if __name__ == "__main__":
    unittest.main()
