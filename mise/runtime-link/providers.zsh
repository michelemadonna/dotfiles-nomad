#!/usr/bin/env zsh
# Provider discovery helpers for dotsh-runtime-link.
#
# Source this file after the core command has initialized its runtime tables.
# Public entry point: _dotsh_link_discover_providers RUNTIME
# Appends records through _dotsh_link_classify or _dotsh_link_add, using the
# core record shape (runtime version root source status detail).

emulate -L zsh
setopt localoptions extendedglob

# Add runtimes whose version output is not handled by the Homebrew core parser.
_dotsh_link_bins[bun]=bun
_dotsh_link_args[bun]='--version'
_dotsh_link_bins[rust]=rustc
_dotsh_link_args[rust]='--version'

typeset -g _dotsh_provider_probe_result=''
typeset -g _dotsh_provider_probe_detail=''
typeset -ga _dotsh_provider_managed_roots

_dotsh_provider_versioned_leaf() {
  emulate -L zsh
  local leaf=$1 version=$2
  [[ $leaf == "$version" || $leaf == "$version"-* ||
     $leaf == "v$version" || $leaf == "v$version"-* ||
     $leaf == "cpython-$version"-* ]]
}

_dotsh_provider_probe() {
  emulate -L zsh
  local runtime=$1 bindir=$2 bin output version real root
  local -a bins args
  _dotsh_provider_probe_result=''
  _dotsh_provider_probe_detail=''
  bins=(${=_dotsh_link_bins[$runtime]})
  args=(${=_dotsh_link_args[$runtime]})
  root=${bindir:h:A}
  for bin in "${bins[@]}"; do
    [[ -x "$bindir/$bin" ]] || continue
    real="$bindir/$bin"
    real=${real:A}
    [[ $real == "$root"/* ]] || continue
    output=$(cd / && /usr/bin/env -i HOME="$HOME" LC_ALL=C \
      "$bindir/$bin" "${args[@]}" 2>&1) || continue
    _dotsh_provider_probe_detail=${output%%$'\n'*}
    version=$(_dotsh_provider_parse_output "$runtime" "$output") || continue
    _dotsh_provider_probe_result=$version
    return 0
  done
  return 1
}

_dotsh_provider_parse_output() {
  emulate -L zsh
  local runtime=$1 output=$2 version
  if [[ $runtime == rust ]]; then
    version=${output#*rustc }
    version=${version%% *}
    [[ $version == v* ]] && version=${version#v}
  elif [[ $runtime == bun ]]; then
    version=${output%%$'\n'*}
    [[ $version == v* ]] && version=${version#v}
  else
    version=$(_dotsh_link_parse_version "$runtime" "$output") || return 1
  fi
  [[ $version =~ "^(${_dotsh_link_version_re})$" ]] || return 1
  print -r -- "$version"
}

_dotsh_provider_probe_executable() {
  emulate -L zsh
  local runtime=$1 executable=$2 output version
  local -a args
  args=(${=_dotsh_link_args[$runtime]})
  [[ -x $executable ]] || return 1
  output=$(cd / && /usr/bin/env -i HOME="$HOME" LC_ALL=C \
    "$executable" "${args[@]}" 2>&1) || return 1
  _dotsh_provider_probe_detail=${output%%$'\n'*}
  version=$(_dotsh_provider_parse_output "$runtime" "$output") || return 1
  _dotsh_provider_probe_result=$version
}

_dotsh_provider_note_managed_root() {
  local root=${1:A}
  [[ -n $root ]] || return 0
  _dotsh_provider_managed_roots+=("$root")
}

_dotsh_provider_is_managed_path() {
  emulate -L zsh
  local candidate=${1:A} root
  for root in "${_dotsh_provider_managed_roots[@]}"; do
    [[ $candidate == "$root" || $candidate == "$root"/* ]] && return 0
  done
  local mise_data=${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}
  mise_data=${mise_data:A}
  [[ $candidate == "$mise_data" || $candidate == "$mise_data"/* ]] && return 0
  [[ $candidate == */mise/shims/* || $candidate == */mise/shims ]] && return 0
  return 1
}

_dotsh_provider_candidate() {
  emulate -L zsh
  local runtime=$1 provider=$2 root=$3 bindir=$4 leaf version raw_root=$3 base
  base=$(_dotsh_provider_root_base "$provider")
  base=${base:A}
  _dotsh_provider_note_managed_root "$raw_root"
  if [[ -L $raw_root ]]; then
    _dotsh_link_add "$runtime" "${raw_root:t}" "$raw_root" "$provider" unsupported \
      'provider root is a mutable symlink'
    return 0
  fi
  root=${raw_root:A}
  if [[ $root != "$base"/* ]]; then
    _dotsh_link_add "$runtime" "${raw_root:t}" "$raw_root" "$provider" unsupported \
      'provider root resolves outside its manager installation directory'
    return 0
  fi
  bindir=${bindir:A}
  [[ -d $root && ! -L $root && -d $bindir ]] || return 0
  if [[ $bindir != "$root"/* ]]; then
    _dotsh_link_add "$runtime" "${root:t}" "$root" "$provider" unsupported 'bin directory resolves outside provider root'
    return 0
  fi
  if ! _dotsh_provider_probe "$runtime" "$bindir"; then
    _dotsh_link_add "$runtime" "${root:t}" "$root" "$provider" probe-failed \
      "could not determine runtime version at provider root"
    return 0
  fi
  version=$_dotsh_provider_probe_result
  leaf=${root:t}
  if ! _dotsh_provider_versioned_leaf "$leaf" "$version"; then
    _dotsh_link_add "$runtime" "$version" "$root" "$provider" unsupported \
      "provider directory is not version-specific (runtime reports $version)"
    return 0
  fi
  _dotsh_link_classify "$runtime" "$version" "$root" "$provider"
}

_dotsh_provider_roots() {
  emulate -L zsh
  local runtime=$1 provider=$2 home=$HOME root basedir
  local -a roots=()
  case "$provider:$runtime" in
    rustup:rust)
      basedir=${RUSTUP_HOME:-$home/.rustup}/toolchains
      roots=("$basedir"/*(N-/))
      ;;
    uv:python)
      basedir=${UV_PYTHON_INSTALL_DIR:-${XDG_DATA_HOME:-$home/.local/share}/uv/python}
      roots=("$basedir"/*(N-/))
      ;;
    nvm:node)
      basedir=${NVM_DIR:-$home/.nvm}/versions/node
      roots=("$basedir"/*(N-/))
      ;;
    pyenv:python)
      basedir=${PYENV_ROOT:-$home/.pyenv}/versions
      roots=("$basedir"/*(N-/))
      ;;
    rbenv:ruby)
      basedir=${RBENV_ROOT:-$home/.rbenv}/versions
      roots=("$basedir"/*(N-/))
      ;;
    sdkman:java)
      basedir=${SDKMAN_DIR:-$home/.sdkman}/candidates/java
      roots=("$basedir"/*(N-/))
      ;;
  esac
  print -rl -- "${roots[@]}"
}

_dotsh_provider_root_base() {
  emulate -L zsh
  local provider=$1 home=$HOME
  case $provider in
    rustup) print -r -- "${RUSTUP_HOME:-$home/.rustup}/toolchains" ;;
    uv) print -r -- "${UV_PYTHON_INSTALL_DIR:-${XDG_DATA_HOME:-$home/.local/share}/uv/python}" ;;
    nvm) print -r -- "${NVM_DIR:-$home/.nvm}/versions/node" ;;
    pyenv) print -r -- "${PYENV_ROOT:-$home/.pyenv}/versions" ;;
    rbenv) print -r -- "${RBENV_ROOT:-$home/.rbenv}/versions" ;;
    sdkman) print -r -- "${SDKMAN_DIR:-$home/.sdkman}/candidates/java" ;;
  esac
}

_dotsh_provider_known_roots() {
  emulate -L zsh
  local runtime=$1 provider=$2 root bindir
  case "$provider:$runtime" in
    rustup:rust|uv:python|nvm:node|pyenv:python|rbenv:ruby|sdkman:java) ;;
    *) return 0 ;;
  esac
  while IFS= read -r root; do
    [[ -n $root ]] || continue
    bindir=$root/bin
    _dotsh_provider_candidate "$runtime" "$provider" "$root" "$bindir"
  done < <(_dotsh_provider_roots "$runtime" "$provider")
}

_dotsh_provider_bun() {
  emulate -L zsh
  local root=${BUN_INSTALL:-$HOME/.bun} bindir
  bindir=$root/bin
  [[ -x $bindir/bun ]] || return 0
  _dotsh_provider_note_managed_root "$root"
  if _dotsh_provider_probe bun "$bindir"; then
    _dotsh_link_add bun "$_dotsh_provider_probe_result" "$root" bun unsupported \
      'Bun install path is mutable and has no version-specific root'
  else
    _dotsh_link_add bun "${root:t}" "$root" bun unsupported \
      'Bun install path is mutable and its version could not be verified'
  fi
}

_dotsh_provider_package_source() {
  emulate -L zsh
  local executable=$1 output
  if [[ $OSTYPE == linux* ]] && (( $+commands[dpkg-query] )); then
    output=$(dpkg-query -S -- "$executable" 2>/dev/null) ||
      output=$(dpkg-query -S -- "${executable:A}" 2>/dev/null) || return 1
    [[ -n $output ]] && { print -r -- apt; return 0 }
  elif [[ $OSTYPE == darwin* ]] && (( $+commands[port] )); then
    output=$(port provides "$executable" 2>/dev/null) || return 1
    [[ $output == *'is provided by'* || $output == *'The port '* ]] ||
      output=$(port provides "${executable:A}" 2>/dev/null) || return 1
    [[ $output == *'is provided by'* || $output == *'The port '* ]] && {
      print -r -- macports
      return 0
    }
  fi
  return 1
}

_dotsh_provider_path_scan() {
  emulate -L zsh
  local runtime=$1 bin directory executable resolved root source
  local -a bins scan_path
  bins=(${=_dotsh_link_bins[$runtime]})
  if (( ${+DOTSH_LINK_SCAN_PATH} )); then
    scan_path=("${(@s.:.)DOTSH_LINK_SCAN_PATH}")
  else
    scan_path=("${path[@]}")
  fi
  for bin in "${bins[@]}"; do
    for directory in "${scan_path[@]}"; do
      [[ -n $directory && -x "$directory/$bin" && ! -d "$directory/$bin" ]] || continue
      executable="$directory/$bin"
      resolved=${executable:A}
      _dotsh_provider_is_managed_path "$resolved" && continue
      # Homebrew has its own verified Cellar discovery in the core command.
      [[ $resolved == */Cellar/* ]] && continue
      root=${resolved:h}
      if [[ ${root:t} != bin ]]; then
        source=$(_dotsh_provider_package_source "$executable" 2>/dev/null) || source=external
        _dotsh_link_add "$runtime" unknown "$root" "$source" unsupported 'PATH executable is not in a verified bin directory'
        continue
      fi
      root=${root:h}
      if [[ ${root:t} == (system|shims|bin|usr|local|opt|local/bin) ]]; then
        source=$(_dotsh_provider_package_source "$executable" 2>/dev/null) || source=external
        _dotsh_provider_probe_executable "$runtime" "$resolved" || continue
        _dotsh_link_add "$runtime" "$_dotsh_provider_probe_result" "$root" "$source" unsupported \
          "PATH executable is outside a version-specific install directory"
        continue
      fi
      [[ -d $root ]] || continue
      _dotsh_provider_probe_executable "$runtime" "$resolved" || continue
      source=$(_dotsh_provider_package_source "$executable" 2>/dev/null) || source=external
      _dotsh_provider_note_managed_root "$root"
      if _dotsh_provider_versioned_leaf "${root:t}" "$_dotsh_provider_probe_result"; then
        _dotsh_link_classify "$runtime" "$_dotsh_provider_probe_result" "$root" "$source"
      else
        _dotsh_link_add "$runtime" "$_dotsh_provider_probe_result" "$root" "$source" unsupported \
          "PATH directory is not version-specific (runtime reports $_dotsh_provider_probe_result)"
      fi
    done
  done
}

_dotsh_link_discover_providers() {
  emulate -L zsh
  local runtime=$1 provider
  _dotsh_provider_managed_roots=()
  case $runtime in
    rust) _dotsh_provider_known_roots "$runtime" rustup ;;
    python)
      _dotsh_provider_known_roots "$runtime" uv
      _dotsh_provider_known_roots "$runtime" pyenv
      ;;
    node) _dotsh_provider_known_roots "$runtime" nvm ;;
    ruby) _dotsh_provider_known_roots "$runtime" rbenv ;;
    java) _dotsh_provider_known_roots "$runtime" sdkman ;;
    bun) _dotsh_provider_bun ;;
  esac
  _dotsh_provider_path_scan "$runtime"
}
