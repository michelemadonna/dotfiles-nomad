# Runtimes, UV and migration

Mise is optional. Dotfiles configures the shell; mise selects runtime versions;
language package managers install packages. Installing or updating dotfiles
does not replace your mise configuration or select runtime versions.

## Shells and agents

Interactive Zsh uses native mise activation when `DOTSH_USE_MISE=true` and
mise is available. It sets mise's native `MISE_ACTIVATE_SHIMS=false` for
the interactive shell, including when a user configuration enables shims.
Mise updates the environment as its hooks run. An
interactive child removes the shim directory inherited from its parent.
Native activation has a startup cost that depends on the host and its mise
configuration. Set `DOTSH_USE_MISE=false` to leave it inactive. The native
`--no-hook-env` option is intended for debugging and does not provide automatic
environment updates; `--shims` changes the resolution model. Neither is used
as a hidden performance workaround here.

In interactive Zsh, completion for `mise use` proposes only installed mise
tools and their installed versions, including external installations registered
with `mise link`. A runtime that exists only on the system PATH is not
suggested. Completion does not restrict a manually entered `mise use` command.

Non-interactive Zsh normally inherits its parent's environment without
activating mise or adding shims. When a standalone command needs a particular
environment, use native mise, for example:

```sh
mise exec python@3.13 -- python --version
mise exec -- zsh -c 'python --version'
```

`mise env` can print a one-time environment for a script. Treat its output as
potentially sensitive: it can include environment variable values. Neither a
one-time environment nor `mise exec` updates itself when the child changes
directory. Consult `mise exec --help`: depending on your mise settings, mise
may install missing versions. Install the desired versions deliberately first
if downloads are not wanted. With the installed mise version,
`MISE_EXEC_AUTO_INSTALL=false mise exec ...` disables automatic installation
for `mise exec`; check the help and settings of your installed version.

For dynamic resolution in a non-interactive Zsh, opt in explicitly:

```sh
DOTSH_MISE_SHIMS=1 zsh -c 'python --version'
```

This uses mise's native shims, not a dotfiles runtime wrapper. It requires mise
and its shims to be available. The setting affects the child, not its parent.
Agents and MCP servers inherit their environment by default; run a server via
`mise exec` when it needs a particular version, or opt into shims for a
non-interactive Zsh that must switch projects dynamically. Existing agent
optimizations are independent of mise.

The dotfiles installer supports macOS and apt-based Linux. Windows users must
configure their shell and paths separately; the Zsh integration and discovery
command should not be assumed to provide Windows support.

## Manual external-runtime discovery

Discovery is a manual operation; it is never run by shell startup or prompt
hooks. The standalone command requires Zsh. It checks versioned installations
from Homebrew, MacPorts on macOS, APT on Linux, rustup, uv, nvm, pyenv, rbenv,
SDKMAN, and Bun, and can inspect runtime executables found on `PATH`. Where a
recognized manager identifies the source, new Mise links include that source
in the version name, for example `python@3.12.2-brew`. If the source cannot be
identified, the proposed name uses the `-external` suffix. Existing Mise
versions without a source suffix are retained and reported as existing state;
the command does not migrate or replace them.

The implemented runtime catalog is Python, Node.js, Ruby, Java, Go, Lua, Rust,
and Bun. Provider support is layout-specific: for example, uv provides Python
and nvm provides Node.js; APT, MacPorts, and the usual Bun installer commonly
use mutable paths and are therefore reported rather than linked.

The command resolves manager links to their installation roots and checks the
runtime's reported version before proposing a link. It links only roots tied
to a specific version and with a layout that Mise can use. System package
manager paths that may change version in place, ambiguous sources, unverified
versions, and unsupported layouts are reported without being linked. A
`-external` suffix identifies unknown provenance; it does not waive these
checks. A successful `mise link` registers a runtime for Mise but does not
select it in a project. Use `mise use` to select the linked version.

```sh
"$DOTFILES_DIR/mise/runtime-link/dotsh-runtime-link"
"$DOTFILES_DIR/mise/runtime-link/dotsh-runtime-link" --runtime python --dry-run
"$DOTFILES_DIR/mise/runtime-link/dotsh-runtime-link" --runtime node --json
"$DOTFILES_DIR/mise/runtime-link/dotsh-runtime-link" --runtime node --dry-run --json
"$DOTFILES_DIR/mise/runtime-link/dotsh-runtime-link" --runtime node --link
```

The default and `--dry-run` are read-only. `--link` explicitly registers
eligible candidates using native `mise link`; it does not select them. The
detected source becomes part of the Mise version name (`-brew`, `-macports`,
`-apt`, `-rustup`, `-uv`, `-nvm`, `-pyenv`, `-rbenv`, `-sdkman`, `-bun`, or
`-external`). Homebrew, MacPorts, and APT discovery is limited to the matching
operating system. For APT and MacPorts, a system path that does not identify a
version-specific installation is reported because package upgrades may replace
its contents in place. PATH discovery resolves the executable to its real
location and uses `-external` when no supported manager owns it.

The legacy discovery and probe catalogs contain more tools than this linker can
verify. The following entries are **not yet supported** for linking; this does
not mean they are inherently incompatible with Mise:
`angular`, `argocd`, `aspire`, `aurelia`, `azfunc`, `bazel`, `buf`, `clang`,
`clojure`, `cmake`, `crystal`, `dart`, `deno`, `docker`, `dotnet`, `elixir`,
`firebase`, `flang`, `flutter`, `fortran`, `gfortran`, `ghc`, `gitversion`,
`gpgagent`, `gradle`, `haskell`, `haxe`, `helm`, `ifx`, `julia`, `kotlin`,
`kubectl`, `language`, `luajit`, `mojo`, `mvn`, `nbgv`, `nim`, `nix-shell`,
`npm`, `npm:typescript`, `nx`, `ocaml`, `perl`, `php`, `pnpm`, `quasar`,
`r`, `react`, `scala`, `sshagent`, `svelte`, `swift`, `talosctl`,
`taskwarrior`, `tauri`, `terraform`, `timewarrior`, `ui5tooling`, `umbraco`,
`unity`, `uno`, `unreal`, `v`, `vala`, `xmake`, `yarn`, `zig`, and `zvm`.
Aliases in the old catalog refer to their corresponding runtime entry.

Stale and conflicting registrations are reported, not replaced or deleted.
Version probes have no per-command timeout, and the command does not verify
every companion executable or runtime architecture. A candidate is not proof
that the corresponding Mise backend can execute it on every platform; test
the linked runtime with `mise exec` before relying on it. JSON output contains
one record per candidate. A record with `status: link` also carries a
shell-quoted `command` field showing the exact `mise link` invocation proposed
by `--link`. The field is included in `--json` and `--dry-run --json`; treat
the command as data to inspect before executing it.

## Runtime display

When `DOTSH_RUNTIMES` is empty, the bundled Oh My Posh theme uses its native,
context-sensitive runtime segments. They can display system and mise-managed
executables without a dotfiles runtime scanner. The theme still accepts the
existing `DOTSH_RUNTIMES` value, but this refactoring does **not** populate it
independently of mise. Existing legacy fragments can continue to set it until
they are migrated. Native segments and the old combined segment are not
identical: their visibility depends on Oh My Posh's project-context rules.

## UV and Python

`uv/uv.toml` contains the following opt-in user configuration:

```toml
python-preference = "only-system"
python-downloads = "never"
```

When UV is already installed, the installer copies these defaults to the user
configuration directory only if `uv.toml` is absent and `UV_CONFIG_FILE` is
unset. It does **not** overwrite or merge a user's UV configuration. If UV is
installed later, add the settings to your user UV configuration after checking
its existing contents. The repository copy alone is not a global
configuration. UV treats Python installations from external version managers,
including mise, as system interpreters; `only-system` does not mean “mise
only”. These settings prevent UV-managed Python downloads; install a missing
interpreter with mise or supply another compatible system interpreter.

For deterministic selection, install Python first and resolve its actual
executable instead of assuming a platform-specific installation layout:

```sh
mise install python@3.13
PYTHON="$(mise which --tool python@3.13 python3)"
uv tool install --python "$PYTHON" package-name
uvx --python "$PYTHON" package-name
uv run --python "$PYTHON" script.py
uv venv --python "$PYTHON"
uv sync --python "$PYTHON"
```

For an existing project environment, inspect its interpreter as well: selecting
a Python for a command does not by itself guarantee that every existing
environment or installed tool has been migrated.

The executable name depends on the installation: for example, some linked
Homebrew Python installations provide `python3` but not `python`. On Windows,
for PowerShell, try `$python = mise which --tool python@3.13 python` and pass
`--python $python`; confirm the resolved executable exists on your platform.
Alternatively, `mise exec python@3.13 -- uv tool install --python python3.13
package-name` uses the child environment. Executable-name lookup depends on
PATH ordering, so use an absolute path for deterministic selection.

UV tool executables are exposed through UV's configured bin directory; use
`uv tool dir --bin` to inspect it. `UV_TOOL_BIN_DIR`, `XDG_BIN_HOME`, and
`XDG_DATA_HOME` can change its location. Python tools normally use their own
virtual environment, but that environment still
depends on the Python installation from which it was created. Native
executables, scripts with absolute shebangs, and `/usr/bin/env` scripts have
different dependencies; other language tools may need an appropriate runtime
on PATH, `mise exec`, or explicit shim mode.
This applies equally to npm, pnpm, Yarn, Bun, Cargo, Go tools, RubyGems,
Bundler, Maven, Gradle and .NET tools: their package managers retain ownership
of packages, and their executables do not all have the same interpreter or
runtime requirements.

Before removing or upgrading any Python installation, inspect
`uv tool list --show-paths`, the tool environments' `pyvenv.cfg` and Python
symlinks, and project `.venv` directories. Retain the old interpreter until
affected environments have been recreated and verified. For a tool, inspect
its saved installation options and use the appropriate `uv tool install
--force --python ...` or `uv tool upgrade --python ...` for that tool; verify
the result before deleting anything. Recreate project virtual environments
using their project-specific dependency instructions. Neither a mise upgrade
nor a Homebrew upgrade automatically migrates existing virtual environments.

## Legacy migration

Back up and inspect configuration before changing it. The old integration may
have installed a `conf.d/dotsh-runtimes.toml` fragment, a
`dotsh-runtime-discovery` mise plugin, cached activation files, and
`dotsh-mise/system` proxy installations. Existing UV tools, virtual environments
or other programs may refer to those paths. Do not remove a runtime or proxy
until its dependents have been identified and migrated.

An older installation may have linked the entire mise configuration directory
to this checkout. In that case, edits to `mise/config.toml` in the checkout
also affect your live configuration. The installer reports such a link and
other legacy artifacts but does not replace the link or migrate its contents
automatically.

The old `mise/runtime-prompt/install.sh --disable` removes only the fragment
symlink it created itself and resolves to this checkout's
`generated/managed.toml` or `generated/discovery.toml`. It deliberately leaves
the `dotsh-runtime-discovery` plugin link in place: a copied fragment, or a
fragment owned by another checkout, may still depend on it. A matching name is
not proof of ownership. Verify the link target first — a fragment or plugin
pointing at *this* checkout's `mise/runtime-prompt/generated/…` or
`mise/runtime-prompt/plugin` is verified managed; anything else is unknown and
must be inspected and backed up before you unlink it manually. Do not remove a
copied fragment, an unrelated plugin, a runtime, or user configuration. Remove
old `DOTSH_MISE_SYSTEM_*` entries, lazy-bin settings, and associated PATH
directives only after checking the relevant configuration is yours and its
dependents have migrated. Use native mise selection or leave an incompatible
runtime on the ordinary system PATH.

A safe order preserves the selected runtimes throughout:

```sh
# 1. Inspect and back up. This step creates files under $HOME; it changes no
#    Mise state. mktemp -d always produces a new empty directory, so an earlier
#    backup is never merged into or overwritten.
mise_config=${MISE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mise}
mise_data=${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}
readlink "$mise_config"
ls -l "$mise_config/conf.d" "$mise_data/plugins"
mise_backup=$(mktemp -d "$HOME/mise-config-backup.XXXXXX")
cp -Rp "$mise_config/." "$mise_backup/"
printf 'Backup written to %s\n' "$mise_backup"
mise ls --installed

# 2. Register the same external installation natively, then verify the new
#    link itself. `mise exec -- java` is not proof: an inherited PATH may still
#    supply the old proxy. MISE_NO_CONFIG=1 ignores the current directory's
#    config and conf.d, so only the explicit version is consulted.
"$DOTFILES_DIR/mise/runtime-link/dotsh-runtime-link" --runtime java
"$DOTFILES_DIR/mise/runtime-link/dotsh-runtime-link" --runtime java --link
mise_tool=java@21.0.12.1  # example; substitute the exact version you linked
MISE_NO_CONFIG=1 MISE_AUTO_INSTALL=false mise where "$mise_tool"
java_bin=$(MISE_NO_CONFIG=1 MISE_AUTO_INSTALL=false mise which --tool "$mise_tool" java)
"$java_bin" -version

# 3. Only after step 2 verifies, simplify the configuration and remove the
#    fragment link this integration owns. Proxy directories and runtimes stay,
#    and the plugin link is left for manual review.
sh "$DOTFILES_DIR/mise/runtime-prompt/install.sh" --disable
```

The backup is a new, empty directory whose path `printf` prints. The copy keeps
symlinks and other entries inside the configuration tree instead of following
them, and the source is only read. The backup therefore does not contain copies
of symlink targets outside the tree; back those up separately if needed.
Record the printed path and keep it until the migration has been verified.

In step 2, `java@21.0.12.1` is illustrative: substitute the exact version and
root reported by the discovery command. `mise where` and `mise which` only look
up what is registered; a missing version is reported as an error rather than
downloaded, and `MISE_AUTO_INSTALL=false` keeps any command that could install
from doing so silently.

`mise link` registers the version-specific target, not a copy, and that target
does **not** follow Homebrew upgrades: when `brew upgrade` replaces the Cellar
directory the registered link can go stale or dangle. Re-run the discovery
command after upgrades and update the pin deliberately. Repeat `--runtime ruby`,
`--runtime python` and so on for every legacy proxy entry, and keep
`mise/config.toml` pinned to the versions you actually retain. Do not delete
`dotsh-mise/system` or any `mise installs` entry until `uv tool list
--show-paths`, each tool environment's `pyvenv.cfg`, and project `.venv`
directories no longer reference it.

On mise 2026.12.2, an existing Homebrew `opt/ruby/bin` PATH entry can resolve
to the same directory as a linked Ruby. The native activation hook may then
omit the linked bin directory as a duplicate and use the mutable `opt` entry.
After a Homebrew upgrade, the effective Ruby can therefore differ from the
pinned version. Check `command -v ruby`, `ruby --version`, and the linked target
after upgrades; a version-specific link is not a permanent copy.

Existing installations generate `zsh/home/.zshenv` from the repository
template. Re-run the installer to regenerate it while retaining supported
preferences; review its output and backups first. Stale Zsh compiled files can
continue to load older code; rebuild the shell's caches after migration.

External runtime links are not copies. Keep their version-specific targets
installed, particularly across Homebrew upgrades. Inspect and resolve stale
links explicitly with native mise commands; never assume a virtual environment
will follow a changed link. Inspect `mise ls --installed` and the relevant
installation's link target before making changes. Once a stale entry is
positively identified as a link and its dependents have migrated,
`mise uninstall node@24.12.0` removes that mise registration; replace the
example with the exact installed version and review `mise uninstall --help`
first. Do not use this command on an installation you intend to retain.

Linking does not select a runtime. To select a linked version deliberately,
use a command such as `mise use node@24.12.0` in the intended project, with
the actual version substituted. `mise use` writes configuration, so check the
target directory and `mise use --help` first.
