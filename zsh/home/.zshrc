if [[ -f ${HOME}/.dotsh-zprof-enabled ]]; then
  zmodload zsh/zprof
fi
builtin source "$DOTFILES_DIR/zsh/helpers/helpers.zsh" || return

# Passa l'opzione a Lig prima che avvii la shell nel suo PTY.
if [[ -o interactive && -z ${LIG_DISABLE-} ]]; then
  export LIG_NO_SCROLL=1
fi

# >>> lig pre >>>
eval "$("/Users/michele/.local/bin/lig" init zsh pre)"
# <<< lig pre <<<

# Lig può ripristinare tutte le righe dopo una pulizia dell'area visibile.
if [[ -o interactive && -t 1 && ${TERM-} != dumb &&
      -z ${LIG_DISABLE-} && -n ${LIG_TTY-} && $LIG_TTY == "$TTY" &&
      ${LIG_PID-} == "$PPID" ]] &&
   (( ! ${+_dotsh_lig_viewport_initialized} && ! ${+_lig_loaded} )); then
  builtin print -rn -- $'\e[2J\e[H'
  typeset -g _dotsh_lig_viewport_initialized=1
fi

# ==============================================================================
# 0. RILEVAMENTO RAPIDO PIATTAFORMA & PERCORSI (Zero Subshell)
# ==============================================================================
if [[ -d "/opt/homebrew" ]]; then
  HOMEBREW_PREFIX="/opt/homebrew"
elif [[ -d "/home/linuxbrew/.linuxbrew" ]]; then
  HOMEBREW_PREFIX="/home/linuxbrew/.linuxbrew"
elif [[ -d "$HOME/.linuxbrew" ]]; then
  HOMEBREW_PREFIX="$HOME/.linuxbrew"
elif [[ -d "/usr/local" ]]; then
  HOMEBREW_PREFIX="/usr/local"
fi

# MacPorts fpath (solo macOS)
if [[ "$OSTYPE" == "darwin"* ]] && [[ -d "/opt/local/share/zsh/site-functions" ]]; then
  fpath=(/opt/local/share/zsh/site-functions $fpath)
fi

# ==============================================================================
# 1. COMPLETAMENTI CUSTOM GENERATI DA BINARI (Auto-rigenerazione su mtime -nt)
# ==============================================================================
# Shared cache root for Mise, completions and other Zsh plugins.
ZSH_CACHE_DIR=${ZSH_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/zsh}
ZSH_CUSTOM_COMP_DIR="$ZSH_CACHE_DIR/completions"
[[ -d "$ZSH_CUSTOM_COMP_DIR" ]] || mkdir -p "$ZSH_CUSTOM_COMP_DIR"
fpath=("$ZSH_CUSTOM_COMP_DIR" $fpath)



_zsh_gen_comp docker  "docker completion zsh"
_zsh_gen_comp kubectl "kubectl completion zsh"
#_zsh_gen_comp helm    "helm completion zsh"
#_zsh_gen_comp gh      "gh completion -s zsh"
#_zsh_gen_comp uv      "uv generate-shell-completion zsh"
#_zsh_gen_comp rustup  "rustup completions zsh"

# ==============================================================================
# 2. CONFIGURAZIONE MODULI ZEPHYR & OH-MY-ZSH SSH-AGENT
# ==============================================================================
# Cache results produced by completion functions under the shared cache root.
zstyle ':completion:*' use-cache yes
zstyle ':completion:*' cache-path "$ZSH_CACHE_DIR/zcompcache"
# Reuse Zephyr's completion dump and audit it only when the cache expires or
# the completion search path changes.
zstyle ':zephyr:plugin:completion' use-cache yes
zstyle ':zephyr:plugin:color' use-cache yes
zstyle ':zephyr:plugin:completion' use-cache 'yes'
zstyle ':zephyr:plugin:editor' key-bindings 'emacs'

# Configurazione plugin ssh-agent (Oh My Zsh)
if [[ $DOTSH_SSH_ASKPASS_REQUIRE == true ]]; then
  export SSH_ASKPASS_REQUIRE=force
fi

# lazy yes: chiede passphrase solo on-demand per chiavi NON nel Portachiavi
if [[ $DOTSH_SSH_LOAD_KEY == true ]]; then
  zstyle :omz:plugins:ssh-agent lazy no
else  
  zstyle :omz:plugins:ssh-agent lazy yes
fi
# Avvia l'agente SSH (veloce ~2ms, non chiede passphrase se non specifichi identities)
zstyle :omz:plugins:ssh-agent agent-forwarding yes
zstyle :omz:plugins:ssh-agent quiet yes
zstyle :omz:plugins:ssh-agent honor-existing yes
[[ "$OSTYPE" == "darwin"* ]] && zstyle :omz:plugins:ssh-agent helper macos

# Completion styles
# Matching
#zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'm:{a-zA-Z}={A-Za-z} r:|[-_.]=* r:|=*' DA VERIFICARE
# Menu
zstyle ':completion:*' show-ambiguity '1;38;5;214'
# Groups
zstyle ':completion:*' group-order directories files
zstyle ':completion:*' list-grouped false
# Colors
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
# Files and directories
zstyle ':completion:*' list-dirs-first true
# Editors and file viewers
zstyle ":completion:*:*:(bat|micro|nano|vim|${EDITOR:t}):*" file-sort modification
# Options
zstyle ':completion:*:options' list-colors '=--*=38;5;81' '=-*=38;5;114'


_antidote_load

# Fissa nuovamente i percorsi prioritari in testa dopo i moduli Zephyr
typeset -U path PATH
path=("./local/bin" "$HOME/.local/bin" $path)
[[ "$OSTYPE" == "darwin"* && -d "/opt/local/bin" ]] && path=($path "/opt/local/bin" "/opt/local/sbin")
export PATH
fpath=("$ZSH_CUSTOM_COMP_DIR" $fpath)


(( $+commands[docker-machine] )) && _zsh_cached_eval docker-machine "docker-machine env"

# Oh My Posh: timeout di 10 ms al primo render, 100 ms ai successivi.
if [[ ${DOTSH_PROMPT:-} == ohmyposh ]] && (( $+commands[oh-my-posh] )); then
  export POSH_STREAMING=10
  if [[ -f $DOTSH_OH_MY_POSH_CONFIG ]]; then
      if [[ -o interactive ]]; then
        (
          setopt local_options no_monitor no_notify
          oh-my-posh print primary --config "$DOTSH_OH_MY_POSH_CONFIG" >/dev/null 2>&1 &!
        )
      fi

      _zsh_cached_eval oh-my-posh "oh-my-posh init zsh --config '$DOTSH_OH_MY_POSH_CONFIG'" oh-my-posh-streaming-10
      if [[ -o interactive && ${_omp_enable_streaming:-0} == 1 ]]; then
        # Oh My Posh registra il suo precmd durante init. Questo hook gira dopo.
        autoload -Uz add-zsh-hook
        _dotsh_omp_use_steady_timeout() {
          export POSH_STREAMING=100
          add-zsh-hook -d precmd _dotsh_omp_use_steady_timeout
        }
        add-zsh-hook precmd _dotsh_omp_use_steady_timeout
      fi
      () {
        local render=${functions[_omp_render_tooltip]-}
        local restore=${functions[_omp_restore_rprompt]-}
        local render_lookup='_omp_tooltip_command="$tooltip_command"'
        local restore_lookup='_omp_tooltip_command="$current_command"'
        [[ $render == *"$render_lookup"*'RPROMPT=$tooltip'* &&
           $restore == *"$restore_lookup"*'RPROMPT=$(_omp_get_prompt tooltip --command="$current_command")'* ]] || return 0

        # Memorizza solo il comando del tooltip effettivamente visibile.
        _dotsh_omp_update_tooltip() {
          local tooltip=$(_omp_get_prompt tooltip --command="$1")
          if [[ -n $tooltip ]]; then
            _omp_tooltip_command=$1
            RPROMPT=$tooltip
          elif [[ -n $_omp_tooltip_command ]]; then
            _omp_tooltip_command=
            RPROMPT=$(_omp_get_prompt right)
          else
            return 0
          fi
          zle .reset-prompt
        }

        functions[_omp_render_tooltip]="${render%%"$render_lookup"*}_dotsh_omp_update_tooltip \"\$tooltip_command\""
        functions[_omp_restore_rprompt]="${restore%%"$restore_lookup"*}_dotsh_omp_update_tooltip \"\$current_command\""
      }
  fi
fi

# Mise: attivazione, completamenti e compatibilità asdf dopo il primo prompt.
if [[ ${DOTSH_USE_MISE:-true} == true ]] && (( $+commands[mise] )); then
  _zsh_load_mise() {
    (( ${_zsh_mise_loaded:-0} )) && return 0
    builtin source "$DOTFILES_DIR/zsh/dotsh.custom.plugins/dotsh-mise.plugin.zsh" || return
    typeset -gi _zsh_mise_loaded=1
    if (( _DOTSH_MISE_CONTEXT_ACTIVE )); then
      _dotsh_mise_precmd_hook
    fi
  }
  if (( $+functions[zsh-defer] )); then
    zsh-defer -m -p -t 0.01 _zsh_load_mise
  else
    _zsh_load_mise
  fi
fi



# ==============================================================================
# 5. OTTIMIZZAZIONE & KEYBINDINGS PLUGIN
# ==============================================================================
ZSH_AUTOSUGGEST_USE_ASYNC=1
ZSH_AUTOSUGGEST_MANUAL_REBIND=1
ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE=20
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
# 1. Evita il bug di ZLE che cancella LPROMPT/RPROMPT quando premi Backspace con ghost text attivo
ZSH_AUTOSUGGEST_CLEAR_WIDGETS+=(backward-delete-char delete-char)
# Bracketed paste on: multi-line pastes do NOT auto-run
set zle_bracketed_paste
ZSH_AUTOSUGGEST_CLEAR_WIDGETS+=(bracketed-paste)

_zsh_bind_deferred_keys() {

  bindkey '^[[A' history-substring-search-up
  bindkey '^[[B' history-substring-search-down
  [[ -n "$terminfo[kcuu1]" ]] && bindkey "$terminfo[kcuu1]" history-substring-search-up
  [[ -n "$terminfo[kcud1]" ]] && bindkey "$terminfo[kcud1]" history-substring-search-down
}
(( $+functions[zsh-defer] )) && zsh-defer -t 0.02 _zsh_bind_deferred_keys || _zsh_bind_deferred_keys

# ==============================================================================
# 5. LAYOUT TERMINALE: PROMPT IN BASSO + CHIAVI SSH SUBITO SOPRA (100% BUILTIN)
# ==============================================================================
if [[ -o interactive ]]; then
  zmodload -F zsh/terminfo +b:echoti 2>/dev/null
  autoload -Uz add-zsh-hook

  _zsh_bottom_prompt() {
    [[ -t 1 && ${TERM-} != dumb ]] && (( LINES > 0 )) || return 0
    echoti cup $((LINES - 1)) 0 2>/dev/null || return 0

    # Registra il prompt sullo stesso PTY dopo lo spostamento del cursore.
    if [[ -z ${LIG_DISABLE-} && -n ${LIG_TTY-} && $LIG_TTY == "$TTY" &&
          ${LIG_PID-} == "$PPID" ]]; then
      builtin print -rn -- $'\e]6973;C;'"${PWD//[$'\a\e']/}"$'\a'
    fi
    return 0
  }

  _zsh_startup_ssh_banner() {
    # Si auto-rimuove subito dopo la prima esecuzione
    add-zsh-hook -d precmd _zsh_startup_ssh_banner

    local -a output_lines

    # --- A. FASTFETCH ---
    if (( $+commands[fastfetch] )) && _dotsh_show_fastfetch; then
      local _ff_out
      _ff_out="$(fastfetch --pipe false 2>/dev/null)"
      if [[ -n "$_ff_out" ]]; then
        while [[ "$_ff_out" == *$'\n' ]]; do
          _ff_out="${_ff_out%$'\n'}"
        done
        output_lines+=("${(f)_ff_out}")
        output_lines+=("")
      fi
    fi

    if (( $+commands[ssh-add] )) && [[ $DOTSH_SSH_LOAD_KEY == true || $DOTSH_SSH_SHOW_KEY == true ]]; then
      if [[ -z "${SSH_AUTH_SOCK:-}" ]] && (( $+functions[_start_agent] )); then
        _start_agent
      fi
    fi

    if [[ $DOTSH_SSH_SHOW_KEY == true ]]; then
      output_lines+=("🔑 Chiavi SSH attive:")
    fi

    if (( $+commands[ssh-add] )) && [[ $DOTSH_SSH_LOAD_KEY == true || $DOTSH_SSH_SHOW_KEY == true ]]; then
      typeset -A _ssh_pub_comments
      local _pub _fp _loaded_keys _line _label _cfg _id _content _priv
      local -a _parts _pub_files _priv_files

      # 1. Raccoglie tutti i .pub standard in ~/.ssh (e sottocartelle di 1 livello)
      _pub_files=("$HOME"/.ssh/*.pub(N) "$HOME"/.ssh/*/*.pub(N))

      # 2. Estrae eventuali IdentityFile dichiarati in ~/.ssh/config (e config.d/*)
      local _identity_line='^[[:blank:]]*([^[:blank:]=]+)([[:blank:]]*=[[:blank:]]*|[[:blank:]]+)(.*)$'
      local MATCH MBEGIN MEND
      local -a match mbegin mend
      for _cfg in "$HOME"/.ssh/config(N) "$HOME"/.ssh/config.d/*(N); do
        [[ -f "$_cfg" && -r "$_cfg" ]] || continue
        while IFS= read -r _line || [[ -n "$_line" ]]; do
          [[ $_line =~ $_identity_line && ${(L)match[1]} == identityfile ]] || continue
          _parts=("${(@Z:C:)match[3]}")
          _id=${(Q)_parts[1]}
          [[ -n "$_id" && "$_id" != none ]] || continue
          [[ "$_id" != '~/'* ]] || _id="$HOME/${_id#\~/}"
          [[ -f "$_id.pub" ]] && _pub_files+=("$_id.pub")
        done < "$_cfg"
      done
      typeset -U _pub_files

      if [[ $DOTSH_SSH_LOAD_KEY == true && -z ${SSH_CLIENT-} && -z ${SSH_CONNECTION-} ]]; then
        if [[ $OSTYPE == darwin* ]]; then
          ssh-add --apple-load-keychain &>/dev/null
        else
          for _pub in "${_pub_files[@]}"; do
            _priv="${_pub%.pub}"
            [[ -f "$_priv" ]] && _priv_files+=("$_priv")
          done
          typeset -U _priv_files
          if (( ${#_priv_files} > 0 )); then
            SSH_ASKPASS_REQUIRE=${SSH_ASKPASS_REQUIRE:-never} setsid ssh-add "${_priv_files[@]}" </dev/null &>/dev/null
          fi
        fi
      fi

      if [[ $DOTSH_SSH_SHOW_KEY == true ]]; then
        # 4. Mappa fingerprint -> commento reale per ogni file .pub trovato
        for _pub in "${_pub_files[@]}"; do
          _parts=(${="$(ssh-keygen -lf "$_pub" 2>/dev/null)"})
          _fp="${_parts[2]}"
          _content="$(<"$_pub")"
          _parts=(${=_content})
          if [[ -n "$_fp" && ${#_parts} -ge 3 ]]; then
            _ssh_pub_comments[$_fp]="${(j: :)_parts[3,-1]}"
          fi
        done

        # 5. Legge le chiavi effettivamente attive nell'agente e formatta l'output
        _loaded_keys="$(ssh-add -l 2>/dev/null)"
        if [[ $? -eq 0 && -n "$_loaded_keys" ]]; then
          for _line in ${(f)_loaded_keys}; do
            _parts=(${=_line})
            _fp="${_parts[2]}"
            _label="${_ssh_pub_comments[$_fp]:-${(j: :)_parts[3,-2]}}"
            output_lines+=("  • ${_fp} ${_parts[-1]} — %F{cyan}%B${_label}%b%f")
          done
        else
          output_lines+=("  %F{242}(nessuna chiave attiva)%f")
        fi
      fi
    elif [[ $DOTSH_SSH_SHOW_KEY == true ]]; then
      output_lines+=("  %F{red}(ssh-add non trovato)%f")
    fi

    (( ${#output_lines} )) || return 0

    # Posiziona in basso, stampa le righe + 1 riga vuota; subito dopo Oh My Posh disegna il prompt
    echoti cup $((LINES - 1)) 0 2>/dev/null
    print -P -l -- "${output_lines[@]}" ""
  }

  # Esegue PRIMA il banner (una sola volta), poi ancora il prompt in basso
  add-zsh-hook precmd _zsh_startup_ssh_banner
  add-zsh-hook precmd _zsh_bottom_prompt
fi


# Some miscellaneous aliases and functions for Zsh.
alias _dig=dogggo _ping=gping _hex=hexyl _curl=http _ps=procs _top=btop
alias _ls='command ls' nodejs='node'
(( $+commands[python3] )) && alias python='command python3'

# Disable spelling correction for command names and arguments.
unsetopt CORRECT CORRECT_ALL

# GPG / PINENTRY
[[ -t 0 && -n $TTY ]] && export GPG_TTY=$TTY

## Long running processes should return time after they complete. Specified
## in seconds.
REPORTTIME=${REPORTTIME:-2}
TIMEFMT="%U user %S system %P cpu %*Es total"

# >>> lig post >>>
eval "$("/Users/michele/.local/bin/lig" init zsh post)"
# <<< lig post <<<

(( $+functions[zsh-defer] )) && zsh-defer _zsh_auto_compile || _zsh_auto_compile

if [[ -f ${HOME}/.dotsh-zprof-enabled ]]; then
  zprof
fi
