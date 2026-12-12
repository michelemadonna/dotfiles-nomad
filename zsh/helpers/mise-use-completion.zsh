# Mise `use` TAB completion: propose only the runtimes and versions that mise
# has actually installed (including native-linked `mise link` installs). Every
# other subcommand, flag, and argument keeps the native `mise` completer.
#
# Sourced after deferred compinit (see zsh/home/.zshrc) so `compdef` is live and
# the native `_mise` completer is already registered for the `mise` command.

[[ ${DOTSH_USE_MISE:-true} == true ]] || return 0
(( $+commands[mise] )) || return 0

# The native completer stays available for every non-`use` completion. Mise
# installs its own `_mise` into zsh's site-functions directory.
(( $+functions[_mise] )) || autoload -Uz _mise

# Emit one `tool<TAB>version` line per installed, non-system runtime. Broken
# symlink installs and partial-version aliases (`21`, `latest`, ...) are already
# omitted by the native listing, which is the source of truth here.
#
# MISE_NO_CONFIG skips project/global config so a legacy runtime-discovery plugin
# (or any other config-driven hook) cannot trigger runtime probes here; the
# installs themselves still come from MISE_DATA_DIR, native-linked entries too.
_dotsh_mise_installed() {
  MISE_NO_CONFIG=1 MISE_OFFLINE=1 command mise ls --installed --quiet 2>/dev/null |
    awk 'NF >= 2 && $2 != "system" { print $1 "\t" $2 }'
}

_dotsh_mise_use_completion() {
  # Only `mise use` (or its `u` alias) is customized; everything else is native.
  [[ ${words[2]} == (use|u) ]] || { _mise "$@"; return }

  emulate -L zsh

  local -a value_flags=(-p --path -e --env -j --jobs --postinstall --tool-option \
    -C --cd -E --minimum-release-age --remove)
  local idx word
  local -i consuming=0

  # Walk the words between `use` and the cursor to detect whether the current
  # word is the value of a value-taking flag (e.g. `-p <PATH>`).
  for (( idx = 3; idx < CURRENT; idx++ )); do
    word=${words[idx]}
    if (( consuming )); then
      consuming=0
      continue
    fi
    [[ $word == -* && $word != *=* ]] &&
      (( ${value_flags[(I)$word]} )) && consuming=1
  done

  # A flag (typed now, or a pending flag value) belongs to the native completer.
  if (( consuming )) || [[ ${words[CURRENT]} == -* ]]; then
    _mise "$@"
    return
  fi

  local current=${words[CURRENT]} tool version line
  local -aU tools specs

  if [[ $current == *@* ]]; then
    # Complete only exact installed versions for the runtime before `@`.
    tool=${current%%@*}
    [[ -n $tool ]] || { _mise "$@"; return }
    while IFS=$'\t' read -r line version; do
      [[ $line == $tool && -n $version ]] && specs+=("$tool@$version")
    done < <(_dotsh_mise_installed)
  else
    # Complete installed runtime names, ending in `@` to continue to a version.
    while IFS=$'\t' read -r line version; do
      [[ $line == $current* && -n $version ]] && tools+=($line)
    done < <(_dotsh_mise_installed)
    specs=(${^tools}'@')
  fi

  (( $#specs )) || return 1
  compadd -Q -S '' -- "${specs[@]}"
}

# Override the native `mise` completer with our wrapper. By the time this file
# is sourced, `compdef` is the real function (compinit has run); if it is still
# the queueing shim or missing, fall back to the completion service map.
if (( $+functions[compdef] )); then
  compdef _dotsh_mise_use_completion mise
elif (( $+_comps )); then
  _comps[mise]=_dotsh_mise_use_completion
fi
