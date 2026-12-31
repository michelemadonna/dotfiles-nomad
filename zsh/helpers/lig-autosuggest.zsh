# Lig 1.4.10 changes BUFFER and POSTDISPLAY without updating the old
# autosuggestion highlight. Keep the widget's result and restore its styling.
if (( ${+functions[_lig_insert]} &&
      ${+functions[_zsh_autosuggest_highlight_reset]} &&
      ${+functions[_zsh_autosuggest_highlight_apply]} &&
      ! ${+functions[_lig_insert_original]} )); then
  functions[_lig_insert_original]=${functions[_lig_insert]}

  _lig_insert() {
    _zsh_autosuggest_highlight_reset
    _lig_insert_original "$@"
    local result=$?
    _zsh_autosuggest_highlight_apply
    zle -R
    return $result
  }
fi
