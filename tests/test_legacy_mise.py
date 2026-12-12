#!/usr/bin/env python3
"""Verify legacy Mise artifacts are reported read-only and unlinked safely."""

from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
INSTALLER = (ROOT / "install.sh").read_text()
FUNCTION = (
    "report_legacy_mise_artifacts() {"
    + INSTALLER.split("report_legacy_mise_artifacts() {", 1)[1].split("\n}", 1)[0]
    + "\n}"
)
DISABLE = ROOT / "mise" / "runtime-prompt" / "install.sh"


class LegacyReportTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.config = self.home / "config" / "mise"
        self.data = self.home / "data" / "mise"
        self.share = self.home / "data"
        self.config.mkdir(parents=True)
        self.data.mkdir(parents=True)
        self.env = {
            "HOME": str(self.home),
            "DOTFILES_DIR": str(ROOT),
            "MISE_CONFIG_DIR": str(self.config),
            "MISE_DATA_DIR": str(self.data),
            "XDG_DATA_HOME": str(self.share),
            "PATH": "/usr/bin:/bin",
        }

    def run_report(self, **env):
        return subprocess.run(
            [
                "sh",
                "-eu",
                "-c",
                "info() { printf '%s\\n' \"$1\"; }\n"
                + FUNCTION
                + "\nreport_legacy_mise_artifacts",
            ],
            env=dict(self.env, **env),
            text=True,
            capture_output=True,
            check=True,
        ).stdout

    def test_clean_configuration_reports_nothing(self):
        self.assertEqual(self.run_report(), "")

    def test_symlinked_config_directory_is_reported(self):
        linked = self.home / "dotfiles-mise"
        linked.symlink_to(ROOT)
        self.assertIn("links into", self.run_report(MISE_CONFIG_DIR=str(linked)))

    def test_fragment_and_plugin_links_are_reported(self):
        fragment_dir = self.config / "conf.d"
        fragment_dir.mkdir()
        (fragment_dir / "dotsh-runtimes.toml").symlink_to(
            ROOT / "mise/runtime-prompt/generated/discovery.toml"
        )
        plugin_dir = self.data / "plugins"
        plugin_dir.mkdir()
        (plugin_dir / "dotsh-runtime-discovery").symlink_to(
            ROOT / "mise/runtime-prompt/plugin"
        )
        output = self.run_report()
        self.assertIn("fragment managed by this checkout", output)
        self.assertIn("plugin managed by this checkout", output)
        self.assertIn("left in place", output)
        self.assertIn("Potential legacy Mise artifacts detected", output)

    def test_unverified_artifacts_are_not_claimed_as_owned(self):
        other = self.home / "other-checkout"
        (other / "generated").mkdir(parents=True)
        (other / "plugin").mkdir()
        (other / "generated" / "discovery.toml").write_text("[env]\n")
        fragment_dir = self.config / "conf.d"
        fragment_dir.mkdir()
        (fragment_dir / "dotsh-runtimes.toml").symlink_to(
            other / "generated" / "discovery.toml"
        )
        plugin_dir = self.data / "plugins"
        plugin_dir.mkdir()
        (plugin_dir / "dotsh-runtime-discovery").symlink_to(other / "plugin")
        output = self.run_report()
        self.assertIn("Unverified Mise fragment", output)
        self.assertIn("Unverified Mise plugin", output)
        self.assertNotIn("managed by this checkout", output)

    def test_report_is_read_only(self):
        fragment_dir = self.config / "conf.d"
        fragment_dir.mkdir()
        fragment = fragment_dir / "dotsh-runtimes.toml"
        fragment.symlink_to(ROOT / "mise/runtime-prompt/generated/discovery.toml")
        self.run_report()
        self.assertTrue(fragment.is_symlink())

    def test_proxy_directory_is_reported(self):
        (self.share / "dotsh-mise" / "system").mkdir(parents=True)
        self.assertIn("Legacy proxy installations", self.run_report())


class DisableTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.config = self.home / "config" / "mise"
        self.data = self.home / "data" / "mise"
        (self.config / "conf.d").mkdir(parents=True)
        (self.data / "plugins").mkdir(parents=True)
        self.env = {
            "HOME": str(self.home),
            "MISE_CONFIG_DIR": str(self.config),
            "MISE_DATA_DIR": str(self.data),
            "PATH": "/usr/bin:/bin",
        }

    def run_disable(self, target, plugin):
        (self.config / "conf.d" / "dotsh-runtimes.toml").symlink_to(target)
        (self.data / "plugins" / "dotsh-runtime-discovery").symlink_to(plugin)
        subprocess.run(
            ["sh", str(DISABLE), "--disable"],
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )

    def test_removes_own_fragment_link_only(self):
        self.run_disable(
            ROOT / "mise/runtime-prompt/generated/discovery.toml",
            ROOT / "mise/runtime-prompt/plugin",
        )
        self.assertFalse((self.config / "conf.d" / "dotsh-runtimes.toml").is_symlink())
        self.assertTrue(
            (self.data / "plugins" / "dotsh-runtime-discovery").is_symlink(),
            "the plugin link is left for manual review",
        )
        self.assertTrue((self.config / "conf.d").is_dir())
        self.assertTrue((self.data / "plugins").is_dir())

    def test_reports_plugin_left_in_place(self):
        (self.config / "conf.d" / "dotsh-runtimes.toml").symlink_to(
            ROOT / "mise/runtime-prompt/generated/discovery.toml"
        )
        (self.data / "plugins" / "dotsh-runtime-discovery").symlink_to(
            ROOT / "mise/runtime-prompt/plugin"
        )
        result = subprocess.run(
            ["sh", str(DISABLE), "--disable"],
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertIn("Left Mise plugin in place", result.stderr)

    def test_keeps_unmanaged_fragment_and_plugin(self):
        other = self.home / "other"
        other.mkdir()
        self.run_disable(other / "fragment.toml", other / "plugin")
        self.assertTrue((self.config / "conf.d" / "dotsh-runtimes.toml").is_symlink())
        self.assertTrue((self.data / "plugins" / "dotsh-runtime-discovery").is_symlink())

    def test_keeps_copied_artifacts(self):
        (self.config / "conf.d" / "dotsh-runtimes.toml").write_text("[env]\n")
        (self.data / "plugins" / "dotsh-runtime-discovery").mkdir()
        subprocess.run(
            ["sh", str(DISABLE), "--disable"],
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertTrue((self.config / "conf.d" / "dotsh-runtimes.toml").is_file())
        self.assertTrue((self.data / "plugins" / "dotsh-runtime-discovery").is_dir())


if __name__ == "__main__":
    unittest.main()
