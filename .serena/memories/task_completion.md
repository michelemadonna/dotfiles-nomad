# Verification
- Check installer syntax with `sh -n install.sh`; check changed Zsh scripts with `zsh -n <file>`.
- Run behavior-specific checks in an isolated HOME or Docker; the installer writes user configuration and can install software.
- Use a real terminal for interactive ZLE, completion, rendering, and startup behavior. Inspect the final diff and preserve existing changes.
- No general test-suite command was found in the README during onboarding.