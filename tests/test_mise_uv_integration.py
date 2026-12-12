#!/usr/bin/env python3
"""Hermetic real integration tests for native mise exec, project switching,
and UV venvs that use an explicit mise interpreter.

These tests run the real ``mise`` (and ``uv``) binaries against temporary
data/config/home directories. An already-installed interpreter is registered
into the temporary data directory with ``mise link``, which only creates a
symlink and never installs, downloads, or modifies the user's runtimes or
configuration. Every test skips cleanly when its prerequisite binary or runtime
is unavailable.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def _version_key(version: str):
    return tuple(int(p) for p in version.split(".") if p.isdigit())


def _installed_pythons(mise: str):
    """Read-only list of installed Python (version, install_path) pairs.

    Returns newest first. Runs ``mise ls --installed`` with ``MISE_NO_CONFIG=1``
    so no project/global config or hooks are evaluated (the live repo carries
    legacy untrusted fragments), while the inherited mise data directory is
    preserved for a read-only listing that never installs or downloads.
    """
    env = dict(os.environ, MISE_NO_CONFIG="1")
    result = subprocess.run(
        [mise, "ls", "--installed", "--json"],
        capture_output=True,
        text=True,
        env=env,
    )
    if result.returncode != 0:
        return []
    try:
        data = json.loads(result.stdout)
    except json.JSONDecodeError:
        return []
    found = {}
    for entry in data.get("python", []):
        if not entry.get("installed"):
            continue
        path = Path(entry["install_path"])
        if (path / "bin" / "python3").is_file():
            found[entry["version"]] = str(path)
    return sorted(found.items(), key=lambda item: _version_key(item[0]), reverse=True)


class MiseIntegrationTest(unittest.TestCase):
    mise = shutil.which("mise")
    uv = shutil.which("uv")

    @classmethod
    def setUpClass(cls):
        if not cls.mise:
            raise unittest.SkipTest("mise binary not available")
        cls.pythons = _installed_pythons(cls.mise)
        if not cls.pythons:
            raise unittest.SkipTest("no installed mise Python runtime available")

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        self.home = root / "home"
        self.data = root / "data"
        self.config = root / "config"
        self.cache = root / "cache"
        self.state = root / "state"
        for directory in (
            self.home,
            self.data,
            self.config,
            self.cache,
            self.state,
            root / "xdg-cache",
            root / "xdg-config",
            root / "xdg-data",
            root / "xdg-state",
        ):
            directory.mkdir(parents=True, exist_ok=True)
        self.env = {
            "HOME": str(self.home),
            "MISE_DATA_DIR": str(self.data),
            "MISE_CONFIG_DIR": str(self.config),
            "MISE_CACHE_DIR": str(self.cache),
            "MISE_STATE_DIR": str(self.state),
            "XDG_CACHE_HOME": str(root / "xdg-cache"),
            "XDG_CONFIG_HOME": str(root / "xdg-config"),
            "XDG_DATA_HOME": str(root / "xdg-data"),
            "XDG_STATE_HOME": str(root / "xdg-state"),
            # Isolated exec tests must never auto-install or download a
            # missing runtime; every `mise exec` inherits these guards.
            "MISE_EXEC_AUTO_INSTALL": "false",
            "MISE_AUTO_INSTALL": "false",
            "MISE_NOT_FOUND_AUTO_INSTALL": "false",
            # System tools (sh, bash, env, and the macOS system python3 fallback)
            # only; the user's real mise shims and installs stay off PATH.
            "PATH": "/usr/bin:/bin",
        }

    def run_cmd(self, *args, env=None, cwd=None):
        merged = dict(self.env)
        if env:
            merged.update(env)
        return subprocess.run(
            list(args), env=merged, cwd=cwd or self.home, capture_output=True, text=True
        )

    def link_python(self, version):
        install_path = dict(self.pythons)[version]
        result = self.run_cmd(self.mise, "link", f"python@{version}", install_path)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result

    def _pythonless_path(self):
        """A PATH with sh/bash/env/readlink but no ``python3``.

        Used to prove an absent version errors out instead of silently falling
        back to a system interpreter.
        """
        bin_dir = self.home / "minbin"
        bin_dir.mkdir(exist_ok=True)
        for tool in ("sh", "bash", "env", "readlink"):
            source = shutil.which(tool)
            if source:
                os.symlink(source, bin_dir / tool)
        return str(bin_dir)

    def test_native_exec_resolves_linked_interpreter(self):
        version = self.pythons[0][0]
        self.link_python(version)
        result = self.run_cmd(
            self.mise, "exec", f"python@{version}", "--", "python3", "--version"
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(version, result.stdout)

    def test_project_switch_selects_configured_version(self):
        """Two independent ``mise exec`` invocations, one per project directory.

        Each command starts mise in its own project cwd, so it reads that
        project's ``mise.toml`` and resolves the configured version. This is
        NOT an interactive shell ``cd`` switch: no shell hook or ``chpwd`` runs.
        """
        if len(self.pythons) < 2:
            self.skipTest("need two installed Python versions to test switching")
        (version_a, _), (version_b, _) = self.pythons[0], self.pythons[1]
        self.link_python(version_a)
        self.link_python(version_b)
        root = Path(self.tmp.name)
        project_a = root / "project-a"
        project_b = root / "project-b"
        project_a.mkdir()
        project_b.mkdir()
        (project_a / "mise.toml").write_text(f'[tools]\npython = "{version_a}"\n')
        (project_b / "mise.toml").write_text(f'[tools]\npython = "{version_b}"\n')
        result_a = self.run_cmd(
            self.mise, "exec", "--", "python3", "--version", cwd=str(project_a)
        )
        result_b = self.run_cmd(
            self.mise, "exec", "--", "python3", "--version", cwd=str(project_b)
        )
        self.assertEqual(result_a.returncode, 0, result_a.stderr)
        self.assertEqual(result_b.returncode, 0, result_b.stderr)
        self.assertIn(version_a, result_a.stdout)
        self.assertIn(version_b, result_b.stdout)
        self.assertNotEqual(result_a.stdout, result_b.stdout)

    @unittest.skipUnless(shutil.which("uv"), "uv binary not available")
    def test_uv_venv_uses_explicit_mise_interpreter(self):
        version = self.pythons[0][0]
        self.link_python(version)
        which = self.run_cmd(self.mise, "which", "--tool", f"python@{version}", "python3")
        self.assertEqual(which.returncode, 0, which.stderr)
        interpreter = which.stdout.strip()
        venv = Path(self.tmp.name) / "venv"
        result = self.run_cmd(
            self.uv,
            "venv",
            "--python",
            interpreter,
            str(venv),
            env={
                "UV_PYTHON_DOWNLOADS": "never",
                "UV_PYTHON_PREFERENCE": "only-system",
            },
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        check = self.run_cmd(str(venv / "bin" / "python"), "--version")
        self.assertEqual(check.returncode, 0, check.stderr)
        self.assertIn(version, check.stdout)

    def test_absent_version_with_downloads_disabled(self):
        version = self.pythons[0][0]
        self.link_python(version)
        result = self.run_cmd(
            self.mise,
            "exec",
            "python@9.99.99",
            "--",
            "python3",
            "--version",
            env={"PATH": self._pythonless_path()},
        )
        # With auto-install disabled and no python3 on PATH, the absent version
        # must fail with a missing-version error, not fall back silently.
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not installed", result.stderr)
        # The absent version must never have been installed or downloaded.
        self.assertFalse((self.data / "installs" / "python" / "9.99.99").exists())
        downloads = self.data / "downloads"
        if downloads.exists():
            self.assertEqual([p for p in downloads.rglob("*") if p.is_file()], [])

    def test_native_resolution_does_not_use_shims(self):
        version = self.pythons[0][0]
        self.link_python(version)
        which = self.run_cmd(self.mise, "which", "--tool", f"python@{version}", "python3")
        self.assertEqual(which.returncode, 0, which.stderr)
        resolved = Path(which.stdout.strip())
        self.assertNotIn("shims", resolved.parts)
        self.assertTrue(str(resolved).startswith(str(self.data / "installs")))


if __name__ == "__main__":
    unittest.main()
