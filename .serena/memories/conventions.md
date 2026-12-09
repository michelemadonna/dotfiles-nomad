# Invariants
- Installer `--conf` values are data, validated against documented keys and allowed values; do not source the config as shell code.
- Preserve supported prompt choices (Oh My Posh or minimal), editor choices and platform-specific package-manager paths.
- Changes to generated Zsh startup configuration must account for the template `zsh/.zshenv.init` as well as generated runtime behavior.
- Antidote static bundle generation and compiled Zsh caches affect which changes are loaded.