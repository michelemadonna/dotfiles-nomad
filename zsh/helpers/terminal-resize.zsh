zmodload zsh/datetime || return
zmodload -F zsh/zselect +b:zselect || return

_dotsh_resize_close_timer() {
  (( ${_dotsh_resize_fd:--1} >= 0 )) || return 0
  zle -F "$_dotsh_resize_fd" 2>/dev/null
  exec {_dotsh_resize_fd}<&-
  _dotsh_resize_fd=-1
}

_dotsh_resize_start_timer() {
  local -i delay=$1
  exec {_dotsh_resize_fd}< <(zselect -t "$delay"; builtin print -r -- ready) || return
  zle -F -w "$_dotsh_resize_fd" _dotsh_resize_redraw || _dotsh_resize_close_timer
}

_dotsh_resize_redraw() {
  [[ $1 == "${_dotsh_resize_fd-}" ]] || return 0
  _dotsh_resize_close_timer
  local -F remaining=$(( _dotsh_resize_deadline - EPOCHREALTIME ))
  if (( remaining > 0 )); then
    local -i centiseconds=$(( remaining * 100 ))
    _dotsh_resize_start_timer $(( centiseconds + 1 ))
  elif [[ ${_dotsh_prompt_viewport-} != "$LINES:$COLUMNS" ]]; then
    _zsh_bottom_prompt redraw
  fi
  return 0
}

_dotsh_resize_on_winch() {
  zle || return 0
  # zselect uses centiseconds. One timer covers a burst of signals.
  typeset -gF _dotsh_resize_deadline=$(( EPOCHREALTIME + 0.080 ))
  (( ${_dotsh_resize_fd:--1} >= 0 )) || _dotsh_resize_start_timer 8
  return 0
}

zle -N _dotsh_resize_redraw
autoload -Uz add-zle-hook-widget
add-zle-hook-widget line-finish _dotsh_resize_close_timer

if (( ! ${+_dotsh_resize_trap_installed} )); then
  if (( ${+functions[TRAPWINCH]} )); then
    functions[_dotsh_resize_previous_trap]=$functions[TRAPWINCH]
  fi
  TRAPWINCH() {
    _dotsh_resize_on_winch
    if (( ${+functions[_dotsh_resize_previous_trap]} )); then
      _dotsh_resize_previous_trap "$@"
    fi
  }
  typeset -g _dotsh_resize_trap_installed=1
fi
