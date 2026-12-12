#!/usr/bin/env zsh
# Tests for zsh/helpers/mise-use-completion.zsh.
#
# Run with: zsh tests/test_mise_use_completion.zsh
#
# Builds an isolated fixture mise installs tree, then drives
# `_dotsh_mise_use_completion` directly with a stubbed `compadd` and a stubbed
# native `_mise`, asserting that only actually-installed runtimes/versions are
# proposed and that everything else falls back to the native completer.
#
# The completion function is driven with a manually-populated `words`/`CURRENT`
# rather than through zpty, because no reliable PTY is available here. The `@`
# in `tool@version` is a single completion word (zsh does not split on `@`), the
# same assumption the prior `_dotsh_mise_completion` used.

emulate -RL zsh
setopt extended_glob

# Repo root (parent of tests/), independent of the caller's CWD.
typeset -g REPO_ROOT=${0:A:h:h}

# --- Minimal test harness ---------------------------------------------------

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -ga FAILURES=()

_t_ok()   { (( TESTS_PASSED++ )) }
_t_fail() { (( TESTS_FAILED++ )); FAILURES+=("$1"); print -u2 "FAIL: $1" }

_assert_match() {
  (( ${_CAPTURED_MATCHES[(Ie)$1]} )) && _t_ok || \
    _t_fail "expected match '$1'; got: ${(j:,:)_CAPTURED_MATCHES}"
}
_assert_no_match() {
  (( ${_CAPTURED_MATCHES[(Ie)$1]} )) && \
    _t_fail "unexpected match '$1'; got: ${(j:,:)_CAPTURED_MATCHES}" || _t_ok
}
_assert_true()  { (( $1 )) && _t_ok || _t_fail "expected truthy: $1" }
_assert_false() { (( $1 )) && _t_fail "expected falsy: $1" || _t_ok }

# --- Isolated fixture -------------------------------------------------------

typeset -g TEST_ROOT=${TMPDIR:-/tmp}/dotsh-mise-completion.$$
export MISE_DATA_DIR=$TEST_ROOT/data
export MISE_CONFIG_DIR=$TEST_ROOT/config
export MISE_CACHE_DIR=$TEST_ROOT/cache
export MISE_STATE_DIR=$TEST_ROOT/state
export HOME=$TEST_ROOT/home
export XDG_DATA_HOME=$TEST_ROOT/xdg-data
export XDG_CONFIG_HOME=$TEST_ROOT/xdg-config
export XDG_CACHE_HOME=$TEST_ROOT/xdg-cache

command mkdir -p "$MISE_DATA_DIR/installs" "$MISE_CONFIG_DIR" "$MISE_CACHE_DIR" \
  "$MISE_STATE_DIR" "$HOME" "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"

cleanup() { command rm -rf "$TEST_ROOT" }
trap cleanup EXIT

# Run mise from a config-free directory so the caller's dotfiles checkout (and
# any ~/.config/mise symlink) cannot leak into the listing under test.
cd "$TEST_ROOT" || exit 1

# Fixture builders: $1=tool  $2=version  $3=optional target (for links/aliases)
_fixture_install() { command mkdir -p "$MISE_DATA_DIR/installs/$1/$2" }
_fixture_broken()  { command mkdir -p "$MISE_DATA_DIR/installs/$1"; command ln -sf /nonexistent "$MISE_DATA_DIR/installs/$1/$2" }
_fixture_alias()   { command mkdir -p "$MISE_DATA_DIR/installs/$1"; command ln -sf "./$3" "$MISE_DATA_DIR/installs/$1/$2" }
_fixture_link()    { command mkdir -p "$MISE_DATA_DIR/installs/$1" "$3"; command ln -sf "$3" "$MISE_DATA_DIR/installs/$1/$2" }

# --- Stubs ------------------------------------------------------------------

typeset -ga _CAPTURED_MATCHES=()
typeset -gi _MISE_CALLED=0
typeset -g  _COMPDEF_ARGS=

compadd() { _CAPTURED_MATCHES+=("${(@)argv}"); return 0 }
_mise()   { (( _MISE_CALLED++ )); return 0 }
compdef() { _COMPDEF_ARGS="${(j: :)${(@)argv}}"; return 0 }

# Ensure mise is hashed so the helper's `$+commands[mise]` guard passes.
hash mise 2>/dev/null || { print -u2 "SKIP: mise not on PATH"; exit 0 }

# Source the helper under test (compdef/compadd/_mise are stubbed above).
builtin source "$REPO_ROOT/zsh/helpers/mise-use-completion.zsh"

# Drive one completion. Args are the full `words` array; the last is the current
# word and becomes $PREFIX.
_complete() {
  local -a w=("$@")
  words=("${(@)w}")
  CURRENT=$#w
  PREFIX=$w[$#w]
  SUFFIX=''
  _CAPTURED_MATCHES=()
  _MISE_CALLED=0
  _dotsh_mise_use_completion
  typeset -gi _LAST_STATUS=$?
}

# --- Test cases -------------------------------------------------------------

## Empty installs tree: no suggestions, and no crash.
_complete mise use ''
_assert_false $(( ${#_CAPTURED_MATCHES} ))
_assert_true  $(( _LAST_STATUS == 1 ))

## Real installs: tool names with a trailing `@` are proposed; broken symlinks
## and partial-version aliases are not.
_fixture_install node 1.2.4
_fixture_install python 3.12.16
_fixture_broken  node 1.2.3        # broken symlink -> /nonexistent
_fixture_alias   node latest 1.2.4 # partial-version alias
_fixture_alias   node 1      1.2.4

_complete mise use ''
_assert_match 'node@'
_assert_match 'python@'
_assert_no_match 'node@1.2.3'
_assert_no_match 'latest@'
_assert_no_match '1@'

## Prefix filtering for tool names.
_complete mise use 'py'
_assert_match 'python@'
_assert_no_match 'node@'

## Version completion after `@` suggests only exact installed versions.
_complete mise use 'node@'
_assert_match 'node@1.2.4'
_assert_no_match 'node@1.2.3'

## `--global` (and other boolean flags) before the tool do not break it.
_complete mise use --global 'node@'
_assert_match 'node@1.2.4'
_assert_no_match 'node@1.2.3'

## A value-taking flag before the tool is skipped.
_complete mise use -p "$TEST_ROOT/conf.toml" 'node@'
_assert_match 'node@1.2.4'

## Value-taking flags from the current `mise use --help` (-C/--cd, -E,
## --minimum-release-age, --remove): the value slot defers to the native
## completer, and tool/version completion resumes after the value.

### -C / --cd (global, <DIR>)
_complete mise use -C ''
_assert_true  $(( _MISE_CALLED == 1 ))
_assert_false $(( ${#_CAPTURED_MATCHES} ))
_complete mise use -C "$TEST_ROOT/sub" 'node@'
_assert_match 'node@1.2.4'

_complete mise use --cd ''
_assert_true  $(( _MISE_CALLED == 1 ))
_assert_false $(( ${#_CAPTURED_MATCHES} ))
_complete mise use --cd "$TEST_ROOT/sub" 'node@'
_assert_match 'node@1.2.4'

### -E (global, <ENV>)
_complete mise use -E ''
_assert_true  $(( _MISE_CALLED == 1 ))
_assert_false $(( ${#_CAPTURED_MATCHES} ))
_complete mise use -E staging 'node@'
_assert_match 'node@1.2.4'

### --minimum-release-age (<MINIMUM_RELEASE_AGE>)
_complete mise use --minimum-release-age ''
_assert_true  $(( _MISE_CALLED == 1 ))
_assert_false $(( ${#_CAPTURED_MATCHES} ))
_complete mise use --minimum-release-age 90d 'node@'
_assert_match 'node@1.2.4'

### --remove (<TOOL>)
_complete mise use --remove ''
_assert_true  $(( _MISE_CALLED == 1 ))
_assert_false $(( ${#_CAPTURED_MATCHES} ))
_complete mise use --remove node 'python@'
_assert_match 'python@3.12.16'

## Partial flag and flag-value positions fall back to the native completer.
_complete mise use '--g'
_assert_true  $(( _MISE_CALLED == 1 ))
_assert_false $(( ${#_CAPTURED_MATCHES} ))

_complete mise use -p ''
_assert_true  $(( _MISE_CALLED == 1 ))
_assert_false $(( ${#_CAPTURED_MATCHES} ))

## Non-`use` subcommands fall back to the native completer.
_complete mise install ''
_assert_true  $(( _MISE_CALLED == 1 ))
_assert_false $(( ${#_CAPTURED_MATCHES} ))

_complete mise ls ''
_assert_true  $(( _MISE_CALLED == 1 ))
_assert_false $(( ${#_CAPTURED_MATCHES} ))

## Native-linked (`mise link`) entries are preserved as installed versions.
_fixture_link ruby 4.0.10 "$TEST_ROOT/external-ruby"
_complete mise use 'ruby@'
_assert_match 'ruby@4.0.10'

## Regression: the listing must run with MISE_NO_CONFIG. An active config (even
## a broken one) would otherwise make `mise ls` fail and drop every suggestion,
## or let a legacy plugin trigger runtime probes. With MISE_NO_CONFIG set, the
## invalid config below is ignored and the installed version still appears.
printf 'this is [ not valid toml ====\n' > "$MISE_CONFIG_DIR/config.toml"
_complete mise use 'node@'
_assert_match 'node@1.2.4'

## The wrapper is registered against `mise`, not left to the native completer.
_assert_true $(( ${+functions[_dotsh_mise_use_completion]} ))
_assert_true $(( $_COMPDEF_ARGS[(I)_dotsh_mise_use_completion] ))

# --- Summary ----------------------------------------------------------------

print -- "passed=$TESTS_PASSED failed=$TESTS_FAILED"
if (( TESTS_FAILED )); then
  print -u2 -- "failures:"
  print -u2 -l -- "${FAILURES[@]}"
  exit 1
fi
print -- "OK"
