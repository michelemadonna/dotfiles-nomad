#!/bin/sh
# Install a packaged fragment for the current Mise. The main installer invokes this.
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
config_root=${MISE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mise}
target="$config_root/conf.d/dotsh-runtimes.toml"

if [ "${1:-}" = --disable ]; then
  if [ -L "$target" ]; then
    case $(readlink "$target") in
      "$root/generated/managed.toml"|"$root/generated/discovery.toml") rm "$target" ;;
    esac
  fi
  exit 0
fi

mise_bin=${1:-mise}
version=$("$mise_bin" --version | awk 'NR == 1 { print $1 }')
mode=$(printf '%s\n' "$version" | awk -F '[.-]' '
  $1 !~ /^[0-9]+$/ || $2 !~ /^[0-9]+$/ || $3 !~ /^[0-9]+$/ { exit }
  $1 > 2026 || ($1 == 2026 && ($2 > 12 || ($2 == 12 && $3 >= 2))) { print "discovery"; exit }
  $1 == 2026 && ($2 > 9 || ($2 == 9 && $3 >= 1)) { print "managed" }
')
if [ -z "$mode" ]; then
  sh "$0" --disable
  printf '%s\n' 'Mise runtime prompt requires Mise 2026.9.1 or later.' >&2
  exit 0
fi

mkdir -p "$config_root/conf.d"
if [ -e "$target" ] || [ -L "$target" ]; then
  if [ -L "$target" ]; then
    case $(readlink "$target") in
      "$root/generated/managed.toml"|"$root/generated/discovery.toml") ;;
      *) printf 'Keeping unmanaged Mise fragment: %s\n' "$target" >&2; exit 0 ;;
    esac
  else
    printf 'Keeping unmanaged Mise fragment: %s\n' "$target" >&2
    exit 0
  fi
fi

data_root=${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}
plugin="$data_root/plugins/dotsh-runtime-discovery"
if [ -L "$plugin" ] && [ "$(readlink "$plugin")" = "$root/plugin" ]; then
  :
elif [ -e "$plugin" ] || [ -L "$plugin" ]; then
  printf 'Keeping unmanaged Mise plugin: %s\n' "$plugin" >&2
  sh "$0" --disable
  exit 0
else
  "$mise_bin" plugins link dotsh-runtime-discovery "$root/plugin"
fi

source="$root/generated/$mode.toml"
if [ ! -L "$target" ] || [ "$(readlink "$target")" != "$source" ]; then
  scratch=$(mktemp -d "$config_root/conf.d/.dotsh-runtimes.XXXXXX")
  trap 'rm -rf "$scratch"' EXIT HUP INT TERM
  ln -s "$source" "$scratch/dotsh-runtimes.toml"
  mv -f "$scratch/dotsh-runtimes.toml" "$target"
fi
