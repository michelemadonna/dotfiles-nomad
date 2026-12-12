#!/usr/bin/env python3
"""Check reported channels against installer decisions, without network access."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


INSTALLER = (Path(__file__).resolve().parents[1] / "install.sh").read_text()


def function(name):
    return name + "() {" + INSTALLER.split(name + "() {", 1)[1].split("\n}", 1)[0] + "\n}\n"


class InstallationChannelTest(unittest.TestCase):
    def test_mise_channel_follows_installation_or_reuse(self):
        for mode in ("present", "package", "fallback"):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as home:
                script = function("install_mise") + r'''
info() { :; }
report_legacy_mise_artifacts() { :; }
package_manager_has_tool() { [ "$MODE" != fallback ]; }
install_macports_ports() { printf '#!/bin/sh\n' > "$HOME/.local/bin/mise"; chmod +x "$HOME/.local/bin/mise"; }
curl() { printf 'printf "#!/bin/sh\\n" > "$MISE_INSTALL_PATH"\nchmod +x "$MISE_INSTALL_PATH"\n'; }
if [ "$MODE" = present ]; then mise() { :; }; fi
install_mise
printf '%s\n' "$mise_actual_channel"
'''
                env = dict(os.environ, HOME=home, PATH="/usr/bin:/bin", MODE=mode,
                           PACKAGE_MANAGER="macports", mise_install_channel="macports")
                result = subprocess.run(["sh", "-ec", script], env=env, text=True,
                                        capture_output=True, check=True)
                expected = {"present": "already present (source unknown)",
                            "package": "macports", "fallback": "official release"}
                self.assertEqual(result.stdout.strip(), expected[mode])

    def test_channels_follow_installation_or_reuse(self):
        for tool, func, var, choice in (
            ("fastfetch", "install_fastfetch", "fastfetch_actual_channel", "fastfetch_install_channel"),
            ("oh-my-posh", "install_oh_my_posh", "omp_actual_channel", "omp_install_channel"),
            ("lig", "install_lig_local", "lig_actual_channel", "lig_install_channel"),
        ):
            for mode in ("present", "package", "fallback"):
                with self.subTest(tool=tool, mode=mode), tempfile.TemporaryDirectory() as home:
                    script = function(func) + r'''
info() { :; }
link_path() { :; }
die() { echo "$*" >&2; exit 1; }
have() { return 0; }
selected_tool_available() {
  calls=$((calls + 1))
  [ "$MODE" = present ] || [ "$calls" -gt 1 ]
}
package_manager_has_tool() { [ "$MODE" != fallback ]; }
install_macports_ports() { :; }
install_fastfetch_release() { :; }
curl() {
  if [ "${3:-}" = -o ]; then printf '#!/bin/sh\n' > "$4"; else printf '#!/bin/sh\n'; fi
}
calls=0
''' + f'{func}\nprintf "%s\\n" "${var}"\n'
                    env = dict(os.environ, HOME=home, DOTFILES_DIR=home, PLATFORM="macos",
                               PACKAGE_MANAGER="macports", MODE=mode, **{choice: "macports"})
                    result = subprocess.run(["sh", "-ec", script], env=env, text=True,
                                            capture_output=True, check=True)
                    expected = {"present": "already present (source unknown)",
                                "package": "macports", "fallback": "official release"}
                    self.assertEqual(result.stdout.strip(), expected[mode])


if __name__ == "__main__":
    unittest.main()
