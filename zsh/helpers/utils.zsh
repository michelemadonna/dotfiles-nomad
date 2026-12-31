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
# 4. GENERATED SHELL HOOK CACHE (REFRESH WHEN THE EXECUTABLE IS NEWER)
# ==============================================================================
_zsh_cached_eval() {
    emulate -L zsh

    local name="$1"
    local cmd="$2"
    local cache_key="${3:-$name}"
    local cache_mode="${4:-static}"

    local bin_path="${commands[$name]}"
    [[ -n "$bin_path" ]] || return 1

    local cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/cached-eval"
    local cache_file="$cache_dir/${cache_key}.zsh"
    local state_file="${cache_file}.state"
    local cache_state=""
    local tmp_file
    local refresh=0

    # Environment-dependent initialization.
    if [[ "$cache_mode" == environment ]]; then
        cache_state="${(F)@:-}"
        cache_state="$bin_path
		$cmd
		$ZSH_VERSION
		$OSTYPE
		$CPUTYPE
		$PATH
		${XDG_CONFIG_HOME:-}
		${XDG_DATA_HOME:-}
		${XDG_CACHE_HOME:-}
		${XDG_STATE_HOME:-}
		${XDG_BIN_HOME:-}
		${DOTSH_INTEL_PACKAGE_MANAGER:-}
		${MISE_DATA_DIR:-}
		${MISE_CONFIG_DIR:-}
		${MISE_CACHE_DIR:-}
		${MISE_ACTIVATE_SHIMS:-}
		${HOMEBREW_PREFIX:-}"

        if [[ ! -f "$state_file" ||
              "$(<"$state_file")" != "$cache_state" ]]; then
            refresh=1
        fi
    fi

    if [[ ! -s "$cache_file" ||
          "$bin_path" -nt "$cache_file" ]]; then
        refresh=1
    fi

    if (( refresh )); then
        mkdir -p "$cache_dir" || return 1

        tmp_file="${cache_file}.$$.tmp"

        if eval "$cmd" >| "$tmp_file" && [[ -s "$tmp_file" ]]; then
            command rm -f "${cache_file}.zwc"
            command mv -f "$tmp_file" "$cache_file" || return 1

            if [[ "$cache_mode" == environment ]]; then
                print -r -- "$cache_state" >| "$state_file"
            fi

            zcompile -U "$cache_file" 2>/dev/null
        else
            command rm -f "$tmp_file"
            return 1
        fi
    fi

    builtin source "$cache_file"
}


# ==============================================================================
# 7. AUTOMATIC BACKGROUND BYTECODE COMPILATION (.zwc)
# ==============================================================================
_zsh_auto_compile() {
	setopt local_options extended_glob null_glob
	local cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}"
	local zdot="${ZDOTDIR:-$HOME}"
	local f

	for f in \
		"$HOME/.zshenv"(.N) \
		"$zdot"/.{zshrc,zprofile,zlogin,agents_profile,dev_env}(.N) \
		"$zdot"/../**/*.zsh(.DN) \
		"$cache_dir"/zsh/**/*.zsh(.DN) \
		"$ANTIDOTE_HOME"/**/*.zsh(.DN)
	do
		if [[ ! -f "${f}.zwc" || "$f" -nt "${f}.zwc" ]]; then
			zcompile -U "$f" 2>/dev/null
		fi
	done
}

_dotsh_fastfetch_skip_parent() {
	case ${1:l} in
		*zed*|*code*|*micro*|*nvim*|*vim*|*idea*|\
		*clion*|*goland*|*phpstorm*|*pycharm*|\
		*tmux*|*fresh*|*helix*) return 0 ;;
	esac
	return 1
}

_dotsh_fastfetch_is_first_pty() {
	local shell_pid=$1 process_table pid parent tty name owner
	local -A parents process_ttys process_names frontend_ttys

	process_table=$(command ps -axo pid=,ppid=,tty=,comm= 2>/dev/null) || return 1
	while IFS=$' \t' read -r pid parent tty name; do
		[[ -n $pid ]] || continue
		parents[$pid]=$parent
		process_names[$pid]=${name:t}
		case $tty in
			s<->|ttys<->|pts/<->|tty<->) process_ttys[$pid]=$tty ;;
		esac
	done <<< "$process_table"

	# Walk through the shell and any PTY wrappers to the terminal process.
	pid=$shell_pid
	[[ -n ${process_ttys[$pid]-} ]] || return 1
	while [[ -n ${process_ttys[$pid]-} ]]; do
		_dotsh_fastfetch_skip_parent "${process_names[$pid]}" && return 1
		parent=${parents[$pid]-}
		[[ -n $parent && $parent != "$pid" ]] || return 1
		pid=$parent
	done
	owner=$pid
	(( owner > 1 )) && [[ -n ${process_names[$owner]-} ]] || return 1
	_dotsh_fastfetch_skip_parent "${process_names[$owner]}" && return 1

	# The terminal owns the outer PTY of each session. Inner PTYs, such as
	# Lig's PTY for Zsh, belong to descendants of that session.
	for pid in ${(k)process_ttys}; do
		if [[ ${parents[$pid]} == "$owner" ]]; then
			tty=${process_ttys[$pid]}
			frontend_ttys[$tty]=1
		fi
	done
	(( ${#frontend_ttys} == 1 ))
}

_dotsh_show_fastfetch() {
	local mode=${DOTSH_SHOW_FASTFETCH:-never}

	[[ $mode != never && -o interactive ]] || return 1

	emulate -L zsh
	if [[ $mode == first-pty ]]; then
		[[ -z ${DOTSH_FASTFETCH_SHOWN:-} ]] || return 1
		[[ -t 0 && -n $TTY ]] || return 1
		_dotsh_fastfetch_is_first_pty "$$" || return 1
		export DOTSH_FASTFETCH_SHOWN=1
	else
		local parent_cmd
		parent_cmd=$(command ps -o comm= -p "$PPID" 2>/dev/null)
		_dotsh_fastfetch_skip_parent "$parent_cmd" && return 1
	fi

	return 0
}

# ==============================================================================
# 3. ANTIDOTE (Static Bundle Loading and Automatic Bootstrap)
# ==============================================================================
_antidote_load() {
	export ANTIDOTE_HOME=${ANTIDOTE_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/antidote}
	zsh_plugins_txt="${ZDOTDIR:-$HOME}/.zsh_plugins.txt"
	zsh_plugins_zsh="${ANTIDOTE_HOME:-$HOME}/.zsh_plugins.zsh"
	if [[ ! -f "$zsh_plugins_zsh" || "$zsh_plugins_txt" -nt "$zsh_plugins_zsh" ]]; then
		if [[ -n "$HOMEBREW_PREFIX" && -f "$HOMEBREW_PREFIX/opt/antidote/share/antidote/antidote.zsh" ]]; then
			ANTIDOTE_BIN="$HOMEBREW_PREFIX/opt/antidote/share/antidote/antidote.zsh"
		else
			ANTIDOTE_BIN="${ANTIDOTE_HOME}/antidote.zsh"
			if [[ ! -f "$ANTIDOTE_BIN" ]]; then
				mkdir -p "${ANTIDOTE_BIN:h}"
				git clone --depth=1 https://github.com/mattmc3/antidote.git "${ANTIDOTE_BIN:h}" 2>/dev/null
			fi
		fi
		if [[ -f "$ANTIDOTE_BIN" ]]; then
			source "$ANTIDOTE_BIN"
			antidote bundle <"$zsh_plugins_txt" >|"${zsh_plugins_zsh}"
			zcompile -U "${zsh_plugins_zsh}" 2>/dev/null
		fi
	fi
	[[ -f "$zsh_plugins_zsh" ]] && source "$zsh_plugins_zsh"
}

#_antidote_load() {
#	# Prefer an installed copy of Antidote and fall back to a checkout in ZDOTDIR.
#	# Antidote generates a static bundle from the manifest and reuses it on startup.
#	for _antidote_dir in \
#		/opt/homebrew/opt/antidote/share/antidote \
#		/usr/local/opt/antidote/share/antidote \
#		/opt/local/share/antidote \
#		"${ZDOTDIR:-$HOME}/.antidote"; do
#		if [[ -d "$_antidote_dir" ]]; then
#			ANTIDOTE_HOME="$_antidote_dir"
#			break
#		fi
#	done
#	unset _antidote_dir
#
#	source "${ANTIDOTE_HOME}/antidote.zsh"
#	# Use a new static bundle so existing generated files cannot retain the old
#	# defer options. None of the deferred plugins need to rerun precmd on load.
#	zstyle ':antidote:bundle:*' defer-options '-m'
#	zstyle ':antidote:static' file "${XDG_CACHE_HOME:-$HOME/.cache}/zsh/antidote-bundle-no-precmd.zsh"
#	typeset -g ZSH_AUTOSUGGEST_MANUAL_REBIND=1
#	antidote load
#}

_dotsh_omp_initial_prompt() {
  local os_icon='' path_icon='' session_icon='~'
  [[ $OSTYPE != darwin* ]] || os_icon=''
  if [[ $PWD == "$HOME" ]]; then
	path_icon=''
  elif [[ ! -w $PWD ]]; then
	path_icon=''
  fi
  (( EUID != 0 )) || session_icon=''
  [[ -z ${SSH_CONNECTION:-} && -z ${SSH_CLIENT:-} ]] || session_icon=" $session_icon"

  # Match the bundled theme's OS, path and session segments without launching a process.
  PS1="%k%F{#F3AE35}%K{#F3AE35}%F{#262B44}$os_icon "
  # Close and reopen each segment against the terminal background.
  PS1+="%k%F{#F3AE35}%F{#F07623}%S%s%K{#F07623}%F{#E0DEF4} $path_icon  %3~ "
  PS1+="%k%F{#F07623}%F{#4B95E9}%S%s%K{#4B95E9}%F{#E0DEF4} $session_icon%k%F{#4B95E9}%f "
}
