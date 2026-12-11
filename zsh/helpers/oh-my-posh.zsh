# Cache the native init and the static secondary prompt for the bundled theme.
_dotsh_omp_load() {
  local bin=$commands[oh-my-posh] theme=$DOTSH_OH_MY_POSH_CONFIG
  local cache="${ZSH_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/zsh}/omp-init-$ZSH_VERSION.zsh"
  local tmp="$cache.$$.tmp" init secondary transient theme_text secondary_theme
  local secondary_call='eval "$($_omp_executable print secondary --shell=zsh --eval)"'

  if [[ $theme != "$DOTFILES_DIR/oh-my-posh/custom.omp.json" ]]; then
    eval "$("$bin" init zsh --config "$theme")"
    return
  fi

  if [[ ! -s $cache || $bin -nt $cache || $theme -nt $cache || ${(%):-%x} -nt $cache ]]; then
    init=$("$bin" init zsh --print --config "$theme") || return
    [[ $init == *'function _omp_precmd()'* ]] || {
      eval "$init"
      return
    }
    theme_text=$(<"$theme")
    secondary_theme=${theme_text#*'"secondary_prompt"'}
    secondary_theme=${secondary_theme%%\}*}
    if [[ $init == *"$secondary_call"* && $secondary_theme != *'{{'* ]] &&
       secondary=$("$bin" print secondary --shell=zsh --eval --config "$theme") &&
       [[ $secondary == _omp_secondary_prompt=*$'\n'POSH_MULTILINE_KEEPPROMPT=* ]]; then
      init=${init/"$secondary_call"/"$secondary"}
    fi
    if [[ $theme_text != *'"transient_prompt"'* && $theme_text != *'"transient_rprompt"'* ]] &&
       transient=$("$bin" print transient --shell=zsh --eval --config "$theme") &&
       [[ $transient == PS1=*$'\n'RPROMPT=* ]]; then
      init+=$'\n'"typeset -g _dotsh_omp_default_transient=${(qq)transient}"
    fi
    if ! print -r -- "$init" >| "$tmp" || ! command mv -f "$tmp" "$cache"; then
      command rm -f -- "$tmp"
      eval "$init"
      return
    fi
  fi
  builtin source "$cache"
  export POSH_SESSION_ID="$POSH_SESSION_ID-$$"
}

_dotsh_omp_close_right() {
  (( ${_dotsh_omp_right_fd:--1} >= 0 )) || return 0
  zle -F $_dotsh_omp_right_fd 2>/dev/null
  exec {_dotsh_omp_right_fd}<&-
  _dotsh_omp_right_fd=-1
  if (( ${_dotsh_omp_right_pid:-0} > 0 )); then
    kill $_dotsh_omp_right_pid 2>/dev/null || true
    _dotsh_omp_right_pid=0
  fi
}

_dotsh_omp_on_right() {
  # Zsh links the special parameter `prompt` to PS1.
  local fd=$1 right_prompt
  [[ $fd == $_dotsh_omp_right_fd ]] || return 0
  if [[ -z ${2-} || $2 == hup ]]; then
    IFS= read -r -d '' -u "$fd" right_prompt 2>/dev/null
  fi
  _dotsh_omp_right_pid=0
  _dotsh_omp_close_right
  [[ $_dotsh_omp_right_dir == "$PWD" && $_dotsh_omp_right_width == "$COLUMNS" &&
     $_dotsh_omp_right_cycle == "$_omp_serve_cycle" ]] || return 0
  _dotsh_omp_saved_right=$right_prompt
  if [[ -z $_omp_tooltip_command ]]; then
    RPROMPT=$right_prompt
    zle .reset-prompt
  fi
}



_dotsh_omp_request_prompt() {
  _dotsh_omp_close_right
  if (( _omp_serve_fd_in < 0 )) && ! _omp_serve_start; then
    return 1
  fi
  if ! _omp_serve_request; then
    _omp_serve_start && _omp_serve_request || return 1
  fi

  # Draw the bundled theme's essential segments while its first result is pending.
  if [[ ${_dotsh_omp_prompt_dir-} != "$PWD" ]]; then
    _omp_primary_prompt=
  fi
  if [[ -z $_omp_primary_prompt ]]; then
    _dotsh_omp_initial_prompt
  else
    PS1=$_omp_primary_prompt
  fi
  _dotsh_omp_prompt_dir=$PWD
  [[ -n $_omp_tooltip_command ]] || RPROMPT=
  _dotsh_omp_saved_right=
  _dotsh_omp_right_dir=$PWD
  _dotsh_omp_right_width=$COLUMNS
  _dotsh_omp_right_cycle=$_omp_serve_cycle
  # A cached primary template can contain an older status. Give the independent
  # right-hand render its own session so it uses this command's status instead.
  if exec {_dotsh_omp_right_fd}< <(POSH_SESSION_ID="${POSH_SESSION_ID}-dotsh-right-$$" _dotsh_omp_exec_prompt right 2>/dev/null); then
    _dotsh_omp_right_pid=$!
    zle -F $_dotsh_omp_right_fd _dotsh_omp_on_right || _dotsh_omp_close_right
  fi
  return 0
}

_dotsh_omp_resize() {
  if [[ $CONTEXT == start && ${_dotsh_omp_right_width:-$COLUMNS} != "$COLUMNS" ]]; then
    _dotsh_omp_request_prompt
  fi
  return 0
}

_dotsh_omp_enable_async() {
  local precmd=${functions[_omp_precmd]-} get_prompt=${functions[_omp_get_prompt]-}
  local right='RPROMPT=$(_omp_get_prompt right)'
  local capture=$'_omp_status=$? \n\t_omp_pipestatus=(${pipestatus[@]})'
  local native_call='$_omp_executable print $type'
  [[ ${_omp_enable_streaming:-0} == 1 && ${_omp_cursor_positioning:-0} == 0 &&
     $POSH_CONFIG == "$DOTFILES_DIR/oh-my-posh/custom.omp.json" &&
     $precmd == *"$right"* && $precmd == *"$capture"* && $get_prompt == *"$native_call"* ]] || return 0
  (( $+functions[_omp_serve_start] && $+functions[_omp_serve_request] )) || return 0
  functions[_dotsh_omp_exec_prompt]=${get_prompt/"$native_call"/"exec $native_call"}
  functions[_dotsh_omp_exec_prompt]=${functions[_dotsh_omp_exec_prompt]/--save-cache/}

  # Deferred plugin callbacks also run precmd. They must not replace the status
  # of the last real command or cancel a render already in flight.
  local snapshot=$'local _dotsh_status=$? _dotsh_pipe=("${pipestatus[@]}")\n'
  snapshot+=$'(( ${+zsh_defer_options} )) && return 0\n'
  snapshot+=$'_omp_status=$_dotsh_status\n_omp_pipestatus=("${_dotsh_pipe[@]}")'
  precmd=${precmd/"$capture"/"$snapshot"}
  functions[_omp_precmd]=${precmd/"$right"/$'if _dotsh_omp_request_prompt; then\n unset _omp_start_time\n return 0\n fi\n '"$right"}

  local line_init=${functions[_omp_zle-line-init]-}
  local transient='eval "$(_omp_get_prompt transient --eval $terminal_width_option)"'
  if [[ -n ${_dotsh_omp_default_transient:-} && $line_init == *"$transient"* ]]; then
    functions[_omp_zle-line-init]=${line_init/"$transient"/'eval "$_dotsh_omp_default_transient"'}
  fi
  add-zsh-hook preexec _dotsh_omp_close_right
  add-zsh-hook zshexit _dotsh_omp_close_right
  autoload -Uz add-zle-hook-widget
  add-zle-hook-widget line-pre-redraw _dotsh_omp_resize
}
