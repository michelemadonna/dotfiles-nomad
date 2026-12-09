#!/usr/bin/env zsh
# Mise integration for Zsh
# this plugin integrates mise (https://github.com/mise/mise) into zsh shell

[[ ${DOTSH_USE_MISE:-true} == true ]] || return

# TODO: 2024-01-03 remove rtx support
local __mise=mise
if (( ! $+commands[mise] )); then
  if (( $+commands[rtx] )); then
    __mise=rtx
  else
    return
  fi
fi
typeset -g _DOTSH_MISE_COMMAND=$__mise

# This lightweight compatibility tree lets Powerlevel10k's asdf segment show
# ASDF-compatible Mise runtimes without scanning the complete plugin registry.
local mise_asdf_compat_dir="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/mise-asdf"
local mise_legacy_asdf_dir="${XDG_DATA_HOME:-$HOME/.local/share}/asdf"
if [[ -z ${ASDF_DATA_DIR:-} || $ASDF_DATA_DIR == $mise_legacy_asdf_dir ]]; then
  export ASDF_DATA_DIR=$mise_asdf_compat_dir
fi

unset mise_asdf_compat_dir mise_legacy_asdf_dir

typeset -g _DOTSH_MISE_HELPER_DIR=${${(%):-%x}:A:h}
builtin source "$_DOTSH_MISE_HELPER_DIR/mise-performance.zsh" || return

asdf() {
  command mise --quiet "$@"
}

# Keep the native Mise activation function available before the deferred
# completion setup, so the command wrapper works even if typed immediately.
if (( $+functions[mise] )); then
  functions -c mise mise_orig
fi

_dotsh_mise_clear_completion_cache() {
  unset _DOTSH_MISE_COMPLETION_CONTEXT _DOTSH_MISE_COMPLETION_PREFIX
  unset _DOTSH_MISE_COMPLETION_ROWS _DOTSH_MISE_COMPLETION_UNTIL
}

# Reuse top-level usage rows while the user narrows a command or task name.
# Flags, arguments, and fallbacks such as file completion still query Mise.
_dotsh_mise_query_completion() {
  emulate -L zsh
  setopt extended_glob
  local input=$1 prefix=${1#mise } context row
  local -a matches
  _dotsh_mise_completion_rows=''

  if [[ $input == 'mise '(|[[:alnum:]_][[:alnum:]_-]#) ]]; then
    context="$PWD"$'\n'"${commands[mise]}"
    if [[ $context == "${_DOTSH_MISE_COMPLETION_CONTEXT:-}" &&
          $prefix == "${_DOTSH_MISE_COMPLETION_PREFIX:-}"* ]] &&
       (( EPOCHREALTIME < ${_DOTSH_MISE_COMPLETION_UNTIL:-0} )); then
      for row in "${(@f)_DOTSH_MISE_COMPLETION_ROWS}"; do
        [[ ${row%%$'\t'*} == "$prefix"* ]] && matches+=("$row")
      done
      if (( $#matches )); then
        _dotsh_mise_completion_rows=${(F)matches}
        return 0
      fi
    fi
  fi

  _dotsh_mise_completion_rows=$(command 'mise' __complete_word__ --shell zsh --line "$input" 2>/dev/null) ||
    return 0
  if [[ -n $context && -n $_dotsh_mise_completion_rows &&
        $_dotsh_mise_completion_rows != *$'\001'* ]]; then
    typeset -g _DOTSH_MISE_COMPLETION_CONTEXT=$context _DOTSH_MISE_COMPLETION_PREFIX=$prefix
    typeset -g _DOTSH_MISE_COMPLETION_ROWS=$_dotsh_mise_completion_rows
    typeset -gF _DOTSH_MISE_COMPLETION_UNTIL=$(( EPOCHREALTIME + 5 ))
  fi
}

# The current Lig hook uses a local variable named display, which shadows the
# generated completion's display array when Lig resolves the -d argument.
_dotsh_mise_adapt_native_completion() {
  emulate -L zsh
  local body=$functions[_mise]
  local query=$'command \'mise\' __complete_word__ --shell zsh \\\n        --line "$__usage_input" 2>/dev/null'
  local read_rows='while IFS= read -r __usage_line'
  [[ $body == *'local -a display=()'* && $body == *$'\tdisplay+=('* &&
     $body == *'compadd -l -d display -U -Q -S'* ]] || return 0

  body=${body//'local -a display=()'/'local -a _dotsh_mise_display=()'}
  body=${body//$'\tdisplay+=('/$'\t_dotsh_mise_display+=('}
  body=${body//'compadd -l -d display -U -Q -S'/'compadd -l -d _dotsh_mise_display -U -Q -S'}

  if [[ $body == *"done < <($query)"* && $body == *"$read_rows"* ]] &&
     zmodload zsh/datetime; then
    # Populate the cache in this shell before the loop consumes the protocol.
    local collect_rows=$'local _dotsh_mise_completion_rows\n\t'
    collect_rows+=$'_dotsh_mise_query_completion "$__usage_input"\n\t'
    body=${body/"$read_rows"/"$collect_rows$read_rows"}
    body=${body/"done < <($query)"/'done <<< "$_dotsh_mise_completion_rows"'}
    autoload -Uz add-zsh-hook
    add-zsh-hook preexec _dotsh_mise_clear_completion_cache
  fi
  functions[_mise]=$body
}

_dotsh_mise_runtime_name() {
  print -r -- "${_DOTSH_MISE_RUNTIME_NAMES[$1]:-$1}"
}

_dotsh_mise_define_runtime_probes() {
  (( $+functions[_dotsh_mise_external_versions] )) && return 0
  builtin source "$_DOTSH_MISE_HELPER_DIR/../../mise/runtime-prompt/generated/runtime-probes.zsh" || return
  typeset -g _DOTSH_MISE_VERSION='[0-9]+(\.[0-9]+){1,3}([+-][A-Za-z0-9][A-Za-z0-9.+-]*)?'

  # Called by the Mise completion, with the output of a successful version probe.
  _dotsh_mise_parse_external_versions() {
    emulate -L zsh
    local tool=$1 line value prefix
    local version_pattern="^v?(${_DOTSH_MISE_VERSION})([[:space:]]|$)"
    local clojure_pattern=':version[[:space:]]+"([^"]+)"'
    local compiler_pattern="(^|[[:space:]])(${_DOTSH_MISE_VERSION})([[:space:]]|$)"
    local -a match

    for line in ${(f)2}; do
      value=$line
      prefix=''
      case $tool in
        python) prefix='Python ' ;;
        clojure)
          [[ $line =~ $clojure_pattern ]] || continue
          value=$match[1]
          ;;
        deno) prefix='deno ' ;;
        flutter) prefix='Flutter ' ;;
        fortran|gfortran|flang|ifx)
          [[ $line == *Fortran* || $line == *flang* || $line == *ifx* ]] || continue
          value=${line##* }
          if [[ ! $value =~ $version_pattern ]]; then
            [[ $line =~ $compiler_pattern ]] || continue
            value=$match[2]
          fi
          ;;
        go) prefix='go version go' ;;
        rust) prefix='rustc ' ;;
        ruby)
          [[ $line == 'ruby '* ]] || continue
          value=${line#ruby }
          value=${${value%% *}%p<->}
          ;;
        php) prefix='PHP ' ;;
        lua) prefix='Lua ' ;;
        luajit) prefix='LuaJIT ' ;;
        julia) prefix='julia version ' ;;
        dart) prefix='Dart SDK version: ' ;;
        kotlin)
          value=${line#info: }
          prefix='kotlinc-jvm '
          ;;
        scala)
          [[ $line == 'Scala code runner version '* || $line == 'Scala compiler version '* ]] || continue
          value=${line#* version }
          ;;
        elixir) prefix='Elixir ' ;;
        crystal) prefix='Crystal ' ;;
        mojo) value=${line#[mM]ojo } ;;
        nim) prefix='Nim Compiler Version ' ;;
        ocaml) value=${line#The OCaml toplevel, version } ;;
        r)
          [[ $line == (R|Rscript\ \(R\))\ version\ * ]] || continue
          value=${line#* version }
          ;;
        v) prefix='V ' ;;
        vala) prefix='Vala ' ;;
        swift)
          [[ $line == *'Swift version '* ]] || continue
          value=${line#*Swift version }
          ;;
        clang)
          # Apple Clang versions identify Xcode builds, not LLVM releases.
          [[ $line == *'clang version '* && $line != 'Apple clang '* ]] || continue
          value=${line#*clang version }
          ;;
        java)
          case $line in
            (java|openjdk)' version "'*) value=${${line#*'"'}%%'"'*} ;;
            (java|javac|openjdk)' '*) value=${line#* } ;;
            *) continue ;;
          esac
          if [[ $value == 1.8.0_<->* ]]; then
            value=${value%%[^0-9_.]*}
            value=8.0.${value#1.8.0_}
          fi
          ;;
        npm:typescript) prefix='Version ' ;;
      esac

      [[ $value == "$prefix"* ]] || continue
      value=${value#"$prefix"}
      if [[ $value =~ $version_pattern ]]; then
        print -r -- "$match[1]"
        return 0
      fi
    done
    return 1
  }

  _dotsh_mise_external_versions() {
    emulate -L zsh
    local tool=$(_dotsh_mise_runtime_name "$1")
    local -i check_only=0
    [[ ${2:-} == --check ]] && check_only=1

    local -a bins=(${=_DOTSH_MISE_RUNTIME_BINS[$tool]}) probe=(${=_DOTSH_MISE_RUNTIME_ARGS[$tool]})
    (( $#bins )) || return 1
    case $tool in
      python) probe=(-E -S --version) ;;
      perl) probe=(-e 'print "$^V\n"') ;;
      java) probe=(-version) ;;
    esac

    local -a homebrew_prefixes
    local -aU bin_dirs=(/usr/bin /bin "$HOME/.local/bin" "$HOME/bin")
    case $OSTYPE in
      darwin*)
        if [[ $CPUTYPE == arm64 || $CPUTYPE == aarch64 ]]; then
          homebrew_prefixes=(/opt/homebrew /usr/local)
        else
          homebrew_prefixes=(/usr/local /opt/homebrew)
        fi
        bin_dirs+=(${^homebrew_prefixes}/bin /opt/local/bin)
        ;;
      linux*)
        homebrew_prefixes=(/home/linuxbrew/.linuxbrew)
        bin_dirs+=(/usr/local/bin ${^homebrew_prefixes}/bin)
        ;;
      *) return $check_only ;;
    esac

    local formula=$tool prefix developer_dir
    case $tool in
      clang) formula=llvm ;;
      java) formula=openjdk ;;
      npm:typescript) formula=typescript ;;
    esac

    # Keg-only and versioned formulae can be installed without links in bin.
    for prefix in "${homebrew_prefixes[@]}"; do
      bin_dirs+=("$prefix/opt/$formula/bin" "$prefix/opt/$formula"@*/bin(N-/))
      if [[ $tool == java && $OSTYPE == darwin* ]]; then
        bin_dirs+=("$prefix/opt/openjdk/libexec/openjdk.jdk/Contents/Home/bin"
          "$prefix/opt/openjdk"@*/libexec/openjdk.jdk/Contents/Home/bin(N-/))
      fi
      case $tool in
        fortran|gfortran) bin_dirs+=("$prefix/opt/gcc/bin" "$prefix/opt/gcc"@*/bin(N-/)) ;;
      esac
      case $tool in
        fortran|flang) bin_dirs+=("$prefix/opt/llvm/bin" "$prefix/opt/llvm"@*/bin(N-/)) ;;
      esac
    done

    case $tool in
      python)
        [[ $OSTYPE != darwin* ]] ||
          bin_dirs+=(/Library/Frameworks/Python.framework/Versions/*/bin(N-/))
        ;;
      go)
        bin_dirs+=(/usr/local/go/bin)
        [[ $OSTYPE != linux* ]] || bin_dirs+=(/usr/lib/go-*/bin(N-/))
        ;;
      swift) bin_dirs+=(/usr/local/swift/usr/bin) ;;
      dotnet) bin_dirs+=(/usr/share/dotnet /usr/local/share/dotnet) ;;
      java)
        if [[ $OSTYPE == darwin* ]]; then
          bin_dirs+=(/Library/Java/JavaVirtualMachines/*/Contents/Home/bin(N-/))
        else
          bin_dirs+=(/usr/lib/jvm/*/bin(N-/))
        fi
        ;;
    esac
    if [[ $OSTYPE == darwin* && ( $tool == python || $tool == swift ) ]]; then
      developer_dir=$(/usr/bin/xcode-select -p 2>/dev/null)
    fi

    local mise_data_dir=${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}
    local system_mise_data_dir=${MISE_SYSTEM_DATA_DIR:-/usr/local/share/mise}
    local -a managed_dirs=(
      "$mise_data_dir" "$system_mise_data_dir" "$HOME/.asdf"
      "${ASDF_DATA_DIR:-$HOME/.asdf}" "${XDG_DATA_HOME:-$HOME/.local/share}/asdf"
      ${MISE_INSTALLS_DIR:+"$MISE_INSTALLS_DIR"} ${MISE_SHIMS_DIR:+"$MISE_SHIMS_DIR"}
      ${MISE_SYSTEM_INSTALLS_DIR:+"$MISE_SYSTEM_INSTALLS_DIR"}
      ${MISE_SYSTEM_SHIMS_DIR:+"$MISE_SYSTEM_SHIMS_DIR"}
    )
    managed_dirs=("${(@)managed_dirs:A}")

    local dir executable real_file root output version project_dir=$PWD project_root=''
    while [[ $project_dir != / && $project_dir != ${HOME:A} ]]; do
      if [[ -e $project_dir/.git ]]; then
        project_root=$project_dir
        break
      fi
      if [[ -z $project_root && ( -f $project_dir/mise.toml || -f $project_dir/.mise.toml ||
        -f $project_dir/.tool-versions ) ]]; then
        project_root=$project_dir
      fi
      project_dir=${project_dir:h}
    done
    if [[ -z $project_root && $PWD != / && $PWD != ${HOME:A} ]]; then
      project_root=$PWD
    fi
    if [[ -n $project_root ]]; then
      project_root=${project_root:A}
    fi

    for dir in "${path[@]}"; do
      [[ $dir == /* && -d $dir ]] || continue
      dir=${dir:A}
      [[ -z $project_root || ( $dir != "$project_root" && $dir != "$project_root"/* ) ]] || continue
      [[ $dir != */shims && $dir != */shims/* && $dir != */.venv/* && $dir != */node_modules/* ]] || continue
      for root in "${managed_dirs[@]}"; do
        [[ $dir == "$root" || $dir == "$root"/* ]] && continue 2
      done
      bin_dirs+=("$dir")
    done

    local -a candidates
    local -A probed
    local probe_path=${(j.:.)bin_dirs}
    for dir in "${bin_dirs[@]}"; do
      [[ -d $dir ]] || continue
      candidates=("$dir/"${^bins})
      case $tool in
        python) candidates+=("$dir"/python3.<->(N)) ;;
        clang) candidates+=("$dir"/clang-<->(N) "$dir"/clang-mp-<->(N)) ;;
        lua) candidates+=("$dir"/lua<->.<->(N)) ;;
        fortran|gfortran) candidates+=("$dir"/gfortran-<->(N)) ;;
        php|ruby) candidates+=("$dir/$tool"<->.<->(N) "$dir/$tool"<->(N)) ;;
      esac
      case $tool in
        fortran|flang) candidates+=("$dir"/flang-new "$dir"/flang-<->(N) "$dir"/flang-new-<->(N)) ;;
      esac

      for executable in "${candidates[@]}"; do
        [[ -f $executable && -x $executable ]] || continue
        real_file=${executable:A}
        [[ -z $project_root || $real_file != "$project_root"/* ]] || continue
        if [[ $OSTYPE == darwin* && ( ${real_file:h} == /usr/bin || ${real_file:h} == /bin ) ]]; then
          case $tool in
            java|clang) continue ;; # JDK launcher or Apple Clang.
            python)
              [[ -n $developer_dir && -x $developer_dir/usr/bin/${real_file:t} ]] || continue
              ;;
            swift)
              [[ -n $developer_dir &&
                ( -x $developer_dir/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift ||
                  -x $developer_dir/usr/bin/swift ) ]] || continue
              ;;
          esac
        fi

        [[ $real_file != */shims/* && $real_file != */.venv/* && $real_file != */node_modules/* &&
          $real_file != *$'\t'* && $real_file != *$'\n'* &&
          ! $real_file -ef ${commands[mise]:-/dev/null} ]] || continue
        for root in "${managed_dirs[@]}"; do
          [[ $real_file == "$root"/* ]] && continue 2
        done
        if [[ $tool == rust && ( $executable -ef ${executable:h}/rustup || $real_file:t == rustup ) ]]; then
          continue
        fi
        if [[ $tool == flutter ]]; then
          # The Flutter launcher can download artifacts even with --version.
          local flutter_version='' flutter_metadata="${real_file:h}/cache/flutter.version.json"
          local flutter_pattern='"frameworkVersion"[[:space:]]*:[[:space:]]*"([^"]+)"'
          local -a match
          if [[ -r $flutter_metadata && $(<"$flutter_metadata") =~ $flutter_pattern ]]; then
            flutter_version=$match[1]
          elif [[ -r ${real_file:h:h}/version ]]; then
            flutter_version=$(<"${real_file:h:h}/version")
          fi
          version=$(_dotsh_mise_parse_external_versions flutter "Flutter $flutter_version") || continue
          (( check_only )) && return 0
          print -r -- "$version"$'\t'"$executable"
          continue
        fi
        (( check_only )) && return 0
        (( ! ${+probed[$real_file]} )) || continue
        probed[$real_file]=1

        # Version commands should see the system toolchain, not the project or shims.
        output=$(
          cd / || exit
          /usr/bin/env -i HOME="$HOME" PATH="$dir:$probe_path" LC_ALL=C GOTOOLCHAIN=local \
            DOTNET_CLI_TELEMETRY_OPTOUT=1 ${developer_dir:+DEVELOPER_DIR="$developer_dir"} \
            "$executable" "${probe[@]}" 2>&1
        ) || continue
        for version in ${(f)"$(_dotsh_mise_parse_external_versions "$tool" "$output")"}; do
          print -r -- "$version"$'\t'"$executable"
        done
      done
    done
    return $check_only
  }
}

_dotsh_mise_init_completion() {
  emulate -L zsh
  (( $+functions[compdef] )) || return 0
  _dotsh_mise_define_runtime_probes || return
  [[ $functions[_mise] == $functions[_dotsh_mise_completion] ]] && return 0

  local mise_command=${_DOTSH_MISE_COMMAND:-mise}
  local mise_cache_dir=${ZSH_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/zsh}
  local mise_completion_file="$mise_cache_dir/completions/_$mise_command"
  _dotsh_mise_prepare_completion_cache "$mise_command" "$mise_completion_file"

  # Wait to source and adapt the generated Mise function until it is requested.
  if [[ $mise_command == mise ]]; then
    functions -c _dotsh_mise_completion _mise
  else
    if [[ -s $mise_completion_file ]]; then
      builtin source "$mise_completion_file"
    else
      autoload -Uz _$mise_command
    fi
  fi
  compdef "_$mise_command" "$mise_command"
}

# Wrap mise to update .tool-versions on `mise use`; preserve its native completion
# for all subcommands outside the custom `mise use` version selector.
_dotsh_mise_native_completion() {
  if (( ! $+functions[_mise_orig] )); then
    local mise_command=${_DOTSH_MISE_COMMAND:-mise}
    local mise_cache_dir=${ZSH_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/zsh}
    local mise_completion_file="$mise_cache_dir/completions/_$mise_command"
    if [[ -s $mise_completion_file ]] && builtin source "$mise_completion_file" &&
       [[ $functions[_mise] != $functions[_dotsh_mise_completion] ]]; then
      _dotsh_mise_adapt_native_completion
      functions -c _mise _mise_orig
      functions -c _dotsh_mise_completion _mise
      _mise_orig "$@"
      return $?
    fi

    # Adapt the autoload body before its first completion, then capture the
    # function it defines and restore the wrapper.
    unfunction _mise 2>/dev/null
    autoload -Uz _mise
    if autoload +X _mise; then
      _dotsh_mise_adapt_native_completion
    fi
    _mise "$@"
    local completion_status=$?
    _dotsh_mise_adapt_native_completion
    functions -c _mise _mise_orig
    functions -c _dotsh_mise_completion _mise
    return $completion_status
  fi

  _mise_orig "$@"
}

_dotsh_mise_completion() {
  if [[ $words[2] == (use|u) ]]; then
    local idx=3
    [[ $words[3] == (-g|--global|--pin) ]] && idx=4

    if [[ ${words[$idx]} == *@* ]]; then
      local runtime=${words[$idx]%%@*} version executable
      local -A version_sources
      local -a versions specs descriptions

      while IFS= read -r version; do
        version_sources[$version]=''
      done < <(MISE_OFFLINE=1 command mise ls --installed --quiet -- "$runtime" |
        awk 'NF >= 2 && $2 != "system" {print $2}')

      while IFS=$'\t' read -r version executable; do
        if [[ -z ${version_sources[$version]} ]]; then
          version_sources[$version]=$executable
        fi
      done < <(_dotsh_mise_external_versions "$runtime")

      if (( ! $#version_sources )); then
        echo "⚠️ No versions installed for '$runtime'."
        echo "👉 Install with: mise install ${runtime}@<version>"
        return 1
      fi

      versions=(${(f)"$(printf '%s\n' "${(@k)version_sources}" | sort -V)"})
      for version in "${versions[@]}"; do
        specs+=("$runtime@$version")
        executable=${version_sources[$version]}
        # Lig uses the same description separator as Mise's native completer.
        descriptions+=("$runtime@$version${executable:+ -- detected at $executable}")
      done
      compadd -Q -S '' -V mise-versions -d descriptions -- "${specs[@]}"
      return 0
    fi

    local tool_prefix=${words[$idx]} tool
    local -aU available_tools candidates
    available_tools=(${(f)"$(MISE_OFFLINE=1 command mise ls --installed --quiet |
      awk -v prefix="$tool_prefix" 'NF >= 2 && $2 != "system" && index($1, prefix) == 1 {print $1}')"})
    candidates=("${(@k)_DOTSH_MISE_RUNTIME_BINS}")
    if [[ -n $tool_prefix ]]; then
      candidates+=("${(@k)_DOTSH_MISE_RUNTIME_NAMES}")
    fi
    for tool in "${candidates[@]}"; do
      [[ $tool == "$tool_prefix"* ]] || continue
      (( ${available_tools[(Ie)$tool]} )) && continue
      if _dotsh_mise_external_versions "$tool" --check; then
        available_tools+=("$tool")
      fi
    done
    (( $#available_tools )) || return 0
    local -a specs=(${^available_tools}'@')
    compadd -Q -S '' -- "${specs[@]}"
    return 0
  fi
  _dotsh_mise_native_completion "$@"
}

_dotsh_mise_defer_completion

# Translate mise runtime@version to asdf format and save to .tool-versions
_mise_runtime_to_asdf() {
  local spec="$1"
  local runtime="${spec%@*}"
  local version="${spec#*@}"
  local file=".tool-versions"

  if [[ "$2" == "-g" ]]; then
    file="$HOME/$file"
  fi

  if [[ "$runtime" == "$version" ]]; then
    # `mise use node` has no explicit version. Read only the selected
    # version from `mise current`; the runtime name must not leak into the
    # value written to .tool-versions.
    version=$(mise_orig current "$runtime" | awk 'NF {print $NF; exit}')
  fi

  if [[ "$runtime" == "node" ]]; then
    runtime="nodejs"
  fi

  [[ -n "$version" ]] || return 0
  [[ -f "$file" ]] || touch "$file"

  if [ $(uname -a | grep -ci Darwin) = 1 ]; then
    # macOS
    sed -i '' "/^$runtime /d" "$file"
  else  
    # Linux
    sed -i "/^$runtime /d" "$file"
  fi  

  print -r -- "$runtime $version" >> "$file"
}

_dotsh_refresh_mise_asdf_compat() {
  command sh "$DOTFILES_DIR/zsh/helpers/prepare-mise-cache.sh" --asdf-only
}

_dotsh_mise_use_file() {
  if [[ $1 == -g || $PWD == $HOME ]]; then
    print -r -- "${MISE_GLOBAL_CONFIG_FILE:-${MISE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mise}/config.toml}"
    return
  fi

  local dir=$PWD name
  while [[ $dir != / && $dir != $HOME ]]; do
    for name in "${MISE_DEFAULT_CONFIG_FILENAME:-mise.toml}" .mise.toml .config/mise.toml .config/mise/config.toml; do
      if [[ -f $dir/$name ]]; then
        print -r -- "$dir/$name"
        return
      fi
    done
    dir=${dir:h}
  done
  print -r -- "$PWD/${MISE_DEFAULT_CONFIG_FILENAME:-mise.toml}"
}

_dotsh_mise_system_bin() (
  local runtime=$1 version=$2 executable=$3 real=${3:A}
  local member source checksum bin
  local -a candidates=(${=_DOTSH_MISE_RUNTIME_BINS[$runtime]}) companions
  local -aU names
  names=("$candidates[1]")
  case $runtime in
    python) names=("${candidates[@]}"); companions=(pip pip3) ;;
    node) names=("${candidates[@]}"); companions=(npm npx corepack) ;;
    bun) companions=(bunx) ;;
    go) companions=(gofmt) ;;
    rust) companions=(cargo rustdoc rustfmt cargo-fmt cargo-clippy clippy-driver) ;;
    ruby) companions=(gem irb rdoc ri bundle bundler) ;;
    java)
      names=("${executable:t}")
      companions=(java javac jar javadoc jshell jlink jmod keytool)
      ;;
    fortran)
      names=("${executable:t}")
      case ${executable:t} in
        gfortran-*) names+=(gfortran) ;;
        flang-*) names+=(flang) ;;
      esac
      ;;
    r)
      names=("${executable:t}")
      companions=(R Rscript)
      ;;
    clang) companions=(clang++) ;;
    elixir) companions=(elixirc iex mix) ;;
    ghc) companions=(ghci ghc-pkg runghc runhaskell) ;;
    swift) companions=(swiftc) ;;
    kotlin) companions=(kotlin) ;;
    scala) companions=(scalac) ;;
  esac
  checksum=$(print -rn -- "$real" | command cksum) || return
  bin="${XDG_DATA_HOME:-$HOME/.local/share}/dotsh-mise/system/${runtime//:/_}/$version-${checksum%% *}/bin"
  command mkdir -p -- "$bin" || return
  for member in "${names[@]}" "${companions[@]}"; do
    source=$real
    if (( ! ${names[(Ie)$member]} )); then
      source="${real:h}/$member"
      if [[ $runtime == python && ${real:t} == python3.<-> ]]; then
        source="${real:h}/pip${${real:t}#python}"
      fi
      [[ -x $source ]] || continue
    fi
    [[ $bin/$member -ef $source ]] ||
      command ln -s -- "$source" "$bin/$member" ||
      [[ $bin/$member -ef $source ]] || return 1
  done
  print -r -- "$bin"
)

# Use config-only commands: even a linked core runtime can run its installer
# when selected through the native `mise use`.
_dotsh_mise_write_system_use() (
  local file=${1:A} runtime=$2 version=$3 bin=$4
  local marker="DOTSH_MISE_SYSTEM_${${(U)runtime}//:/_}" work draft old_bin placeholder directive
  local tool_key="tools.\"$runtime\"" alias_key="tool_alias.\"$runtime\"" lazy_bin="_dotsh_system_${runtime//:/_}"
  local -x MISE_OFFLINE=1 MISE_AUTO_INSTALL=false
  local -i needs_backend=0
  if [[ -n $bin && $runtime != *:* ]] &&
     ! command mise --no-config registry "$runtime" >/dev/null 2>&1 &&
     ! MISE_NO_ENV=1 command mise --cd "${file:h}" tool --backend "$runtime" >/dev/null 2>&1; then
    needs_backend=1
  fi
  local -a config_set
  command mkdir -p -- "${file:h}" || return
  local lock="$file.dotsh-mise-lock"
  command mkdir -- "$lock" || return
  trap 'command rmdir -- "$lock"' EXIT
  work=$(command mktemp -d "${file:h}/.dotsh-mise.XXXXXXXX") || return
  trap 'command rm -rf -- "$work"; command rmdir -- "$lock"' EXIT
  draft=$work/mise.toml
  if [[ -f $file ]]; then
    command cp -p -- "$file" "$work/original.toml" || return
    command cp -p -- "$work/original.toml" "$draft" || return
  else
    : > "$draft" || return
  fi
  # Leave config discovery in the calling project to the native activation hook.
  cd / || return
  local -x MISE_STATE_DIR="$work/state" MISE_TRUSTED_CONFIG_PATHS="$work"
  config_set=(mise config set --file "$draft")
  old_bin=$(command mise config get --file "$draft" "env.$marker" 2>/dev/null) || old_bin=''
  placeholder="__${marker}_PATH__"
  # Resolve after Mise loads tools so an explicit managed version can override
  # this default in a child project or a mise exec invocation.
  directive="{ path = \"{% if tools['$runtime'] is undefined or (tools['$runtime'].version is defined and tools['$runtime'].version == env.${marker}_VERSION) %}{{ env.$marker }}{% else %}/dev/null{% endif %}\", tools = true }"
  if [[ -n $bin ]]; then
    if [[ -z $old_bin ]]; then
      if command mise config get --file "$draft" "$tool_key.lazy_bins" >/dev/null 2>&1 ||
         command mise config get --file "$draft" "$tool_key.lazy" >/dev/null 2>&1; then
        print -ru2 -- "mise: $runtime already has a custom lazy tool configuration in $file"
        return 1
      fi
      command "${config_set[@]}" --append env._.path "$placeholder" || return
      # config set can append a string, but cannot append an inline TOML table.
      DOTSH_FROM="\"$placeholder\"" DOTSH_TO="$directive" /usr/bin/perl -pi -e \
        's/\Q$ENV{DOTSH_FROM}\E/$ENV{DOTSH_TO}/g' "$draft" || return
    fi
    if (( needs_backend )) &&
       ! command mise config get --file "$draft" "$alias_key.backend" >/dev/null 2>&1; then
      local backend
      backend=$(command mise config get --file "$draft" "$alias_key" 2>/dev/null) || backend=''
      if [[ $backend != [a-z]*:* || $backend == *[[:space:]]* ]]; then
        command "${config_set[@]}" --type string "$alias_key.backend" "asdf:$runtime" || return
        command "${config_set[@]}" --type string "env.${marker}_BACKEND" "asdf:$runtime" || return
      fi
    fi
    command "${config_set[@]}" --type string "env.$marker" "$bin" || return
    command "${config_set[@]}" --type string "env.${marker}_VERSION" "$version" || return
    command "${config_set[@]}" --type string "$tool_key.version" "$version" || return
    # Keep the version visible without installing it. A nonempty lazy_bins
    # overrides the registry's bootstrap shims for the real command names.
    command "${config_set[@]}" --type bool "$tool_key.lazy" true || return
    command "${config_set[@]}" --type list "$tool_key.lazy_bins" "$lazy_bin" || return
  else
    [[ -n $old_bin ]] || return 0
    DOTSH_FROM="$directive" DOTSH_TO="\"$placeholder\"" /usr/bin/perl -pi -e \
      's/\Q$ENV{DOTSH_FROM}\E/$ENV{DOTSH_TO}/g' "$draft" || return
    local path_config
    path_config=$(command mise config get --file "$draft" env._.path 2>/dev/null) || path_config=''
    if [[ $path_config == *"env.${marker}_VERSION"* ]]; then
      print -ru2 -- "mise: cannot remove the edited system PATH entry for $runtime"
      return 1
    fi
    command "${config_set[@]}" --remove env._.path "$placeholder" || return
    command "${config_set[@]}" --remove --type list "$tool_key.lazy_bins" "$lazy_bin" || return
    command "${config_set[@]}" --remove --type bool "$tool_key.lazy" true || return
    local owned_backend
    owned_backend=$(command mise config get --file "$draft" "env.${marker}_BACKEND" 2>/dev/null) || owned_backend=''
    if [[ -n $owned_backend ]]; then
      command "${config_set[@]}" --remove --type string "$alias_key.backend" "$owned_backend" || return
    fi
    command mise unset --file "$draft" "$marker" "${marker}_VERSION" "${marker}_BACKEND" || return
  fi
  if [[ -f $work/original.toml ]]; then
    command cmp -s -- "$work/original.toml" "$file" || return
  else
    [[ ! -e $file ]] || return 1
  fi
  command mv -f -- "$draft" "$file"
)

#export MISE_QUIET=1
mise () {
  if [[ "$1" == use || "$1" == u ]]; then
    shift
    local global_flag runtime_spec explicit_file arg
    local -a use_args=("$@") specs
    local -i simple=1
    while (( $# )); do
      arg=$1
      shift
      case $arg in
        -g|--global) global_flag=-g; explicit_file='' ;;
        -p|--path)
          if (( ! $# )); then simple=0; break; fi
          explicit_file=$1
          global_flag=''
          shift
          ;;
        --path=*) explicit_file=${arg#*=}; global_flag='' ;;
        --pin) ;;
        -*) simple=0; break ;;
        *) specs+=("$arg") ;;
      esac
    done
    local runtime probe_runtime requested selected executable bin file probe_version probe_executable active_executable marker
    local MATCH MBEGIN MEND
    local -a match
    if (( simple && $#specs == 1 )) && [[ $specs[1] == [a-zA-Z0-9]* ]]; then
      runtime_spec=$specs[1]
      _dotsh_mise_define_runtime_probes || return
      probe_runtime=$(_dotsh_mise_runtime_name "${runtime_spec%%@*}")
      runtime=$probe_runtime
      case $probe_runtime in gfortran|flang|ifx) runtime=fortran ;; esac
      if (( ${+_DOTSH_MISE_RUNTIME_BINS[$probe_runtime]} )); then
        if [[ -n $explicit_file && -d $explicit_file ]]; then
          file=$(cd -- "$explicit_file" && _dotsh_mise_use_file '') || return
        else
          file=${explicit_file:-$(_dotsh_mise_use_file "$global_flag")}
        fi
        requested=${runtime_spec#*@}
        local exact_pattern="^v?(${_DOTSH_MISE_VERSION})$"
        if [[ $requested == "$runtime_spec" || $requested =~ $exact_pattern ]]; then
          if [[ $requested == "$runtime_spec" ]]; then
            local -a probe_bins=(${=_DOTSH_MISE_RUNTIME_BINS[$probe_runtime]})
            active_executable=$(whence -p "$probe_bins[1]") || active_executable=''
          else
            requested=$match[1]
          fi
          while IFS=$'\t' read -r probe_version probe_executable; do
            [[ -n $probe_executable ]] || continue
            if [[ $requested == "$probe_version" ]]; then
              selected=$probe_version executable=$probe_executable
              break
            fi
            [[ $requested == "$runtime_spec" ]] || continue
            if [[ -z $executable || $probe_executable -ef $active_executable ]]; then
              selected=$probe_version executable=$probe_executable
            fi
            [[ $probe_executable -ef $active_executable ]] && break
          done < <(_dotsh_mise_external_versions "$probe_runtime")
        fi
      fi
    fi
    if [[ -n $executable ]]; then
      if [[ $file != *.toml ]]; then
        print -ru2 -- "mise: select a TOML config file to reuse the system runtime"
        return 1
      fi
      bin=$(_dotsh_mise_system_bin "$runtime" "$selected" "$executable") || return
      _dotsh_mise_write_system_use "$file" "$runtime" "$selected" "$bin" || return
      runtime_spec="$runtime@$selected"
    else
      mise_orig use "${use_args[@]}" || return "$?"
      marker="DOTSH_MISE_SYSTEM_${${(U)runtime}//:/_}"
      if [[ -n $file && -f $file ]] &&
         MISE_OFFLINE=1 MISE_AUTO_INSTALL=false command mise config get --file "$file" "env.$marker" >/dev/null 2>&1; then
        _dotsh_mise_write_system_use "$file" "$runtime" '' '' || return
      fi
    fi

    if [[ -n "$runtime_spec" && -z $explicit_file ]]; then
      _mise_runtime_to_asdf "$runtime_spec" "$global_flag"
    fi
    _dotsh_refresh_mise_asdf_compat || return
    typeset -gi _DOTSH_MISE_REFRESH_REQUIRED=1
  elif [[ "$1" == install || "$1" == i || "$1" == uninstall ||
          "$1" == prune || "$1" == upgrade || "$1" == up ]]; then
    #export MISE_QUIET=0
    mise_orig "$@"
    local mise_status=$?
    #export MISE_QUIET=1
    if (( mise_status == 0 )); then
      _dotsh_refresh_mise_asdf_compat || return
      typeset -gi _DOTSH_MISE_REFRESH_REQUIRED=1
    fi
    return $mise_status
  else
    mise_orig "$@"
    local mise_status=$?
    (( mise_status == 0 )) && typeset -gi _DOTSH_MISE_REFRESH_REQUIRED=1
    return $mise_status
  fi
}

unset __mise
