#!/usr/bin/env python3
"""Exercise macOS editor selection without installing packages."""

from pathlib import Path
import os
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
INSTALLER = (ROOT / "install.sh").read_text()


def function(name):
    return name + "() {" + INSTALLER.split(name + "() {", 1)[1].split("\n}", 1)[0] + "\n}\n"


FUNCTIONS = "\n".join(function(name) for name in (
    "managed_editor_path", "editor_available", "selected_tool_available", "install_editor"
))


class ManagedEditorTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.log = self.root / "installed"

    def run_installer(self, manager, editor, present=False, fail=False):
        prefix = self.root / manager
        binary = prefix / (f"opt/{editor}/bin/{editor}" if manager == "homebrew"
                           else f"bin/{editor}")
        if present:
            binary.parent.mkdir(parents=True, exist_ok=True)
            binary.write_text("#!/bin/sh\n")
            binary.chmod(0o755)
        script = FUNCTIONS + r'''
brew() {
  if [ "$1" = --prefix ]; then printf '%s\n' "$TEST_PREFIX"; return; fi
  printf '%s\n' "$*" >> "$TEST_LOG"
  [ "$TEST_FAIL" = 1 ] && return 1
  mkdir -p "$TEST_PREFIX/opt/$editor/bin"
  touch "$TEST_PREFIX/opt/$editor/bin/$editor"
  chmod +x "$TEST_PREFIX/opt/$editor/bin/$editor"
}
install_macports_ports() {
  printf '%s\n' "$*" >> "$TEST_LOG"
  [ "$TEST_FAIL" = 1 ] && return 1
  mkdir -p "$TEST_PREFIX/bin"
  touch "$TEST_PREFIX/bin/$editor"
  chmod +x "$TEST_PREFIX/bin/$editor"
}
info() { :; }
link_editor_config() { :; }
die() { printf '%s\n' "$*" >&2; exit 1; }
install_editor
'''
        env = dict(os.environ, PLATFORM="macos", PACKAGE_MANAGER=manager,
                   editor=editor, MACPORTS_PREFIX=str(prefix), TEST_PREFIX=str(prefix),
                   TEST_LOG=str(self.log), TEST_FAIL="1" if fail else "0")
        return subprocess.run(["sh", "-ec", script], env=env, capture_output=True, text=True)

    def test_selected_package_is_installed_despite_system_editor(self):
        for manager in ("homebrew", "macports"):
            for editor in ("vim", "nano"):
                with self.subTest(manager=manager, editor=editor):
                    result = self.run_installer(manager, editor)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn(editor, self.log.read_text())
                    self.log.unlink()

    def test_existing_managed_editor_is_reused(self):
        for manager in ("homebrew", "macports"):
            with self.subTest(manager=manager):
                result = self.run_installer(manager, "nano", present=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertFalse(self.log.exists())

    def test_install_failure_is_not_accepted(self):
        result = self.run_installer("homebrew", "vim", fail=True)
        self.assertNotEqual(result.returncode, 0)

    def test_generated_environment_exports_managed_editor_to_child(self):
        for manager in ("homebrew", "macports"):
            for editor in ("vim", "nano"):
                with self.subTest(manager=manager, editor=editor):
                    prefix = self.root / (manager + " prefix")
                    checkout = self.root / (manager + editor)
                    (checkout / "zsh").mkdir(parents=True)
                    (checkout / "zsh" / ".zshenv.init").write_text(
                        'if [ -n "${ZSH_VERSION-}" ]; then\n'
                        '  export EDITOR=micro\n  export VISUAL="$EDITOR"\nfi\n'
                    )
                    script = "\n".join(function(name) for name in (
                        "shell_single_quote", "managed_editor_path", "generate_zshenv"
                    )) + r'''
info() { :; }
die() { printf '%s\n' "$*" >&2; exit 1; }
normalize_zsh_preferences() { cat "$1"; }
brew() { printf '%s\n' "$TEST_PREFIX"; }
generate_zshenv
'''
                    env = dict(os.environ, DOTFILES_DIR=str(checkout), PLATFORM="macos",
                               PACKAGE_MANAGER=manager, editor=editor, prompt="minimal",
                               show_fastfetch="never", use_mise="false", load_ssh_key="false",
                               show_ssh_key="false", askpass_require="false",
                               MACPORTS_PREFIX=str(prefix), TEST_PREFIX=str(prefix))
                    subprocess.run(["sh", "-ec", script], env=env, check=True,
                                   capture_output=True, text=True)
                    generated = checkout / "zsh" / "home" / ".zshenv"
                    result = subprocess.run(
                        ["zsh", "-f", "-c", 'source "$1"; /usr/bin/env', "test", str(generated)],
                        env=env, capture_output=True, text=True, check=True,
                    )
                    expected = prefix / (f"opt/{editor}/bin/{editor}" if manager == "homebrew"
                                         else f"bin/{editor}")
                    self.assertIn(f"EDITOR={expected}\n", result.stdout)
                    self.assertIn(f"VISUAL={expected}\n", result.stdout)


if __name__ == "__main__":
    unittest.main()
