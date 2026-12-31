#!/usr/bin/env zsh
# Run with: zsh tests/test_lig_autosuggest.zsh
emulate -RL zsh
setopt errexit
helper=${0:A:h:h}/zsh/helpers/lig-autosuggest.zsh

# Missing plugins must leave the shell alone.
source "$helper"
(( ! ${+functions[_lig_insert_original]} ))

typeset -a region_highlight
typeset -g BUFFER POSTDISPLAY _ZSH_AUTOSUGGEST_LAST_HIGHLIGHT
typeset -g ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=8'
_zsh_autosuggest_highlight_reset() {
  region_highlight=("${(@)region_highlight:#$_ZSH_AUTOSUGGEST_LAST_HIGHLIGHT}")
  unset _ZSH_AUTOSUGGEST_LAST_HIGHLIGHT
}
_zsh_autosuggest_highlight_apply() {
  if (( $#POSTDISPLAY )); then
    typeset -g _ZSH_AUTOSUGGEST_LAST_HIGHLIGHT="$#BUFFER $(($#BUFFER + $#POSTDISPLAY)) $ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE"
    region_highlight+=("$_ZSH_AUTOSUGGEST_LAST_HIGHLIGHT")
  fi
}
zle() { [[ $1 == -R ]] }
_lig_insert() {
  [[ $1 == stale ]] && return 7
  BUFFER='cd container_home/'
  POSTDISPLAY=${1-}
}

source "$helper"
original=$functions[_lig_insert_original]
source "$helper"
[[ $functions[_lig_insert_original] == $original ]]

BUFFER='cd cont' POSTDISPLAY='ainer_home/workspace/'
_zsh_autosuggest_highlight_apply
_lig_insert 'workspace/'
[[ $BUFFER == 'cd container_home/' && $POSTDISPLAY == 'workspace/' ]]
[[ ${#region_highlight} == 1 && $region_highlight[1] == '18 28 fg=8' ]]

# An asynchronous lookup initially leaves no suggestion or stale highlight.
_lig_insert ''
[[ -z $POSTDISPLAY && ${#region_highlight} == 0 ]]

# A rejected, late Lig insertion preserves the existing suggestion and status.
BUFFER='cd cont' POSTDISPLAY='ainer_home/workspace/'
_zsh_autosuggest_highlight_apply
result=0
_lig_insert stale || result=$?
[[ $result == 7 && $BUFFER == 'cd cont' && $POSTDISPLAY == 'ainer_home/workspace/' ]]
[[ ${#region_highlight} == 1 && $region_highlight[1] == '7 28 fg=8' ]]
print 'Lig autosuggestion highlight tests passed.'
