#!/usr/bin/env zsh
# Focused tests for dotsh-runtime-link (mise/runtime-link/dotsh-runtime-link).
#
# Run with: zsh -f mise/runtime-link/test_dotsh_runtime_link.zsh

emulate -L zsh
setopt localoptions extendedglob

SCRIPT=${0:A:h}/dotsh-runtime-link

typeset -gi _t_pass=0 _t_fail=0

_t_pass() { print -r -- "ok   - $1"; _t_pass=$(( _t_pass + 1 )) }
_t_fail() { print -r -- "FAIL - $1"; [[ -n $2 ]] && print -r -- "       $2"; _t_fail=$(( _t_fail + 1 )) }

_t_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ $expected == "$actual" ]]; then
    _t_pass "$name"
  else
    _t_fail "$name" "expected [$expected] got [$actual]"
  fi
}

# Load the functions without running main.
source "$SCRIPT"

# --- unit: version parsing (exact version from the actual binary) ------------

_t_eq "parse python"        "3.11.9"  "$(_dotsh_link_parse_version python 'Python 3.11.9')"
_t_eq "parse node"          "22.14.0" "$(_dotsh_link_parse_version node 'v22.14.0')"
_t_eq "parse ruby"          "4.0.10"  "$(_dotsh_link_parse_version ruby 'ruby 4.0.10 (2026-01-01 revision abc) +PRISM')"
_t_eq "parse ruby patchlvl" "3.3.6"   "$(_dotsh_link_parse_version ruby 'ruby 3.3.6p108 (2025-01-01) [x86_64]')"
_t_eq "parse go"            "1.22.5"  "$(_dotsh_link_parse_version go 'go version go1.22.5 darwin/amd64')"
_t_eq "parse lua"           "5.5.1"   "$(_dotsh_link_parse_version lua 'Lua 5.5.1  Copyright (C) 1994-2026')"
_t_eq "parse java"          "17.0.13" "$(_dotsh_link_parse_version java 'openjdk version "17.0.13" 2026-01-01')"
_t_eq "parse java legacy8"  "8.0.292" "$(_dotsh_link_parse_version java 'openjdk version "1.8.0_292"')"
_t_eq "parse garbage"       ""        "$(_dotsh_link_parse_version python 'no version here')"
_t_eq "parse partial"       ""        "$(_dotsh_link_parse_version python 'Python 3')"

# --- unit: prefix resolution -------------------------------------------------

local _saved_ostype=$OSTYPE
unset DOTSH_LINK_HOMEBREW_PREFIXES HOMEBREW_PREFIX 2>/dev/null
OSTYPE=linux-gnu
_dotsh_link_homebrew_prefixes
_t_eq "no prefix found yields empty array" "0" "${#_dotsh_link_prefixes}"
_t_eq "no prefix found returns 1"         "1" "$(_dotsh_link_homebrew_prefixes; print -r -- $?)"
local _warnout
_warnout=$(_dotsh_link_main --runtime go 2>&1 >/dev/null)
if [[ $_warnout == *'no Homebrew prefix found'* ]]; then
  _t_pass "absence reported on stderr"
else
  _t_fail "absence not reported" "[$_warnout]"
fi
HOMEBREW_PREFIX=/custom/prefix
_dotsh_link_homebrew_prefixes
_t_eq "HOMEBREW_PREFIX respected" "/custom/prefix" "${_dotsh_link_prefixes[1]}"
HOMEBREW_PREFIX='/custom/prefix with space'
_dotsh_link_homebrew_prefixes
_t_eq "HOMEBREW_PREFIX with space kept atomic" "/custom/prefix with space" "${_dotsh_link_prefixes[1]}"
unset HOMEBREW_PREFIX
DOTSH_LINK_HOMEBREW_PREFIXES='/override/a:/override/b'
_dotsh_link_homebrew_prefixes
_t_eq "colon override first prefix"  "/override/a" "${_dotsh_link_prefixes[1]}"
_t_eq "colon override second prefix" "/override/b" "${_dotsh_link_prefixes[2]}"
DOTSH_LINK_HOMEBREW_PREFIXES='/override/a b::/override/c d:'
_dotsh_link_homebrew_prefixes
_t_eq "colon override keeps spaces" "/override/a b" "${_dotsh_link_prefixes[1]}"
_t_eq "colon override drops empties" "/override/c d" "${_dotsh_link_prefixes[2]}"
_t_eq "colon override length" "2" "${#_dotsh_link_prefixes}"
unset DOTSH_LINK_HOMEBREW_PREFIXES
OSTYPE=$_saved_ostype
unset _saved_ostype _warnout

# --- unit: dry-run command is shell-quoted -----------------------------------

MISE_DATA_DIR='/tmp/my data'
DOTSH_RUNTIME_LINK_MISE='/opt/my tools/mise'
_t_eq "link command shell-quotes paths" \
  'MISE_DATA_DIR=/tmp/my\ data MISE_NO_CONFIG=1 /opt/my\ tools/mise --no-config link go@1.2.3-brew /path\ with\ space/root' \
  "$(_dotsh_link_link_command go 1.2.3 '/path with space/root')"
unset MISE_DATA_DIR DOTSH_RUNTIME_LINK_MISE

# --- sandbox helpers ---------------------------------------------------------

_mkexe() {
  local p=$1
  shift
  mkdir -p "${p:h}"
  print -r -- '#!/bin/sh' > "$p"
  while (( $# )); do print -r -- "$1" >> "$p"; shift; done
  chmod +x "$p"
}

typeset -g SB_ROOT SB_HOME SB_XDG SB_DATA SB_HB SB_MISE SB_MISE_LOG SB_PATH

_sb_init() {
  SB_ROOT=$(mktemp -d)
  SB_HOME="$SB_ROOT/home"
  SB_XDG="$SB_ROOT/xdg"
  SB_DATA="$SB_ROOT/mise-data"
  SB_HB="$SB_ROOT/homebrew"
  SB_MISE="$SB_ROOT/fake-mise"
  SB_MISE_LOG="$SB_ROOT/mise-log"
  SB_PATH="$SB_ROOT/pathbin:/usr/bin:/bin"
  mkdir -p "$SB_HOME" "$SB_XDG" "$SB_DATA" "$SB_HB/opt" "$SB_HB/Cellar" "$SB_ROOT/pathbin"
  _mkexe "$SB_MISE" 'printf "%s\n" "$@" >> "${FAKE_MISE_LOG:?}"' 'exit "${FAKE_MISE_EXIT:-0}"'
}

typeset -g _run_status=0 _run_out=''
_run() {
  _run_out=$( env \
    HOME="$SB_HOME" \
    XDG_DATA_HOME="$SB_XDG" \
    MISE_DATA_DIR="$SB_DATA" \
    RUSTUP_HOME="$SB_HOME/.rustup" \
    UV_PYTHON_INSTALL_DIR="$SB_HOME/uv-python" \
    NVM_DIR="$SB_HOME/.nvm" \
    PYENV_ROOT="$SB_HOME/.pyenv" \
    RBENV_ROOT="$SB_HOME/.rbenv" \
    SDKMAN_DIR="$SB_HOME/.sdkman" \
    BUN_INSTALL="$SB_HOME/.bun" \
    DOTSH_LINK_HOMEBREW_PREFIXES="$SB_HB" \
    DOTSH_RUNTIME_LINK_MISE="$SB_MISE" \
    DOTSH_LINK_SCAN_PATH="${SB_SCAN_PATH:-}" \
    FAKE_MISE_LOG="$SB_MISE_LOG" \
    PATH="$SB_PATH" \
    zsh "$SCRIPT" "$@" 2>&1 )
  _run_status=$?
}

# Create an opt symlink (with its Cellar target + bin script) in one call.
#   $1 = opt basename (e.g. python@3.11), $2 = Cellar suffix (python@3.11/3.11.9),
#   $3 = bin subpath (e.g. bin/python3), rest = script body lines.
_opt_cellar() {
  local opt=$1 cellar_suffix=$2 bin_sub=$3
  shift 3
  local cellar="$SB_HB/Cellar/$cellar_suffix"
  _mkexe "$cellar/$bin_sub" "$@"
  ln -s "../Cellar/$cellar_suffix" "$SB_HB/opt/$opt"
}

# Homebrew versioned formulae (opt symlinks -> canonical Cellar roots).
_seed_homebrew() {
  _opt_cellar python@3.11  'python@3.11/3.11.9'                       bin/python3   'echo "Python 3.11.9"'
  _opt_cellar python@3     'python@3.12/3.12.0'                       bin/python3   'echo "Python 3.12.0"'
  _opt_cellar node@22      'node/22.14.0'                             bin/node      'echo "v22.14.0"'
  _opt_cellar go@1.22      'go/1.22.5'                                bin/go        'echo "go version go1.22.5 darwin/amd64"'
  _opt_cellar ruby@4.0     'ruby@4.0/4.0.10'                          bin/ruby      'echo "ruby 4.0.10 (2026-01-01 revision abc) +PRISM"'
  _opt_cellar lua@5.5      'lua/5.5.1'                                bin/lua       'echo "Lua 5.5.1  Copyright (C) 1994-2026"'
  _opt_cellar openjdk@17   'openjdk@17/17.0.13'                       libexec/openjdk.jdk/Contents/Home/bin/java  'echo "openjdk version \"17.0.13\"" >&2'
}

# Assert a (runtime, version, status) tuple appears in the last run's output.
_t_has() {
  local name=$1 r=$2 v=$3 st=$4 line
  local -a f
  while IFS= read -r line; do
    f=("${(@ps:\t:)line}")
    if [[ ${f[1]} == $r && ${f[2]} == $v && ${f[4]} == $st ]]; then
      _t_pass "$name"; return
    fi
  done <<< "$_run_out"
  _t_fail "$name" "missing $r/$v -> $st in:\n$_run_out"
}
_t_not_has() {
  local name=$1 r=$2 v=$3 line
  local -a f
  while IFS= read -r line; do
    f=("${(@ps:\t:)line}")
    if [[ ${f[1]} == $r && ${f[2]} == $v ]]; then
      _t_fail "$name" "unexpected $r/$v in:\n$_run_out"; return
    fi
  done <<< "$_run_out"
  _t_pass "$name"
}
_t_contains() {
  local name=$1 needle=$2
  if [[ $_run_out == *"$needle"* ]]; then
    _t_pass "$name"
  else
    _t_fail "$name" "missing [$needle] in:\n$_run_out"
  fi
}
# Assert a record's root is the canonical Cellar path (not the mutable opt link).
_t_root_cellar() {
  local name=$1 r=$2 v=$3 suffix=$4 line
  local -a f
  while IFS= read -r line; do
    f=("${(@ps:\t:)line}")
    [[ ${f[1]} == $r && ${f[2]} == $v ]] || continue
    local root=${f[5]}
    if [[ $root == *"/Cellar/$suffix" && $root != *"/opt/"* ]]; then
      _t_pass "$name"
    else
      _t_fail "$name" "root [$root] is not the Cellar path /Cellar/$suffix"
    fi
    return
  done <<< "$_run_out"
  _t_fail "$name" "no record $r/$v"
}

# --- integration: discovery resolves to canonical Cellar roots ---------------

_sb_init
_seed_homebrew
_run

_t_has "go linkable"         go     1.22.5  link
_t_has "node linkable"       node   22.14.0 link
_t_has "java linkable"       java   17.0.13 link
_t_has "ruby linkable"       ruby   4.0.10  link
_t_has "lua linkable"        lua    5.5.1   link
_t_has "python@3.11 link"    python 3.11.9  link
_t_not_has "alias python@3 skipped" python 3.12.0

_t_root_cellar "go root is Cellar"     go    1.22.5  "go/1.22.5"
_t_root_cellar "node root is Cellar"   node  22.14.0 "node/22.14.0"
_t_root_cellar "java root is Cellar"   java  17.0.13 "openjdk@17/17.0.13/libexec/openjdk.jdk/Contents/Home"

_t_eq "read-only run returns 0" "0" "$_run_status"
[[ -f $SB_MISE_LOG ]] && _t_fail "read-only must not invoke mise" "log present" || _t_pass "read-only does not invoke mise"

# --- integration: conflict / idempotency / stale -----------------------------

_sb_init
_seed_homebrew
mkdir -p "$SB_DATA/installs/node" "$SB_DATA/installs/python" "$SB_DATA/installs/go"
ln -s "$SB_HB/Cellar/node/22.14.0" "$SB_DATA/installs/node/22.14.0"   # already linked
mkdir -p "$SB_DATA/installs/python/3.11.9"                            # managed install
ln -s "$SB_ROOT/gone-goroot" "$SB_DATA/installs/go/9.9.9"             # dangling -> stale
_run

_t_has "node already linked (idempotent)" node   22.14.0 linked
_t_has "python retains managed alongside suffixed candidate" python 3.11.9 link
_t_contains "unsuffixed managed version reported" "existing unsuffixed version 3.11.9 preserved"
_t_has "stale go link reported"            go     9.9.9   stale

# --- integration: --link runs native mise link; --dry-run does not -----------

_sb_init
_seed_homebrew   # go@1.22 present, nothing pre-installed

_run --link --runtime go
_t_has "link marks go linked" go 1.22.5 linked
_t_eq  "mise invoked once (4 argv lines)" "4" "$(wc -l < "$SB_MISE_LOG" 2>/dev/null | tr -d ' ')"
_go_root="$SB_HB/Cellar/go/1.22.5"; _go_root=${_go_root:A}
_t_eq  "mise argv correct" $'--no-config\nlink\ngo@1.22.5-brew\n'"$_go_root" "$(cat "$SB_MISE_LOG")"

# --- integration: --dry-run shows the exact shell-quoted command, no write ---

_sb_init
_seed_homebrew
_run --dry-run --runtime go
_go_root="$SB_HB/Cellar/go/1.22.5"; _go_root=${_go_root:A}
_t_contains "dry-run shows exact command" \
  "MISE_DATA_DIR=$SB_DATA MISE_NO_CONFIG=1 $SB_MISE --no-config link go@1.22.5-brew $_go_root"
if [[ -f $SB_MISE_LOG ]]; then
  _t_fail "dry-run writes nothing" "log present"
else
  _t_pass "dry-run writes nothing"
fi

# --- integration: JSON output is valid and correct ---------------------------

_sb_init
_seed_homebrew
_run --json --runtime go
if (( $+commands[python3] )); then
  local pyout
  pyout=$(print -r -- "$_run_out" | python3 -c \
    'import sys,json; d=json.load(sys.stdin); print(len(d), d[0]["runtime"], d[0]["version"], d[0]["status"], "Cellar" in d[0]["root"])' 2>&1)
  _t_eq "json parses and fields" "1 go 1.22.5 link True" "$pyout"
else
  _t_pass "json parses (python3 unavailable; skipped)"
fi
_run --dry-run --json --runtime go
if (( $+commands[python3] )); then
  pyout=$(print -r -- "$_run_out" | python3 -c \
    'import sys,json; d=json.load(sys.stdin); print(len(d), d[0]["status"])' 2>&1)
  _t_eq "dry-run json stays valid" "1 link" "$pyout"
else
  _t_pass "dry-run json valid (python3 unavailable; skipped)"
fi

# --- integration: --runtime filter and unknown runtime ------------------------

_sb_init
_seed_homebrew
_run --runtime node
_t_has "runtime filter keeps node" node 22.14.0 link
_t_not_has "runtime filter excludes go" go 1.22.5

_run --runtime cobol
_t_eq "unknown runtime exits 2" "2" "$_run_status"

# --- integration: HOMEBREW_PREFIX drives discovery (no override) -------------

_sb_init
_seed_homebrew
_run_out=$( env HOME="$SB_HOME" XDG_DATA_HOME="$SB_XDG" MISE_DATA_DIR="$SB_DATA" \
  HOMEBREW_PREFIX="$SB_HB" DOTSH_RUNTIME_LINK_MISE="$SB_MISE" FAKE_MISE_LOG="$SB_MISE_LOG" \
  PATH="$SB_PATH" zsh "$SCRIPT" --runtime go 2>&1 )
_run_status=$?
_t_has "HOMEBREW_PREFIX drives discovery" go 1.22.5 link

# --- integration: a Homebrew prefix containing spaces is discovered ----------

_sb_init
local _space_hb="$SB_ROOT/home brew"
mkdir -p "$_space_hb/opt" "$_space_hb/Cellar/go/1.22.5/bin"
_mkexe "$_space_hb/Cellar/go/1.22.5/bin/go" 'echo "go version go1.22.5 darwin/amd64"'
ln -s "../Cellar/go/1.22.5" "$_space_hb/opt/go@1.22"
_run_out=$( env HOME="$SB_HOME" XDG_DATA_HOME="$SB_XDG" MISE_DATA_DIR="$SB_DATA" \
  HOMEBREW_PREFIX="$_space_hb" DOTSH_RUNTIME_LINK_MISE="$SB_MISE" FAKE_MISE_LOG="$SB_MISE_LOG" \
  PATH="$SB_PATH" zsh "$SCRIPT" --runtime go 2>&1 )
_run_status=$?
_t_has "space-prefix discovery resolves go" go 1.22.5 link

# --- integration: dotsh-mise/system proxies are never registered -------------

_sb_init
_seed_homebrew
# A legacy proxy layout (symlink farm re-pointing at Cellar binaries).
mkdir -p "$SB_XDG/dotsh-mise/system/python/3.9.6-123/bin"
_mkexe "$SB_XDG/dotsh-mise/system/python/3.9.6-123/bin/python3" 'exit 0'
_run
_t_not_has "system proxy python excluded" python 3.9.6
_t_not_has "no system source records"      python 3.9.6
if [[ $_run_out == *$'\t'system$'\t'* ]]; then
  _t_fail "a system-source record was emitted" "$_run_out"
else
  _t_pass "no system-source record emitted"
fi

# --- integration: non-Cellar and mismatched roots are unsupported ------------

_sb_init
_seed_homebrew
# python@3.13 resolves outside <prefix>/Cellar.
mkdir -p "$SB_ROOT/outside/bin"
_mkexe "$SB_ROOT/outside/bin/python3" 'echo "Python 3.13.0"'
ln -s "../../outside" "$SB_HB/opt/python@3.13"
# python@3.14 resolves to a Cellar root whose binary reports a different version.
_opt_cellar python@3.14 'python@3.14/3.14.0' bin/python3 'echo "Python 3.14.9"'
_run --runtime python

_t_has "non-Cellar root unsupported"        python 3.13   unsupported
_t_has "version mismatch unsupported"       python 3.14.9 unsupported

# --- safety: nothing on PATH is ever executed for discovery -------------------

_sb_init
_seed_homebrew
_mkexe "$SB_ROOT/pathbin/go" "echo ran > \"$SB_ROOT/decoy-ran\""
_run --runtime go
[[ -f $SB_ROOT/decoy-ran ]] && _t_fail "PATH executable was executed during discovery" || _t_pass "no PATH executable executed during discovery"
_t_has "still resolves verified root" go 1.22.5 link

# --- integration: --link propagates a failed link as exit status 1 -----------

_sb_init
_seed_homebrew
_run_out=$( env \
  HOME="$SB_HOME" XDG_DATA_HOME="$SB_XDG" MISE_DATA_DIR="$SB_DATA" \
  DOTSH_LINK_HOMEBREW_PREFIXES="$SB_HB" DOTSH_RUNTIME_LINK_MISE="$SB_MISE" \
  FAKE_MISE_LOG="$SB_MISE_LOG" FAKE_MISE_EXIT=1 PATH="$SB_PATH" \
  zsh "$SCRIPT" --link --runtime go 2>&1 )
_run_status=$?
_t_eq "--link failure exits 1" "1" "$_run_status"
_t_has "failed link marked error" go 1.22.5 error

# --- integration: duplicate opt symlinks dedupe to a single candidate ---------

_sb_init
_seed_homebrew
# A second opt symlink (python@3.11.9) resolves to the same Cellar root as
# python@3.11; both probe to 3.11.9 and must not produce two candidates.
ln -s "../Cellar/python@3.11/3.11.9" "$SB_HB/opt/python@3.11.9"
_run --json --runtime python
if (( $+commands[python3] )); then
  pyout=$(print -r -- "$_run_out" | python3 -c \
    'import sys,json; d=json.load(sys.stdin); rs=[r for r in d if r["version"]=="3.11.9"]; print(len(rs), rs[0]["status"])' 2>&1)
  _t_eq "duplicate candidate deduped to one" "1 link" "$pyout"
else
  _t_pass "duplicate candidate deduped (python3 unavailable; skipped)"
fi
_run --link --runtime python
_t_eq "dedup links once (4 argv lines)" "4" "$(wc -l < "$SB_MISE_LOG" 2>/dev/null | tr -d ' ')"

# --- integration: same runtime+version at distinct roots is ambiguous ---------

_sb_init
_seed_homebrew
# A second, distinct Cellar root advertises the same python 3.11.9; neither
# may be auto-linked, and mise must not be invoked for either.
_opt_cellar python@3.11.9 'python@3.11.9/3.11.9' bin/python3 'echo "Python 3.11.9"'
_run --link --runtime python
local _amb_count=0 _amb_line
local -a _amb_f
while IFS= read -r _amb_line; do
  _amb_f=("${(@ps:\t:)_amb_line}")
  [[ ${_amb_f[1]} == python && ${_amb_f[2]} == 3.11.9 && ${_amb_f[4]} == conflict ]] && _amb_count=$((_amb_count+1))
done <<< "$_run_out"
_t_eq "both ambiguous roots marked conflict" "2" "$_amb_count"
if [[ -f $SB_MISE_LOG ]]; then
  _t_fail "ambiguous: mise must not be invoked" "log present"
else
  _t_pass "ambiguous: mise not invoked"
fi

# --- integration: dedupe keys stay unambiguous when a root contains '|' ------

_sb_init
_seed_homebrew
# A distinct Cellar root whose directory name contains the '|' delimiter; it
# must not collapse with the other 3.11.9 root, and must be detected as
# ambiguous (never auto-linked).
_opt_cellar python@3.11.9 'python@3.11|9/3.11.9' bin/python3 'echo "Python 3.11.9"'
_run --link --runtime python
local _bar_count=0 _bar_line
local -a _bar_f
while IFS= read -r _bar_line; do
  _bar_f=("${(@ps:\t:)_bar_line}")
  [[ ${_bar_f[1]} == python && ${_bar_f[2]} == 3.11.9 && ${_bar_f[4]} == conflict ]] && _bar_count=$((_bar_count+1))
done <<< "$_run_out"
_t_eq "'|' in root does not collapse records" "2" "$_bar_count"
if [[ -f $SB_MISE_LOG ]]; then
  _t_fail "'|' in root: mise must not be invoked" "log present"
else
  _t_pass "'|' in root: mise not invoked"
fi

# --- integration: dry-run JSON exposes the exact proposed command ------------

_sb_init
_seed_homebrew
_run --dry-run --json --runtime go
if (( $+commands[python3] )); then
  pyout=$(print -r -- "$_run_out" | python3 -c \
    'import sys,json; d=json.load(sys.stdin); r=d[0]; c=r.get("command",""); print(r["status"], c.startswith("MISE_DATA_DIR="), "link go@1.22.5" in c)' 2>&1)
  _t_eq "dry-run json has exact command" "link True True" "$pyout"
else
  _t_pass "dry-run json command (python3 unavailable; skipped)"
fi
if [[ -f $SB_MISE_LOG ]]; then
  _t_fail "dry-run json writes nothing" "log present"
else
  _t_pass "dry-run json writes nothing"
fi

# --- provider discovery and source-specific names -----------------------------

_sb_init
_mkexe "$SB_HOME/uv-python/cpython-3.12.2-macos-x86_64/bin/python3" 'echo "Python 3.12.2"'
_mkexe "$SB_HOME/.pyenv/versions/3.11.9/bin/python3" 'echo "Python 3.11.9"'
_mkexe "$SB_HOME/.nvm/versions/node/v22.14.0/bin/node" 'echo "v22.14.0"'
_mkexe "$SB_HOME/.rbenv/versions/3.3.6/bin/ruby" 'echo "ruby 3.3.6 (test)"'
_mkexe "$SB_HOME/.sdkman/candidates/java/17.0.13-tem/bin/java" 'echo "openjdk version \"17.0.13\""'
_mkexe "$SB_HOME/.rustup/toolchains/1.82.0-x86_64/bin/rustc" 'echo "rustc 1.82.0 (test)"'
_mkexe "$SB_HOME/.bun/bin/bun" 'echo 1.2.3'
_run --runtime python
_t_has 'uv python found' python 3.12.2 link
_t_contains 'uv suffix shown' '3.12.2-uv'
_t_has 'pyenv python found' python 3.11.9 link
_run --runtime node
_t_has 'nvm node found' node 22.14.0 link
_t_contains 'nvm suffix shown' '22.14.0-nvm'
_run --runtime ruby
_t_has 'rbenv ruby found' ruby 3.3.6 link
_run --runtime java
_t_has 'sdkman java found' java 17.0.13 link
_run --runtime rust
_t_has 'versioned rustup found' rust 1.82.0 link
_run --runtime bun
_t_has 'mutable bun is not linked' bun 1.2.3 unsupported

_sb_init
_mkexe "$SB_ROOT/external/3.12.2/bin/python3" 'echo "Python 3.12.2"'
SB_SCAN_PATH="$SB_ROOT/external/3.12.2/bin"
_run --runtime python --dry-run
_t_contains 'external versioned PATH command' 'python@3.12.2-external'
_mkexe "$SB_ROOT/mutable/bin/python3" 'echo "Python 3.12.2"'
SB_SCAN_PATH="$SB_ROOT/mutable/bin"
_run --runtime python
_t_has 'mutable PATH root rejected' python 3.12.2 unsupported
unset SB_SCAN_PATH

_sb_init
_mkexe "$SB_ROOT/foreign/1.82.0/bin/rustc" 'echo "rustc 1.82.0 (test)"'
mkdir -p "$SB_HOME/.rustup/toolchains"
ln -s "$SB_ROOT/foreign/1.82.0" "$SB_HOME/.rustup/toolchains/1.82.0"
_run --runtime rust
_t_contains 'rustup symlink root rejected' 'provider root is a mutable symlink'

_sb_init
_mkexe "$SB_ROOT/foreign/node" 'echo "v22.14.0"'
mkdir -p "$SB_HOME/.nvm/versions/node/v22.14.0/bin"
ln -s "$SB_ROOT/foreign/node" "$SB_HOME/.nvm/versions/node/v22.14.0/bin/node"
_run --runtime node
_t_has 'provider binary escaping root rejected' node v22.14.0 probe-failed

_sb_init
_mkexe "$SB_ROOT/3.12.2/python3" 'echo "Python 3.12.2"'
SB_SCAN_PATH="$SB_ROOT/3.12.2"
_run --runtime python
_t_contains 'PATH binary outside bin rejected' 'not in a verified bin directory'
unset SB_SCAN_PATH

if _dotsh_provider_versioned_leaf 1.2.3.4 1.2.3 || _dotsh_provider_versioned_leaf 99.1.2.3 1.2.3; then
  _t_fail 'version must match directory boundary' 'accepted a different version'
else
  _t_pass 'version must match directory boundary'
fi

_dotsh_link_records=()
_dotsh_link_add python 3.12.2 /tmp/shared uv link ''
_dotsh_link_add python 3.12.2 /tmp/shared pyenv link ''
_dotsh_link_guard_ambiguous
_t_eq 'conflicting provider attribution rejected' conflict "${_dotsh_link_records[5]}"
_t_eq 'both ambiguous providers rejected' conflict "${_dotsh_link_records[11]}"

# --- summary ------------------------------------------------------------------

print -r -- ''
print -r -- "$_t_pass passed, $_t_fail failed"
(( _t_fail == 0 )) || exit 1
