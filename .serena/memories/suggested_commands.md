# Commands
- Installer help: `sh ./install.sh --help`. Interactive install: `sh ./install.sh`; non-interactive: `sh ./install.sh --non-interactive`; validated config: `sh ./install.sh --conf ./install.conf`. Installation changes the user environment.
- Docker demo: `./docker-demo.sh local` for this checkout, or `./docker-demo.sh remote [branch]` for a remote branch. These build images and start a container.
- Prompt integration: see `docs/mise-runtime-prompt.md`.