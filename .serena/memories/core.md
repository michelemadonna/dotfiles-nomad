# Project map
- Portable Zsh dotfiles for macOS and apt-based Linux. `install.sh` clones or reuses the repository, generates `zsh/home/.zshenv` from `zsh/.zshenv.init`, and links it to `~/.zshenv`.
- Shell startup: `zsh/home/.zshrc`, reusable helpers: `zsh/helpers/`, local plugins: `zsh/dotsh.custom.plugins/`; app configuration in corresponding top-level directories.
- `docker-demo.sh` and `Dockerfile` provide an isolated demo; `mise/runtime-prompt/` and `docs/mise-runtime-prompt.md` contain Mise prompt integration.
- See `mem:tech_stack` for tools, `mem:suggested_commands` for entry points, `mem:conventions` for invariants, and `mem:task_completion` for verification.