#!/usr/bin/env python3
"""Regression test for the Oh My Posh native fallback segments.

Asserts that oh-my-posh/custom.omp.json declares the complete, non-duplicated
set of native language/runtime and CLI *version* fallback segments, each
guarded by `if not .Env.DOTSH_RUNTIMES`, with `display_mode: context`, that
each segment's icon matches mise/runtime-prompt/runtime-icons.json, and that
each template references the segment's actual version property (`.Full` vs
`.Version` etc.).

With `--render` it additionally renders the theme with `oh-my-posh`:

* a forced render must not emit the template-error marker
  "unable to create text based on template";
* a deterministic fixture (a fake `helm` + `Chart.yaml`) must show the native
  version when `DOTSH_RUNTIMES` is empty, and must hide it (showing the Mise
  marker instead) when `DOTSH_RUNTIMES` is set.

Context/status-only segments (docker, kubectl, firebase, nix-shell, gpgagent,
sshagent, terraform, ...) and Node package managers already surfaced by the
`node` segment's `fetch_package_manager` (npm, pnpm, yarn) are intentionally
absent from this set.

Usage: python3 oh-my-posh/validate.py [--render]
Exit code 0 on success, non-zero on the first failure.
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import secrets
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
THEME = os.path.join(ROOT, "oh-my-posh", "custom.omp.json")
ICONS = os.path.join(ROOT, "mise", "runtime-prompt", "runtime-icons.json")

# Native fallback segments: language runtimes + CLI/CLI-version segments.
FALLBACK: frozenset[str] = frozenset(
    {
        # language runtimes
        "clojure", "crystal", "dart", "dotnet", "elixir", "fortran", "go",
        "haskell", "java", "julia", "kotlin", "lua", "mojo", "nim", "node",
        "ocaml", "perl", "php", "python", "r", "ruby", "rust", "swift", "v",
        "vala", "zig",
        # standalone JS runtimes and mobile SDK
        "bun", "deno", "flutter",
        # CLI version segments
        "azfunc", "bazel", "buf", "cmake", "gitversion", "gradle", "helm",
        "mvn", "nbgv", "quasar", "react", "svelte", "tauri", "ui5tooling",
        "umbraco", "unity", "uno", "xmake", "zvm",
        # framework CLIs already present in the theme
        "angular", "aurelia", "nx",
    }
)

# Segments that must exist in the right prompt but are not runtime fallbacks.
NON_FALLBACK: frozenset[str] = frozenset({"status", "executiontime", "text", "time"})

GUARD = "if not .Env.DOTSH_RUNTIMES"

# Segments whose version lives in a property other than `.Full` (per the
# Oh My Posh docs). Everything else must expose `.Full`.
SPECIAL_PROPERTY: dict[str, str] = {
    "gitversion": ".MajorMinorPatch",
    "helm": ".Version",
    "nbgv": ".Version",
    "umbraco": ".Version",
    "unity": ".UnityVersion",
    "uno": ".Version",
    "zvm": ".Version",
}

TEMPLATE_ERROR = "unable to create text based on template"

# Deterministic native fixture: a fake `helm` in a directory with `Chart.yaml`
# makes the `helm` segment report `3.14.2` (it strips the leading `v`).
FIXTURE_VERSION = "3.14.2"
MISE_MARKER = "\ue618 22.0.0"


def _fail(failures: list[str], message: str) -> None:
    failures.append(message)


def _render_right(
    env_overrides: dict[str, str],
    cwd: str,
    *,
    force: bool = False,
) -> subprocess.CompletedProcess[str]:
    omp = shutil.which("oh-my-posh")
    assert omp is not None  # guarded by caller
    cmd = [
        omp, "print", "right", "--config", THEME,
        "--shell", "zsh", "--plain", "--pwd", cwd,
    ]
    if force:
        cmd.append("--force")
    env = {
        **os.environ,
        # Explicitly empty unless overridden: never inherit a caller's value.
        "DOTSH_RUNTIMES": "",
        # Avoid reusing a stale session cache from earlier invocations.
        "OMP_CACHE_DISABLED": "1",
        "POSH_SESSION_ID": f"validate-{os.getpid()}-{secrets.token_hex(6)}",
        **env_overrides,
    }
    return subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=30)


def _render_checks(failures: list[str]) -> None:
    if shutil.which("oh-my-posh") is None:
        _fail(failures, "oh-my-posh not found on PATH; cannot run render checks")
        return

    # A) Forced render: every segment renders, so a missing/invalid template
    #    property surfaces as the template-error marker.
    try:
        proc = _render_right({}, ROOT, force=True)
    except subprocess.TimeoutExpired:
        _fail(failures, "forced render timed out")
        return
    output = proc.stdout + proc.stderr
    if proc.returncode != 0:
        _fail(failures, f"forced render exit {proc.returncode}: {output.strip()[:200]}")
    if TEMPLATE_ERROR in output:
        _fail(failures, "forced render emitted a template error")

    # B) Deterministic fixture: native version visible when DOTSH_RUNTIMES is
    #    empty, hidden (Mise marker visible) when it is set.
    with tempfile.TemporaryDirectory(prefix="omp-validate-") as tmp:
        fixture = pathlib.Path(tmp)
        (fixture / "Chart.yaml").write_text(
            "apiVersion: v2\nname: t\nversion: 0.1.0\n", encoding="utf-8"
        )
        bindir = fixture / "bin"
        bindir.mkdir()
        helm = bindir / "helm"
        helm.write_text("#!/bin/sh\necho 'v3.14.2'\n", encoding="utf-8")
        helm.chmod(0o755)
        base_env = {"PATH": f"{bindir}{os.pathsep}{os.environ.get('PATH', '')}"}

        try:
            visible = _render_right(
                {**base_env, "DOTSH_RUNTIMES": ""}, str(fixture)
            )
            hidden = _render_right(
                {**base_env, "DOTSH_RUNTIMES": MISE_MARKER}, str(fixture)
            )
        except subprocess.TimeoutExpired:
            _fail(failures, "fixture render timed out")
            return

        if TEMPLATE_ERROR in visible.stdout + visible.stderr:
            _fail(failures, "native fixture render emitted a template error")
        if FIXTURE_VERSION not in visible.stdout:
            _fail(
                failures,
                "native version not visible when DOTSH_RUNTIMES is empty: "
                f"{visible.stdout!r}",
            )
        if FIXTURE_VERSION in hidden.stdout:
            _fail(
                failures,
                "native version visible despite DOTSH_RUNTIMES being set: "
                f"{hidden.stdout!r}",
            )
        if "22.0.0" not in hidden.stdout:
            _fail(
                failures,
                "Mise marker not visible when DOTSH_RUNTIMES is set: "
                f"{hidden.stdout!r}",
            )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--render",
        action="store_true",
        help="additionally render the theme with oh-my-posh and assert output",
    )
    args = parser.parse_args()

    failures: list[str] = []

    with open(THEME, encoding="utf-8") as fh:
        theme = json.load(fh)
    with open(ICONS, encoding="utf-8") as fh:
        icons = json.load(fh)

    if theme.get("version") != 4:
        _fail(failures, f"theme version is {theme.get('version')!r}, expected 4")

    rprompt = next(
        (b for b in theme.get("blocks", []) if b.get("type") == "rprompt"), None
    )
    if rprompt is None:
        print("FAIL: no rprompt block found")
        return 1

    segments = rprompt.get("segments", [])
    types = [s.get("type") for s in segments]

    # 1. No duplicate segment types.
    seen: set[str] = set()
    for t in types:
        if t in seen:
            _fail(failures, f"duplicate segment type: {t}")
        seen.add(t)

    # 2. The exact expected segment set.
    actual = set(types)
    expected = FALLBACK | NON_FALLBACK
    missing = sorted(expected - actual)
    extra = sorted(actual - expected)
    if missing:
        _fail(failures, f"missing segments: {', '.join(missing)}")
    if extra:
        _fail(failures, f"unexpected segments: {', '.join(extra)}")

    # 3. Every fallback segment is guarded and context-displayed.
    for s in segments:
        t = s.get("type")
        if t not in FALLBACK:
            continue
        template = s.get("template", "")
        if GUARD not in template:
            _fail(failures, f"{t}: missing DOTSH_RUNTIMES guard in template")
        props = s.get("properties", {}) or {}
        if props.get("display_mode") != "context":
            _fail(
                failures,
                f"{t}: expected display_mode 'context', got {props.get('display_mode')!r}",
            )
        # 4. Icon cross-check against the shared catalog.
        icon = icons.get(t)
        if icon is None:
            _fail(failures, f"{t}: no icon in runtime-icons.json")
        elif icon not in template:
            _fail(failures, f"{t}: template does not contain its catalog icon")
        # 5. The template references the segment's actual version property.
        if t in SPECIAL_PROPERTY:
            prop = SPECIAL_PROPERTY[t]
            if prop not in template:
                _fail(failures, f"{t}: template should reference {prop}")
            if "{{ .Full }}" in template:
                _fail(failures, f"{t}: template should not reference .Full")
        elif "{{ .Full }}" not in template:
            _fail(failures, f"{t}: template should reference .Full")

    if args.render:
        _render_checks(failures)

    if failures:
        print("FAIL")
        for message in failures:
            print(f"  - {message}")
        return 1

    print(f"PASS: {len(types)} rprompt segments, "
          f"{len(FALLBACK)} native fallbacks, no duplicates")
    return 0


if __name__ == "__main__":
    sys.exit(main())
