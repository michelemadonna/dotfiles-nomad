_zsh_gen_comp() {
  local cmd="$1"
  local gen_cmd="$2"
  local bin_path="${commands[$cmd]}"
  local out_file="$ZSH_CUSTOM_COMP_DIR/_$cmd"

  [[ -z "$bin_path" ]] && return

  if [[ ! -s "$out_file" || "$bin_path" -nt "$out_file" ]]; then
    eval "$gen_cmd" >| "$out_file" 2>/dev/null
    if [[ -s "$out_file" ]]; then
      zcompile -U "$out_file" 2>/dev/null
    else
      rm -f "$out_file"
    fi
  fi
}


# ==============================================================================
# 4. CACHING NATIVO SU MTIME (-nt) & OH MY POSH (STREAMING 10->100 + PRE-WARM)
# ==============================================================================
_zsh_cached_eval() {
  local name="$1"
  local bin_path="${commands[$name]}"
  local cmd="$2"
  local cache_key="${3:-$name}"
  local cache_file="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/eval-${cache_key}.zsh"

  [[ -z "$bin_path" ]] && return

  if [[ ! -s "$cache_file" || "$bin_path" -nt "$cache_file" ]]; then
    mkdir -p "${cache_file:h}"
    eval "$cmd" >| "$cache_file" 2>/dev/null
    [[ -s "$cache_file" ]] && zcompile -U "$cache_file" 2>/dev/null
  fi

  [[ -s "$cache_file" ]] && source "$cache_file"
}


# ==============================================================================
# 7. AUTO-COMPILAZIONE BYTECODE (.zwc) IN BACKGROUND
# ==============================================================================
_zsh_auto_compile() {
  setopt local_options extended_glob null_glob
  local cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}"
  local zdot="${ZDOTDIR:-$HOME}"
  local f

  for f in     "$HOME/.zshenv"(.N)     "$zdot"/.{zshrc,zprofile,zlogin}(.N)     "$zdot/.zsh_plugins.zsh"(.N)     "$zdot"/.zcompdump*(^*.zwc)(.N)     "$cache_dir"/zsh/*(^*.zwc)(.N)     "$cache_dir"/zephyr/*(^*.zwc)(.N); do
    if [[ ! -f "${f}.zwc" || "$f" -nt "${f}.zwc" ]]; then
      zcompile -U "$f" 2>/dev/null
    fi
  done
}

  # ==============================================================================
# 3. ANTIDOTE (Caricamento Statico Zero-Runtime + Bootstrap Automatico)
# ==============================================================================
_antidote_load() {

	if [[ -n "$HOMEBREW_PREFIX" && -f "$HOMEBREW_PREFIX/opt/antidote/share/antidote/antidote.zsh" ]]; then
	  ANTIDOTE_BIN="$HOMEBREW_PREFIX/opt/antidote/share/antidote/antidote.zsh"
	else
	  ANTIDOTE_BIN="${ADOTDIR:-$HOME/.antidote}/antidote.zsh"
	  if [[ ! -f "$ANTIDOTE_BIN" ]]; then
	    mkdir -p "${ANTIDOTE_BIN:h}"
	    git clone --depth=1 https://github.com/mattmc3/antidote.git "${ANTIDOTE_BIN:h}" 2>/dev/null
	  fi
	fi

	zsh_plugins="${ZDOTDIR:-$HOME}/.zsh_plugins"
	if [[ ! -f "${zsh_plugins}.zsh" || "${zsh_plugins}.txt" -nt "${zsh_plugins}.zsh" ]]; then
	  if [[ -f "$ANTIDOTE_BIN" ]]; then
	    source "$ANTIDOTE_BIN"
	    antidote bundle <"${zsh_plugins}.txt" >|"${zsh_plugins}.zsh"
	    zcompile -U "${zsh_plugins}.zsh" 2>/dev/null
	  fi
	fi
	[[ -f "${zsh_plugins}.zsh" ]] && source "${zsh_plugins}.zsh"
}