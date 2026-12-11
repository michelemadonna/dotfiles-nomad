# Mise runtime prompt

Oh My Posh reads `DOTSH_RUNTIMES` in a single right-prompt segment. When it is
unset or empty, the theme falls back to its native language and CLI version
segments, including Node and Python virtual environments. When populated, the
Mise segment
shows only tools declared in a project's `mise.toml` or `.tool-versions`,
including from its subdirectories. Home and global configurations do not
enable it or add entries. Lazy and missing versions show their requested version.
The formatter normalizes aliases, groups runtimes and tools in alphabetical
order, and displays each runtime and version pair once. Leaving a project
drops its entries on the next environment refresh. Zsh still loads Mise after
the first drawing, so the first prompt can have an empty runtime segment.

| Mise version | Mode |
| --- | --- |
| 2026.12.2 or newer | Declared tools and explicit system runtime discovery |
| 2026.9.1 through 2026.12.1 | Declared tools |
| Older or absent | Native Oh My Posh language and CLI version segments provide the fallback |

The macOS/Linux installer enables the fragment when Mise and Oh My Posh are
selected. To update an existing checkout, run the usual installer or run
`sh mise/runtime-prompt/install.sh` from the checkout. The installer respects
`MISE_CONFIG_DIR` and uses Mise's normal plugin directory. Use
`sh mise/runtime-prompt/install.sh --disable` to remove its managed link.

## Other shells and Windows

Install the theme from `oh-my-posh/custom.omp.json`. Use the native Mise
activation for the shell. In Zsh, initialize Mise before Oh My Posh. In Bash,
load Oh My Posh and then Mise so Mise prepends its refresh to `PROMPT_COMMAND`.
Oh My Posh also needs ble.sh for the Bash right prompt. In PowerShell,
initialize Oh My Posh first and run `mise activate pwsh | Out-String |
Invoke-Expression` after it, so Mise's prompt wrapper can refresh the
environment before calling Oh My Posh. In Nushell, load Mise's generated
activation so the native environment hooks run before prompt rendering.

On Windows, copy `mise/runtime-prompt/plugin` to
`<Mise data directory>/plugins/dotsh-runtime-discovery` and copy
`mise/runtime-prompt/generated/discovery.toml` to
`<Mise config directory>/conf.d/dotsh-runtimes.toml`. Windows symlinks are
optional. When updating a manual installation, replace the plugin and the
fragment together. On older supported versions, copy the same plugin and use
`generated/managed.toml`, which uses the plugin to check the project scope.
The Mise directories respect `MISE_CONFIG_DIR` and `MISE_DATA_DIR`.

## Discovery and maintenance

The catalog covers the language and CLI segments in Oh My Posh v33.4.2,
plus the Azure Functions CLI version segment. Context providers such as
Docker contexts, Kubernetes namespaces, and cloud accounts stay in Oh My Posh.
The Mise segment shows only tools explicitly declared in a project configuration.
When it is empty, the native language and CLI version segments use their usual
context detection. Project markers such as `Dockerfile` do not independently
enable the Mise segment. Docker and kubectl client versions are shown in their
command tooltips instead of this segment.

The native fallback covers the language runtimes plus the CLI segments that
report a version (Bazel, Buf, CMake, GitVersion, Gradle, Helm, Maven, Nerdbank
GitVersioning, and similar). It intentionally omits context-only providers
(Firebase projects, Docker contexts, Kubernetes namespaces, cloud accounts) and
the Node package managers `npm`, `pnpm` and `yarn`, whose active tool is already
shown by the `node` segment's package-manager icon. The generic `language`
segment is also omitted because it needs an explicit per-project extension
mapping. The `unity` segment reads its version from a local project file and
only falls back to a short, bounded HTTP lookup for the C# version of Unity
releases newer than its built-in table.

For lazy or missing tools, the prompt shows the requested version from an offline
`mise ls --current --json` lookup. Tools without an icon show their name.
An explicit `system` selection remains eligible for discovery on `PATH`. The Mise
template passes the current directory and managed and system tool names to the
Lua hook as JSON. The hook checks for a project configuration before rendering
versions. For declared `system` tools it uses Mise 2026.12.2's Lua command runner to pass
version arguments directly to absolute executable paths, with a timeout. It uses a
shell wrapper for tools that report versions on stderr. A trusted project
explicitly listed in `MISE_TRUSTED_CONFIG_PATHS` can also supply a cataloged
local tool entry. Probe results are
cached by executable, context, and file metadata. A missing command, a failed
probe, a timeout, or an inaccessible cache never supplies a fabricated version.
Apple developer-tool launchers and Windows Store execution aliases are skipped.
Discovery is bounded by the fixed catalog. The generic `language` entry has
no arbitrary executable probe, and Unreal Editor has no automatic version
command. Unity uses its text project-version file. On Windows, version probes
accept native executables and cataloged Node entry points. Other wrappers
need a usable native executable or a Mise-managed version.

`runtime-icons.json` contains glyphs verified against Nerd Fonts v3.4.0.
`runtime-aliases.json` maps Mise and asdf identifiers to canonical names.
`runtime-discovery.json` defines paths, markers, and version commands.
The same catalog generates the Zsh runtime probes used by `mise use`.
They reuse matching system versions and write the exact version into the
project configuration. Flutter is detected from installed SDK metadata to
avoid running its bootstrap launcher during completion.
After editing them, regenerate the artifacts with Python 3.11 or newer:

```sh
python3 mise/runtime-prompt/generate.py
python3 mise/runtime-prompt/generate.py --check
```

The packaged TOML, Lua, and Zsh data are used directly at runtime. There is no
Python dependency, external JSON mapping lookup, or global Mise cache toggle.
The discovery plugin may launch a version probe during Mise evaluation on a
cache miss. Oh My Posh renders only the resulting string.
