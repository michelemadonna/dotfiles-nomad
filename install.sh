#!/bin/sh

set -eu

# Override DOTFILES_REPO_URL when installing a fork or alternate checkout.
DEFAULT_REPO_URL="https://github.com/michelemadonna/dotfiles-nomad.git"
REPO_URL=${DOTFILES_REPO_URL:-$DEFAULT_REPO_URL}
DOTFILES_DIR=${DOTFILES_DIR:-"$HOME/.dotfiles"}
MODE=interactive
CONFIG_FILE=
CONFIG_PROMPT=
CONFIG_EDITOR=
CONFIG_SHOW_FASTFETCH=
CONFIG_USE_MISE=
CONFIG_USE_FZF=
CONFIG_OMP_INSTALL_METHOD=
CONFIG_FASTFETCH_INSTALL_METHOD=
CONFIG_MISE_INSTALL_METHOD=
CONFIG_LIG_INSTALL_METHOD=
CONFIG_LOAD_SSH_KEY=
CONFIG_SHOW_SSH_KEY=
CONFIG_ASKPASS_REQUIRE=
CONFIG_INTEL_PACKAGE_MANAGER=
BASE_PACKAGES_MARKER_VERSION=4
PLATFORM=
PACKAGE_MANAGER=
MACOS_ARCH=
INTEL_HOMEBREW_NOTICE='Homebrew on Intel is Tier 3 as of September 2026. With no CI coverage or new Intel bottles (prebuilt packages), some formulae may build from source or fail. Homebrew plans to stop running on Intel in or after September 2027. Choose MacPorts for a setup you plan to use in 2028.'
MACPORTS_PREFIX=/opt/local
MACPORTS_PORT=/opt/local/bin/port
MACPORTS_RELEASE_API=https://api.github.com/repos/macports/macports-base/releases/latest
SYSTEM_INSTALLER=/usr/sbin/installer
XCODE_SELECT=/usr/bin/xcode-select
XCRUN=/usr/bin/xcrun
SOFTWAREUPDATE=/usr/sbin/softwareupdate
SYSTEM_GIT=/usr/bin/git
COMMAND_LINE_TOOLS_DIR=/Library/Developer/CommandLineTools
COMMAND_LINE_TOOLS_PLACEHOLDER=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress

COLOR_CYAN=$(printf '\033[36m')
COLOR_YELLOW=$(printf '\033[33m')
COLOR_GREEN=$(printf '\033[32m')
COLOR_RED=$(printf '\033[31m')
COLOR_BOLD=$(printf '\033[1m')
COLOR_RESET=$(printf '\033[0m')

case ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} in
  *UTF-8* | *utf8*)
    FRAME_TOP_LEFT='╭'
    FRAME_TOP_RIGHT='╮'
    FRAME_BOTTOM_LEFT='╰'
    FRAME_BOTTOM_RIGHT='╯'
    FRAME_HORIZONTAL='─'
    FRAME_VERTICAL='│'
    ICON_WIZARD='◆'
    ICON_INFO='●'
    ICON_SUCCESS='✓'
    ICON_ERROR='✕'
    ICON_OPTION='○'
    ICON_SELECTED='●'
    ICON_CONTINUE='→'
    ICON_RESTART='↻'
    ICON_QUIT='×'
    ICON_SECTION='▸'
    ;;
  *)
    FRAME_TOP_LEFT='+'
    FRAME_TOP_RIGHT='+'
    FRAME_BOTTOM_LEFT='+'
    FRAME_BOTTOM_RIGHT='+'
    FRAME_HORIZONTAL='-'
    FRAME_VERTICAL='|'
    ICON_WIZARD=
    ICON_INFO=
    ICON_SUCCESS=
    ICON_ERROR=
    ICON_OPTION=
    ICON_SELECTED='*'
    ICON_CONTINUE='>'
    ICON_RESTART=
    ICON_QUIT='x'
    ICON_SECTION='>'
    ;;
esac

UI_WIDTH=80
UI_INNER_WIDTH=76
UI_FDS_OPEN=false
UI_TTY_STATE=
TEMP_PACKAGE_FILE=
TEMP_CLT_PLACEHOLDER=
TEMP_DOWNLOAD_DIR=
MENU_VALUE=
UI_ERROR=

usage() {
  usage_text=$(printf '%s\n       %s' \
    "$0 [non-interactive|--non-interactive] [--conf FILE]" \
    "$0 --help")
  log_box "$COLOR_YELLOW" "$(icon_label "$ICON_CONTINUE" 'USAGE')" "$usage_text"
}

parse_arguments() {
  while [ "$#" -gt 0 ]; do
    case $1 in
      non-interactive | --non-interactive)
        [ "$MODE" = interactive ] || die 'Non-interactive mode was specified more than once.'
        MODE=non-interactive
        ;;
      --conf)
        [ "$#" -ge 2 ] || { usage >&2; die '--conf requires a file path.'; }
        [ -z "$CONFIG_FILE" ] || die '--conf may only be specified once.'
        [ -n "$2" ] || die '--conf requires a non-empty file path.'
        CONFIG_FILE=$2
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *) usage >&2; die "Unsupported argument: $1" ;;
    esac
    shift
  done
  if [ -n "$CONFIG_FILE" ]; then
    [ -f "$CONFIG_FILE" ] && [ -r "$CONFIG_FILE" ] ||
      die "Configuration file is not a readable regular file: $CONFIG_FILE"
    MODE=non-interactive
    load_config_file
  fi
}

validate_boolean() {
  case $2 in
    true | false) ;;
    *) die "$1 must be true or false (got: $2)." ;;
  esac
}

normalize_fastfetch_mode() {
  case $1 in
    always | true) printf '%s\n' always ;;
    first-pty | first) printf '%s\n' first-pty ;;
    never | false) printf '%s\n' never ;;
    *) return 1 ;;
  esac
}

load_config_file() {
  config_line_number=0
  while IFS= read -r config_line || [ -n "$config_line" ]; do
    config_line_number=$((config_line_number + 1))
    config_line=$(printf '%s' "$config_line" | sed 's/\r$//')
    case $config_line in
      '' | \#*) continue ;;
      *=*) ;;
      *) die "Invalid configuration line $config_line_number: expected KEY=VALUE." ;;
    esac

    config_key=${config_line%%=*}
    config_value=${config_line#*=}
    case $config_key in
      PROMPT)
        case $config_value in
          ohmyposh | minimal) CONFIG_PROMPT=$config_value ;;
          *) die "PROMPT must be ohmyposh or minimal (line $config_line_number)." ;;
        esac
        ;;
      EDITOR)
        case $config_value in
          micro | fresh | vim | nano) CONFIG_EDITOR=$config_value ;;
          *) die "EDITOR must be micro, fresh, vim, or nano (line $config_line_number)." ;;
        esac
        ;;
      SHOW_FASTFETCH)
        CONFIG_SHOW_FASTFETCH=$(normalize_fastfetch_mode "$config_value") ||
          die "SHOW_FASTFETCH must be always, first-pty, or never (line $config_line_number)."
        ;;
      USE_MISE)
        validate_boolean USE_MISE "$config_value"
        CONFIG_USE_MISE=$config_value
        ;;
      USE_FZF)
        validate_boolean USE_FZF "$config_value"
        CONFIG_USE_FZF=$config_value
        ;;
      OMP_INSTALL_METHOD|FASTFETCH_INSTALL_METHOD|MISE_INSTALL_METHOD|LIG_INSTALL_METHOD)
        case $config_value in package-manager|official-release) ;; *) die "$config_key must be package-manager or official-release (line $config_line_number)." ;; esac
        eval "CONFIG_${config_key}=$config_value"
        ;;
      LOAD_SSH_KEY)
        validate_boolean LOAD_SSH_KEY "$config_value"
        CONFIG_LOAD_SSH_KEY=$config_value
        ;;
      SHOW_SSH_KEY)
        validate_boolean SHOW_SSH_KEY "$config_value"
        CONFIG_SHOW_SSH_KEY=$config_value
        ;;
      ASKPASS_REQUIRE)
        validate_boolean ASKPASS_REQUIRE "$config_value"
        CONFIG_ASKPASS_REQUIRE=$config_value
        ;;
      INTEL_PACKAGE_MANAGER)
        case $config_value in
          macports | homebrew) CONFIG_INTEL_PACKAGE_MANAGER=$config_value ;;
          *) die "INTEL_PACKAGE_MANAGER must be macports or homebrew (line $config_line_number)." ;;
        esac
        ;;
      *) die "Unknown configuration key '$config_key' on line $config_line_number." ;;
    esac
  done <"$CONFIG_FILE"

  if [ -n "$CONFIG_INTEL_PACKAGE_MANAGER" ]; then
    DOTSH_INTEL_PACKAGE_MANAGER=$CONFIG_INTEL_PACKAGE_MANAGER
    export DOTSH_INTEL_PACKAGE_MANAGER
  fi
}

apply_config_choices() {
  [ -z "$CONFIG_PROMPT" ] || prompt=$CONFIG_PROMPT
  [ -z "$CONFIG_EDITOR" ] || editor=$CONFIG_EDITOR
  [ -z "$CONFIG_SHOW_FASTFETCH" ] || show_fastfetch=$CONFIG_SHOW_FASTFETCH
  [ -z "$CONFIG_USE_MISE" ] || use_mise=$CONFIG_USE_MISE
  [ -z "$CONFIG_OMP_INSTALL_METHOD" ] || omp_install_method=$CONFIG_OMP_INSTALL_METHOD
  [ -z "$CONFIG_FASTFETCH_INSTALL_METHOD" ] || fastfetch_install_method=$CONFIG_FASTFETCH_INSTALL_METHOD
  [ -z "$CONFIG_MISE_INSTALL_METHOD" ] || mise_install_method=$CONFIG_MISE_INSTALL_METHOD
  [ -z "$CONFIG_LIG_INSTALL_METHOD" ] || lig_install_method=$CONFIG_LIG_INSTALL_METHOD
  [ -z "$CONFIG_LOAD_SSH_KEY" ] || load_ssh_key=$CONFIG_LOAD_SSH_KEY
  [ -z "$CONFIG_SHOW_SSH_KEY" ] || show_ssh_key=$CONFIG_SHOW_SSH_KEY
  [ -z "$CONFIG_ASKPASS_REQUIRE" ] || askpass_require=$CONFIG_ASKPASS_REQUIRE
}

is_non_interactive() {
  [ "$MODE" = non-interactive ]
}

info() {
  log_box "$COLOR_YELLOW" "$(icon_label "$ICON_INFO" 'INFO')" "$*"
}

success() {
  log_box "$COLOR_GREEN" "$(icon_label "$ICON_SUCCESS" 'DONE')" "$*"
}

die() {
  log_box_error "$COLOR_RED" "$(icon_label "$ICON_ERROR" 'ERROR')" "$*"
  exit 1
}

icon_label() {
  icon=$1
  label=$2
  if [ -n "$icon" ]; then
    printf '%s %s' "$icon" "$label"
  else
    printf '%s' "$label"
  fi
}

set_ui_geometry() {
  columns=${COLUMNS:-}
  case $columns in
    '' | *[!0-9]*) columns=80 ;;
  esac

  if [ "$MODE" = interactive ] && [ "$UI_FDS_OPEN" = true ] && command -v tput >/dev/null 2>&1; then
    detected_columns=$(tput cols <&4 2>/dev/null || true)
    case $detected_columns in
      '' | *[!0-9]*) ;;
      *) columns=$detected_columns ;;
    esac
  fi

  [ "$columns" -lt 48 ] && columns=48
  [ "$columns" -gt 88 ] && columns=88
  UI_WIDTH=$columns
  UI_INNER_WIDTH=$((UI_WIDTH - 4))
}

repeat_character() {
  character=$1
  count=$2
  while [ "$count" -gt 0 ]; do
    printf '%s' "$character"
    count=$((count - 1))
  done
}

print_spaces() {
  repeat_character ' ' "$1"
}

log_border() {
  color=$1
  left=$2
  right=$3
  printf '%s%s' "$color" "$left"
  repeat_character "$FRAME_HORIZONTAL" $((UI_WIDTH - 2))
  printf '%s%s\n' "$right" "$COLOR_RESET"
}

log_line() {
  color=$1
  text=$2
  length=${#text}
  padding=$((UI_INNER_WIDTH - length + 1))
  [ "$padding" -lt 0 ] && padding=0
  printf '%s%s%s %s%s%s' "$color" "$FRAME_VERTICAL" "$COLOR_RESET" "$color" "$text" "$COLOR_RESET"
  print_spaces "$padding"
  printf '%s%s%s\n' "$color" "$FRAME_VERTICAL" "$COLOR_RESET"
}

log_box() {
  log_box_color=$1
  log_box_title=$2
  log_box_message=$3
  set_ui_geometry
  printf '\n'
  log_border "$log_box_color" "$FRAME_TOP_LEFT" "$FRAME_TOP_RIGHT"
  log_line "$log_box_color$COLOR_BOLD" "$log_box_title"
  printf '%s\n' "$log_box_message" | fold -s -w "$UI_INNER_WIDTH" |
    while IFS= read -r line || [ -n "$line" ]; do
      log_line "$log_box_color" "$line"
    done
  log_border "$log_box_color" "$FRAME_BOTTOM_LEFT" "$FRAME_BOTTOM_RIGHT"
}

log_box_error() {
  log_box_color=$1
  log_box_title=$2
  log_box_message=$3
  set_ui_geometry
  {
    printf '\n'
    log_border "$log_box_color" "$FRAME_TOP_LEFT" "$FRAME_TOP_RIGHT"
    log_line "$log_box_color$COLOR_BOLD" "$log_box_title"
    printf '%s\n' "$log_box_message" | fold -s -w "$UI_INNER_WIDTH" |
      while IFS= read -r line || [ -n "$line" ]; do
        log_line "$log_box_color" "$line"
      done
    log_border "$log_box_color" "$FRAME_BOTTOM_LEFT" "$FRAME_BOTTOM_RIGHT"
  } >&2
}

restore_terminal() {
  if [ -n "${UI_TTY_STATE:-}" ]; then
    stty "$UI_TTY_STATE" <&4 2>/dev/null || true
    UI_TTY_STATE=
  fi
}

cleanup() {
  restore_terminal
  if [ -n "${TEMP_CLT_PLACEHOLDER:-}" ]; then
    cleanup_clt_placeholder=$TEMP_CLT_PLACEHOLDER
    TEMP_CLT_PLACEHOLDER=
    info "Administrator privileges are required to remove the temporary Apple Command Line Tools marker.\nCommand: /bin/rm -f -- $cleanup_clt_placeholder\nYou may be asked for your account password."
    sudo /bin/rm -f -- "$cleanup_clt_placeholder" || true
  fi
  if [ -n "${TEMP_PACKAGE_FILE:-}" ]; then
    rm -f -- "$TEMP_PACKAGE_FILE"
    TEMP_PACKAGE_FILE=
  fi
  if [ -n "${TEMP_DOWNLOAD_DIR:-}" ]; then
    rm -rf -- "$TEMP_DOWNLOAD_DIR"
    TEMP_DOWNLOAD_DIR=
  fi
}

handle_signal() {
  cleanup
  exit 130
}

trap cleanup 0
trap handle_signal HUP INT TERM

ui_clear() {
  printf '\033[H\033[2J\033[3J' >&3
}

ui_border() {
  color=$1
  left=$2
  right=$3
  {
    printf '%s%s' "$color" "$left"
    repeat_character "$FRAME_HORIZONTAL" $((UI_WIDTH - 2))
    printf '%s%s\n' "$right" "$COLOR_RESET"
  } >&3
}

ui_line() {
  color=$1
  text=$2
  length=${#text}
  padding=$((UI_INNER_WIDTH - length + 1))
  [ "$padding" -lt 0 ] && padding=0
  {
    printf '%s%s%s %s%s%s' "$COLOR_CYAN" "$FRAME_VERTICAL" "$COLOR_RESET" "$color" "$text" "$COLOR_RESET"
    print_spaces "$padding"
    printf '%s%s%s\n' "$COLOR_CYAN" "$FRAME_VERTICAL" "$COLOR_RESET"
  } >&3
}

ui_text() {
  text=$1
  color=${2:-}
  printf '%s\n' "$text" | fold -s -w "$UI_INNER_WIDTH" |
    while IFS= read -r line || [ -n "$line" ]; do
      ui_line "$color" "$line"
    done
}

ui_begin() {
  title=$1
  set_ui_geometry
  ui_border "$COLOR_CYAN" "$FRAME_TOP_LEFT" "$FRAME_TOP_RIGHT"
  ui_line "$COLOR_BOLD$COLOR_CYAN" "$title"
  ui_line '' ''
}

ui_end() {
  ui_border "$COLOR_CYAN" "$FRAME_BOTTOM_LEFT" "$FRAME_BOTTOM_RIGHT"
}

ui_read_key() {
  UI_TTY_STATE=$(stty -g <&4) || die 'Could not read terminal settings.'
  stty -echo -icanon min 1 time 0 <&4 || {
    restore_terminal
    die 'Could not configure terminal input.'
  }
  UI_KEY=$(dd bs=1 count=1 <&4 2>/dev/null || true)
  restore_terminal
  case $UI_KEY in
    [A-Z]) UI_KEY=$(printf '%s' "$UI_KEY" | tr '[:upper:]' '[:lower:]') ;;
  esac
}

ui_show_error() {
  [ -n "$UI_ERROR" ] || return 0
  ui_line '' ''
  ui_text "$(icon_label "$ICON_ERROR" "$UI_ERROR")" "$COLOR_RED$COLOR_BOLD"
}

ui_intro() {
  UI_ERROR=
  while :; do
    ui_clear
    ui_begin "$(icon_label "$ICON_WIZARD" 'dotfiles-nomad setup wizard')"
    ui_text 'A polished, batteries-included Zsh environment for macOS and Ubuntu 26.04, built around Zsh for Humans.' "$COLOR_BOLD"
    ui_line '' ''
    ui_text 'The installer can install the required command-line tools and fonts, clone or reuse the repository, back up managed paths, create configuration links, and configure your prompt, editor, completions, SSH helpers, Fastfetch, and Mise.'
    ui_line '' ''
    ui_text "$(icon_label "$ICON_SUCCESS" 'Nothing changes until you review and approve the installation summary.')" "$COLOR_GREEN$COLOR_BOLD"
    ui_line '' ''
    ui_line "$COLOR_BOLD$COLOR_GREEN" "$(icon_label "$ICON_CONTINUE" '[c] Continue (default)')"
    ui_line "$COLOR_RED" "$(icon_label "$ICON_QUIT" '[q] Quit and do nothing')"
    ui_show_error
    ui_end
    ui_read_key
    case $UI_KEY in
      '' | c) return 0 ;;
      q) exit 0 ;;
      *) UI_ERROR="Unknown choice '$UI_KEY'. Press c, Enter, or q." ;;
    esac
  done
}

ui_menu() {
  title=$1
  question=$2
  default_key=$3
  options=$4
  UI_ERROR=

  while :; do
    ui_clear
    ui_begin "$(icon_label "$ICON_WIZARD" "$title")"
    ui_text "$question" "$COLOR_YELLOW$COLOR_BOLD"
    ui_line '' ''
    printf '%s\n' "$options" |
      while IFS='|' read -r key _value label || [ -n "$key" ]; do
        if [ "$key" = "$default_key" ]; then
          ui_line "$COLOR_BOLD$COLOR_GREEN" "$(icon_label "$ICON_SELECTED" "[$key] $label (default)")"
        else
          ui_line '' "$(icon_label "$ICON_OPTION" "[$key] $label")"
        fi
      done
    ui_line '' ''
    ui_line "$COLOR_RED" "$(icon_label "$ICON_QUIT" '[q] Quit and do nothing')"
    ui_show_error
    ui_end
    ui_read_key
    key=$UI_KEY
    [ -n "$key" ] || key=$default_key
    [ "$key" = q ] && exit 0
    MENU_VALUE=$(printf '%s\n' "$options" | awk -F '|' -v wanted="$key" '$1 == wanted { print $2; exit }')
    if [ -n "$MENU_VALUE" ]; then
      return 0
    fi
    UI_ERROR="Unknown choice '$key'. Select one of the displayed options."
  done
}

have() {
  command -v "$1" >/dev/null 2>&1
}

shell_single_quote() {
  quoted_value=$(printf '%s' "$1" | sed "s/'/'\\\\''/g")
  printf "'%s'" "$quoted_value"
}

zsh_prerequisite_error() {
  reason=$1

  if [ "${login_shell##*/}" != zsh ]; then
    case $(uname -s) in
    Darwin)
      if [ "$(uname -m)" = x86_64 ]; then
        zsh_install_steps='Install Zsh with MacPorts (recommended on Intel):
  sudo /opt/local/bin/port install zsh

Alternatively, if Homebrew is already installed:
  brew install -y zsh'
      else
        zsh_install_steps='Install Zsh with Homebrew:
  brew install -y zsh'
      fi
      ;;
    Linux)
      zsh_install_steps='Install Zsh with APT. Administrator privileges are required to update system packages:
  sudo apt-get update
  sudo apt-get install -y zsh'
      ;;
    *)
      zsh_install_steps='Install Zsh with your operating system package manager.'
      ;;
    esac
  fi

  zsh_activate_steps="Make Zsh your login shell:
  chsh -s \"\$(command -v zsh)\""

  if have zsh; then
    zsh_setup_steps=$zsh_activate_steps
  else
    zsh_setup_steps="$zsh_install_steps

$zsh_activate_steps"
  fi

  log_box_error "$COLOR_RED" "$(icon_label "$ICON_ERROR" 'ZSH SETUP REQUIRED')" "$reason

$zsh_setup_steps

Sign out and sign back in, then rerun this installer."
  exit 1
}

check_unprivileged_invocation() {
  [ "$(id -u)" -ne 0 ] || {
    invocation="sh $0"
    is_non_interactive && invocation="$invocation non-interactive"
    die "Do not run this installer with sudo or as root. Run it as your normal user instead:\n\n  $invocation"
  }
}

run_privileged() {
  privilege_reason=$1
  shift

  [ -n "$privilege_reason" ] || die 'A reason is required before running a privileged command.'
  [ "$#" -gt 0 ] || die 'A command is required for a privileged operation.'

  info "Administrator privileges are required to $privilege_reason.\nCommand: $*\nYou may be asked for your account password."
  sudo "$@" || die "The privileged command failed: $*"
}

run_apt_get() {
  apt_action=$1
  case $apt_action in
    update) apt_reason='refresh the APT package index' ;;
    install) apt_reason='install the requested system packages with APT' ;;
    *) apt_reason="run the privileged APT operation '$apt_action'" ;;
  esac

  if is_non_interactive; then
    run_privileged "$apt_reason" env DEBIAN_FRONTEND=noninteractive apt-get "$@"
  else
    run_privileged "$apt_reason" apt-get "$@"
  fi
}

run_macports() {
  macports_reason=$1
  shift
  run_privileged "$macports_reason" "$MACPORTS_PORT" -N "$@"
}

backup_if_needed() {
  destination=$1
  source=$2

  if [ -L "$destination" ]; then
    current=$(readlink "$destination" 2>/dev/null || true)
    [ "$current" = "$source" ] && return 0
    return 0
  fi

  if [ -e "$destination" ]; then
    backup="${destination}.backup.$(date +%Y%m%d%H%M%S)"
    info "Backing up $destination to $backup"
    mv "$destination" "$backup"
  fi
}

link_path() {
  source=$1
  destination=$2

  [ -e "$source" ] || die "Cannot link missing repository path: $source"
  backup_if_needed "$destination" "$source"
  ln -sfn "$source" "$destination"
}

check_prerequisites() {
  [ -n "${HOME:-}" ] || die 'HOME is not set.'
  have zsh || zsh_prerequisite_error 'Zsh was not found.'

  login_shell=${SHELL:-}
  [ "${login_shell##*/}" = zsh ] ||
    zsh_prerequisite_error "Zsh is installed, but it is not the login shell for the current user (current: ${login_shell:-unknown})."

  have curl || die 'curl is required.'

}

check_interactive_terminal() {
  have stty || die 'stty is required for interactive mode.'
  have dd || die 'dd is required for interactive mode.'
  have fold || die 'fold is required for interactive mode.'
  have awk || die 'awk is required for interactive mode.'
  have tr || die 'tr is required for interactive mode.'

  if ( exec 4</dev/tty 3>/dev/tty && stty -g <&4 >/dev/null 2>&1 ) 2>/dev/null; then
    exec 4</dev/tty 3>/dev/tty || die 'Interactive mode could not open the terminal.'
  elif [ -t 0 ] && [ -t 1 ]; then
    exec 4<&0 3>&1
    stty -g <&4 >/dev/null 2>&1 ||
      die 'Interactive mode could not access the terminal.'
  else
    die 'Interactive mode could not access the terminal.'
  fi
  UI_FDS_OPEN=true
}

resolve_intel_package_manager() {
  intel_package_manager=${DOTSH_INTEL_PACKAGE_MANAGER:-${DOTFILES_INTEL_PACKAGE_MANAGER:-}}
  choices_file="$DOTFILES_DIR/zsh/home/.zshenv"
  if [ -z "$intel_package_manager" ] && [ -f "$choices_file" ]; then
    normalized_choices=$(cat "$choices_file") || die 'Cannot read saved Zsh preferences.'
    intel_package_manager=$(value_from_choices DOTSH_INTEL_PACKAGE_MANAGER)
    if [ -z "$intel_package_manager" ]; then
      intel_package_manager=$(value_from_choices DOTFILES_INTEL_PACKAGE_MANAGER)
    fi
  fi
  intel_package_manager=${intel_package_manager:-macports}
  case $intel_package_manager in
    macports | homebrew) PACKAGE_MANAGER=$intel_package_manager ;;
    *) die "DOTSH_INTEL_PACKAGE_MANAGER must be macports or homebrew (got $intel_package_manager)." ;;
  esac
  DOTSH_INTEL_PACKAGE_MANAGER=$PACKAGE_MANAGER
  export DOTSH_INTEL_PACKAGE_MANAGER
}

check_package_manager_prerequisites() {
  if [ "$PACKAGE_MANAGER" = homebrew ]; then
    homebrew_installed || have bash || die 'bash is required to install Homebrew.'
  fi
}

detect_platform() {
  case $(uname -s) in
    Darwin)
      PLATFORM=macos
      MACOS_ARCH=$(uname -m)
      case $MACOS_ARCH in
        x86_64)
          resolve_intel_package_manager
          ;;
        arm64)
          PACKAGE_MANAGER=homebrew
          ;;
        *)
          die "Unsupported macOS architecture: $MACOS_ARCH"
          ;;
      esac
      ;;
    Linux)
      PLATFORM=linux
      PACKAGE_MANAGER=apt
      have apt-get || die 'This installer supports only apt-based Linux distributions.'
      have sudo || die 'sudo is required for system package installation.'
      ;;
    *)
      die "Unsupported operating system: $(uname -s)"
      ;;
  esac
}

homebrew_installed() {
  have brew || [ -x /opt/homebrew/bin/brew ] || [ -x /usr/local/bin/brew ]
}

activate_homebrew() {
  have brew && return 0

  if [ -x /opt/homebrew/bin/brew ]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [ -x /usr/local/bin/brew ]; then
    eval "$(/usr/local/bin/brew shellenv)"
  else
    return 1
  fi

  have brew
}

apple_developer_tools_ready() {
  [ -x "$XCODE_SELECT" ] &&
    "$XCODE_SELECT" -p >/dev/null 2>&1 &&
    [ -x "$XCRUN" ] &&
    "$XCRUN" --find clang >/dev/null 2>&1
}

remove_command_line_tools_placeholder() {
  [ -n "${TEMP_CLT_PLACEHOLDER:-}" ] || return 0
  run_privileged \
    'remove the temporary Command Line Tools software-update marker' \
    /bin/rm -f -- "$TEMP_CLT_PLACEHOLDER"
  TEMP_CLT_PLACEHOLDER=
}

install_apple_command_line_tools() {
  apple_developer_tools_ready && return 0

  [ -x "$XCODE_SELECT" ] || die 'xcode-select is required to configure the Apple Command Line Tools.'
  [ -x "$XCRUN" ] || die 'xcrun is required to verify the Apple Command Line Tools.'
  [ -x "$SOFTWAREUPDATE" ] || die 'softwareupdate is required to install the Apple Command Line Tools.'

  info 'Searching for the Apple Command Line Tools software update'
  TEMP_CLT_PLACEHOLDER=$COMMAND_LINE_TOOLS_PLACEHOLDER
  run_privileged \
    'make the Command Line Tools package visible to Software Update' \
    /usr/bin/touch "$TEMP_CLT_PLACEHOLDER"

  if ! command_line_tools_updates=$("$SOFTWAREUPDATE" -l); then
    remove_command_line_tools_placeholder || true
    die 'Software Update could not list the available Apple Command Line Tools packages.'
  fi

  command_line_tools_label=$(
    printf '%s\n' "$command_line_tools_updates" |
      grep -B 1 -E 'Command Line Tools' |
      awk -F '*' '/^[[:space:]]*\*/ { print $2 }' |
      sed -e 's/^[[:space:]]*Label:[[:space:]]*//' -e 's/^[[:space:]]*//' |
      sort -V |
      tail -n 1
  ) || command_line_tools_label=

  if [ -z "$command_line_tools_label" ]; then
    remove_command_line_tools_placeholder || true
    die 'No compatible Apple Command Line Tools package is available through Software Update. The installer will not open the graphical xcode-select prompt.'
  fi

  info "Installing $command_line_tools_label without opening a graphical prompt"
  run_privileged \
    'install the Apple Command Line Tools with Software Update' \
    "$SOFTWAREUPDATE" -i "$command_line_tools_label"
  run_privileged \
    'select the installed Apple Command Line Tools' \
    "$XCODE_SELECT" --switch "$COMMAND_LINE_TOOLS_DIR"
  remove_command_line_tools_placeholder

  apple_developer_tools_ready ||
    die 'Apple Command Line Tools installation completed, but xcrun cannot find clang.'
}

install_macports() {
  install_apple_command_line_tools
  have sw_vers || die 'sw_vers is required to select the MacPorts package for this macOS release.'
  have pkgutil || die 'pkgutil is required to verify the MacPorts package signature.'
  have spctl || die 'spctl is required to assess the MacPorts package.'
  [ -x "$SYSTEM_INSTALLER" ] || die 'The macOS installer command was not found.'

  macos_major=$(sw_vers -productVersion | awk -F. '{print $1}')
  case $macos_major in
    '' | *[!0-9]*) die 'Cannot determine the macOS major version.' ;;
  esac

  info "Locating the official MacPorts package for macOS $macos_major"
  macports_package_url=$(
    curl -fsSL "$MACPORTS_RELEASE_API" |
      awk -v release="-$macos_major-" '
        /"browser_download_url"/ && index($0, release) && /\.pkg"/ {
          sub(/^.*"browser_download_url"[[:space:]]*:[[:space:]]*"/, "")
          sub(/".*$/, "")
          print
          exit
        }
      '
  ) || macports_package_url=
  [ -n "$macports_package_url" ] ||
    die "No official MacPorts package was found for macOS $macos_major."

  macports_package_file="${TMPDIR:-/tmp}/MacPorts.$$.pkg"
  TEMP_PACKAGE_FILE=$macports_package_file
  info "Downloading the official MacPorts package: ${macports_package_url##*/}"
  curl -fL -o "$macports_package_file" -- "$macports_package_url"

  info 'Verifying the MacPorts package signature and Gatekeeper assessment'
  pkgutil --check-signature "$macports_package_file"
  spctl --assess --type install --verbose "$macports_package_file"

  info "Verifying that the MacPorts package is compatible with this $MACOS_ARCH Mac"
  "$SYSTEM_INSTALLER" -pkg "$macports_package_file" -target / -pkginfo

  run_privileged \
    "install the verified MacPorts package into $MACPORTS_PREFIX" \
    "$SYSTEM_INSTALLER" -pkg "$macports_package_file" -target /

  rm -f -- "$macports_package_file"
  TEMP_PACKAGE_FILE=
  [ -x "$MACPORTS_PORT" ] || die "MacPorts was installed but $MACPORTS_PORT was not found."
}

setup_homebrew() {
  [ "$PACKAGE_MANAGER" = homebrew ] || return 0

  if ! activate_homebrew; then
    have bash || die 'bash is required to install Homebrew.'
    homebrew_installer_url=https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh
    if [ "${MACOS_ARCH:-}" = x86_64 ]; then
      # The last upstream installer revision before Intel support was removed.
      homebrew_installer_url=https://raw.githubusercontent.com/Homebrew/install/df3c2556141c012eaba0453ede7a1bd4f05b824c/install.sh
      info 'Using the last Intel-compatible official Homebrew installer'
    fi
    homebrew_installer=$(curl -fsSL "$homebrew_installer_url") ||
      die 'Failed to download the Homebrew installer.'
    [ -n "$homebrew_installer" ] || die 'The downloaded Homebrew installer is empty.'
    run_privileged \
      'cache sudo authorization for the official Homebrew installer to create and configure its default prefix' \
      /usr/bin/true
    NONINTERACTIVE=1 /bin/bash -c "$homebrew_installer"
  fi

  activate_homebrew || die 'Homebrew was installed but cannot be found.'
}

setup_platform() {
  case $PACKAGE_MANAGER in
    macports)
      install_apple_command_line_tools
      [ -x "$MACPORTS_PORT" ] || install_macports
      PATH="$MACPORTS_PREFIX/bin:$MACPORTS_PREFIX/sbin:$PATH"
      export PATH
      ;;
    homebrew) setup_homebrew ;;
    apt) ;;
    *) die "Unsupported package manager backend: $PACKAGE_MANAGER" ;;
  esac
}

install_macports_ports() {
  for macports_package in "$@"; do
    "$MACPORTS_PORT" info "$macports_package" >/dev/null 2>&1 ||
      die "The required MacPorts port '$macports_package' is unavailable. No Homebrew fallback will be used."
  done
  run_macports 'install the requested MacPorts packages into /opt/local' install "$@"
}

install_git() {
  if [ "$PLATFORM" = macos ]; then
    if [ ! -x "$SYSTEM_GIT" ] || ! "$SYSTEM_GIT" --version >/dev/null 2>&1; then
      die 'Apple Git from the Command Line Tools is required, but /usr/bin/git is not usable.'
    fi
    return 0
  fi

  have git && return 0

  info 'Installing Git'
  case $PACKAGE_MANAGER in
    apt)
      run_apt_get update
      run_apt_get install -y git
      ;;
    *) die "Git is unavailable for package manager backend: $PACKAGE_MANAGER" ;;
  esac
  have git || die 'Git installation failed.'
}

clone_repository() {
  case $REPO_URL in
    '' | REPLACE_WITH_REPOSITORY_URL)
      die 'Set DEFAULT_REPO_URL in install.sh after creating the repository.'
      ;;
  esac

  if [ -d "$DOTFILES_DIR/.git" ]; then
    info "Using existing repository at $DOTFILES_DIR"
    return 0
  fi

  [ ! -e "$DOTFILES_DIR" ] ||
    die "$DOTFILES_DIR already exists and is not a Git repository."

  info "Cloning dotfiles into $DOTFILES_DIR"
  if [ "$PLATFORM" = macos ]; then
    "$SYSTEM_GIT" clone "$REPO_URL" "$DOTFILES_DIR"
  else
    git clone "$REPO_URL" "$DOTFILES_DIR"
  fi
}

install_required_packages() {
  info 'Installing required packages'
  missing_packages=
  if [ "$PACKAGE_MANAGER" = macports ]; then
    queue_missing_package bat bat
    queue_missing_package eza eza
    queue_missing_package fd fd
    queue_missing_package git git
    queue_missing_package delta git-delta
    queue_missing_package htop htop
    queue_missing_package rg ripgrep
    queue_missing_package tmux tmux
    queue_missing_package tree tree
    queue_missing_package wget wget
    queue_missing_package chafa chafa
    queue_missing_package mediainfo mediainfo
    queue_missing_package pdftotext poppler
    queue_missing_package file file
    queue_missing_package dig bind9
    queue_missing_package 7z 7zip
    if [ -n "$missing_packages" ]; then
      run_macports 'update the MacPorts index before installing required packages' selfupdate
      # Package names are fixed above and contain no whitespace.
      # shellcheck disable=SC2086
      install_macports_ports $missing_packages
    else
      info 'All required MacPorts tools are already available; skipping installation'
    fi
    mkdir -p "$HOME/Library/Fonts"
    cp "$DOTFILES_DIR"/fonts/* "$HOME/Library/Fonts/"
  elif [ "$PACKAGE_MANAGER" = homebrew ]; then
    queue_missing_package bat bat
    queue_missing_package eza eza
    queue_missing_package fd fd
    queue_missing_package git git
    queue_missing_package delta git-delta
    queue_missing_package htop htop
    queue_missing_package rg ripgrep
    queue_missing_package tmux tmux
    queue_missing_package tree tree
    queue_missing_package wget wget
    queue_missing_package chafa chafa
    queue_missing_package mediainfo mediainfo
    queue_missing_package pdftotext poppler
    queue_missing_package file file
    queue_missing_package dig bind
    queue_missing_package 7z sevenzip
    if [ -n "$missing_packages" ]; then
      # Package names are fixed above and contain no whitespace.
      # shellcheck disable=SC2086
      brew install -y $missing_packages || return 1
    else
      info 'All required Homebrew tools are already available; skipping installation'
    fi
    brew list --cask font-fira-code-nerd-font >/dev/null 2>&1 ||
      brew install -y --cask font-fira-code-nerd-font
  else
    queue_missing_package batcat bat
    queue_missing_package eza eza
    queue_missing_package chafa chafa
    queue_missing_package mediainfo mediainfo
    queue_missing_package pdftotext poppler-utils
    queue_missing_package tree tree
    queue_missing_package file file
    queue_missing_package dig dnsutils
    queue_missing_package fdfind fd-find
    queue_missing_package wget wget
    queue_missing_package grc grc
    queue_missing_package rg ripgrep
    queue_missing_package pip3 python3-pip
    [ -x /usr/lib/command-not-found ] ||
      missing_packages="${missing_packages}${missing_packages:+ }command-not-found"
    queue_missing_package delta git-delta
    queue_missing_package tmux tmux
    queue_missing_package htop htop
    queue_missing_package unzip unzip
    queue_missing_package curl curl
    queue_missing_package fc-cache fontconfig
    queue_missing_package 7z 7zip
    if [ -n "$missing_packages" ]; then
      run_apt_get update
      # Package names are fixed above and contain no whitespace.
      # shellcheck disable=SC2086
      run_apt_get install -y $missing_packages
    else
      info 'All required APT tools are already available; skipping installation'
    fi

    mkdir -p "$HOME/.local/bin"
    fdfind_path=$(command -v fdfind || true)
    [ -z "$fdfind_path" ] || ln -sfn "$fdfind_path" "$HOME/.local/bin/fd"

    mkdir -p "$HOME/.fonts"
    cp "$DOTFILES_DIR"/fonts/* "$HOME/.fonts/"
    have fc-cache || die 'fc-cache is required to install the bundled fonts.'
    fc-cache -f
  fi
}

queue_missing_package() {
  missing_command=$1
  missing_package=$2
  have "$missing_command" || missing_packages="${missing_packages}${missing_packages:+ }$missing_package"
}

set_base_packages_marker() {
  state_home=${XDG_STATE_HOME:-"$HOME/.local/state"}
  marker_dir="$state_home/dotfiles-nomad"
  base_packages_marker="$marker_dir/base-packages-v${BASE_PACKAGES_MARKER_VERSION}-${PLATFORM}-${PACKAGE_MANAGER}.done"
}

install_required_packages_once() {
  set_base_packages_marker

  if [ -f "$base_packages_marker" ]; then
    info "Required packages already installed; found $base_packages_marker"
    return 0
  fi

  install_required_packages || return 1
  mkdir -p "$marker_dir"
  : >"$base_packages_marker"
  info "Recorded required package installation in $base_packages_marker"
}

install_base_links() {
  zshenv_source=$1

  info 'Creating configuration links'
  mkdir -p "$HOME/.config" "$HOME/.ssh"
  chmod 700 "$HOME/.ssh"

  link_path "$zshenv_source" "$HOME/.zshenv"
  link_path "$DOTFILES_DIR/ssh/config" "$HOME/.ssh/config"
  link_path "$DOTFILES_DIR/git" "$HOME/.config/git"
  link_path "$DOTFILES_DIR/lig" "$HOME/.config/lig"
  link_path "$DOTFILES_DIR/tmux" "$HOME/.config/tmux"
  link_path "$DOTFILES_DIR/ripgrep" "$HOME/.config/ripgrep"
}

install_uv_defaults() {
  # Never replace or merge a user's UV configuration. UV is optional.
  command -v uv >/dev/null 2>&1 || return 0
  [ -z "${UV_CONFIG_FILE:-}" ] || return 0
  uv_config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/uv"
  uv_config_file="$uv_config_dir/uv.toml"
  if [ -e "$uv_config_file" ] || [ -L "$uv_config_file" ]; then
    info "Keeping existing UV configuration: $uv_config_file"
    return 0
  fi
  mkdir -p "$uv_config_dir"
  if (set -C; cat "$DOTFILES_DIR/uv/uv.toml" >"$uv_config_file") 2>/dev/null; then
    info "Installed UV defaults: $uv_config_file"
  else
    info "Could not install UV defaults; inspect $uv_config_file"
  fi
}

set_interactive_defaults() {
  prompt=ohmyposh
  editor=micro
  show_fastfetch=never
  use_mise=true
  omp_install_method=package-manager
  fastfetch_install_method=package-manager
  mise_install_method=package-manager
  lig_install_method=package-manager
  load_ssh_key=false
  show_ssh_key=false
  askpass_require=false
  load_saved_fzf_preference
}

method_key() {
  [ "$1" = package-manager ] && printf p || printf r
}

collect_tool_install_methods() {
  install_method_options='p|package-manager|Package manager (fallback to official release if unavailable)
r|official-release|Official release'
  if [ "$prompt" = ohmyposh ]; then
    ui_menu 'Oh My Posh installation' 'Choose the preferred installation channel.' "$(method_key "$omp_install_method")" "$install_method_options"
    omp_install_method=$MENU_VALUE
  fi
  case $show_fastfetch in
    always | first-pty)
      ui_menu 'Fastfetch installation' 'Choose the preferred installation channel.' "$(method_key "$fastfetch_install_method")" "$install_method_options"
      fastfetch_install_method=$MENU_VALUE
      ;;
  esac
  if [ "$use_mise" = true ]; then
    ui_menu 'Mise installation' 'Choose the preferred installation channel.' "$(method_key "$mise_install_method")" "$install_method_options"
    mise_install_method=$MENU_VALUE
  fi
  ui_menu 'Lig installation' 'Choose the preferred installation channel.' "$(method_key "$lig_install_method")" "$install_method_options"
  lig_install_method=$MENU_VALUE
}

collect_intel_package_manager_choice() {
  [ "$PLATFORM" = macos ] && [ "$MACOS_ARCH" = x86_64 ] || return 0

  package_manager_default=m
  [ "$PACKAGE_MANAGER" = homebrew ] && package_manager_default=h
  ui_menu 'Intel package manager' "$INTEL_HOMEBREW_NOTICE" "$package_manager_default" 'm|macports|MacPorts (recommended)
h|homebrew|Homebrew (Tier 3)'
  PACKAGE_MANAGER=$MENU_VALUE
  DOTSH_INTEL_PACKAGE_MANAGER=$PACKAGE_MANAGER
  export DOTSH_INTEL_PACKAGE_MANAGER
}

ask_boolean_menu() {
  menu_title=$1
  menu_question=$2
  menu_default=$3
  ui_menu "$menu_title" "$menu_question" "$menu_default" 'y|true|Yes
n|false|No'
}

collect_interactive_choices() {
  collect_intel_package_manager_choice

  ui_menu 'Prompt' 'Select the prompt renderer.' o 'o|ohmyposh|Oh My Posh
m|minimal|Minimal Zsh prompt'
  prompt=$MENU_VALUE

  ui_menu 'Default editor' 'Select the editor exported through EDITOR and VISUAL.' m 'm|micro|Micro
f|fresh|Fresh
v|vim|Vim
n|nano|Nano'
  editor=$MENU_VALUE

  ui_menu 'Fastfetch' 'Show the system overview at Zsh startup? First PTY counts active terminals across the system, including SSH and other applications. Both display modes skip detected editor or tmux shells and avoid repeating the overview in subshells.' n 'n|never|Never
y|always|Always in eligible interactive shells
f|first-pty|First PTY only'
  show_fastfetch=$MENU_VALUE

  ask_boolean_menu 'Mise' 'Install Mise for runtime management?' y
  use_mise=$MENU_VALUE

  ask_boolean_menu 'Load SSH keys' 'Try to add supported local identities to the SSH agent at Zsh startup? Choose No to leave key loading on demand with ssh-load.' n
  load_ssh_key=$MENU_VALUE

  ask_boolean_menu 'Show SSH keys' 'Show the fingerprints reported by the active SSH agent at startup? This also works when startup key loading is off.' n
  show_ssh_key=$MENU_VALUE

  ask_boolean_menu 'Require SSH askpass' 'Require the configured askpass helper for SSH passphrase prompts in this shell? This sets SSH_ASKPASS_REQUIRE=force and also applies to SSH commands run later. An askpass helper must be available.' n
  askpass_require=$MENU_VALUE

  collect_tool_install_methods
}

human_boolean() {
  case $1 in
    true) printf 'Yes' ;;
    false) printf 'No' ;;
    *) printf '%s' "$1" ;;
  esac
}

package_manager_has_tool() {
  case $PACKAGE_MANAGER:$1 in
    apt:oh-my-posh|apt:fastfetch|apt:mise|apt:lig)
      have apt-cache && apt-cache show "$1" >/dev/null 2>&1
      ;;
    homebrew:oh-my-posh|homebrew:fastfetch|homebrew:mise|homebrew:lig)
      if have brew; then
        brew info "$1" >/dev/null 2>&1
      else
        curl -fsSL "https://formulae.brew.sh/api/formula/$1.json" -o /dev/null
      fi
      ;;
    macports:oh-my-posh|macports:fastfetch|macports:mise|macports:lig)
      if [ -x "$MACPORTS_PORT" ]; then
        "$MACPORTS_PORT" info "$1" >/dev/null 2>&1
      else
        curl -fsSL "https://ports.macports.org/api/v1/ports/$1/" -o /dev/null
      fi
      ;;
    *) return 1 ;;
  esac
}

resolve_one_tool_channel() {
  desired_method=$1
  package_name=$2
  if [ "$desired_method" = official-release ]; then
    printf '%s\n' 'official release'
  elif package_manager_has_tool "$package_name"; then
    printf '%s\n' "$PACKAGE_MANAGER"
  else
    printf '%s\n' 'official release (package unavailable)'
  fi
}

resolve_tool_install_channels() {
  if [ "$prompt" = ohmyposh ]; then
    omp_install_channel=$(resolve_one_tool_channel "$omp_install_method" oh-my-posh)
  fi
  case $show_fastfetch in
    always | first-pty) fastfetch_install_channel=$(resolve_one_tool_channel "$fastfetch_install_method" fastfetch) ;;
  esac
  if [ "$use_mise" = true ]; then
    mise_install_channel=$(resolve_one_tool_channel "$mise_install_method" mise)
  fi
  lig_install_channel=$(resolve_one_tool_channel "$lig_install_method" lig)
}

inspect_installation_state() {
  case $REPO_URL in
    '' | REPLACE_WITH_REPOSITORY_URL)
      die 'Set DEFAULT_REPO_URL in install.sh after creating the repository.'
      ;;
  esac

  if [ -d "$DOTFILES_DIR/.git" ]; then
    repository_action="Reuse existing checkout at $DOTFILES_DIR"
  elif [ -e "$DOTFILES_DIR" ]; then
    die "$DOTFILES_DIR already exists and is not a Git repository."
  else
    repository_action="Clone $REPO_URL into $DOTFILES_DIR"
  fi

  case $PACKAGE_MANAGER in
    macports)
      if [ -x "$MACPORTS_PORT" ]; then
        package_manager_action='Reuse MacPorts from /opt/local'
      else
        package_manager_action='Install the signed official MacPorts package into /opt/local'
      fi
      ;;
    homebrew)
      if homebrew_installed; then
        package_manager_action='Reuse Homebrew'
      else
        package_manager_action='Install Homebrew non-interactively'
      fi
      ;;
    apt) package_manager_action='Use APT' ;;
  esac

  if have git; then
    git_action='Reuse installed Git'
  else
    git_action='Install Git'
  fi

  set_base_packages_marker
  if [ -f "$base_packages_marker" ]; then
    base_packages_action="Skip; marker found at $base_packages_marker"
  else
    base_packages_action='Install required packages and fonts'
  fi
  resolve_tool_install_channels
}

ui_summary_line() {
  summary_label=$1
  summary_value=$2
  summary_length=$((${#summary_label} + ${#summary_value} + 2))

  if [ "$summary_length" -le "$UI_INNER_WIDTH" ]; then
    summary_padding=$((UI_INNER_WIDTH - summary_length + 1))
    {
      printf '%s%s%s ' "$COLOR_CYAN" "$FRAME_VERTICAL" "$COLOR_RESET"
      printf '%s%s%s: %s' "$COLOR_BOLD$COLOR_CYAN" "$summary_label" "$COLOR_RESET" "$summary_value"
      print_spaces "$summary_padding"
      printf '%s%s%s\n' "$COLOR_CYAN" "$FRAME_VERTICAL" "$COLOR_RESET"
    } >&3
  else
    ui_line "$COLOR_BOLD$COLOR_CYAN" "$summary_label:"
    ui_text "  $summary_value"
  fi
}

ui_section() {
  ui_line "$COLOR_BOLD$COLOR_YELLOW" "$(icon_label "$ICON_SECTION" "$1")"
}

tool_executable_available() {
  case $1 in
    */*) [ -x "$1" ] ;;
    *) have "$1" ;;
  esac
}

report_tool_version() {
  tool_label=$1
  tool_executable=$2
  tool_version_line=$3
  shift 3

  if ! tool_executable_available "$tool_executable"; then
    ui_summary_line "$tool_label" 'not found'
    return 0
  fi

  tool_version=$(
    "$tool_executable" "$@" 2>&1 |
      awk -v wanted="$tool_version_line" '
        NF {
          ++seen
          if (seen == wanted) {
            sub(/\r$/, "")
            print
            exit
          }
        }
      '
  ) || tool_version=
  [ -n "$tool_version" ] || tool_version='version unavailable'
  ui_summary_line "$tool_label" "$tool_version"
}

report_homebrew_tool_version() {
  homebrew_tool_label=$1
  homebrew_formula=$2
  homebrew_executable=$3
  homebrew_version_line=$4
  shift 4

  if [ -z "${homebrew_prefix:-}" ]; then
    ui_summary_line "$homebrew_tool_label" 'not found'
    return 0
  fi

  report_tool_version \
    "$homebrew_tool_label" \
    "$homebrew_prefix/opt/$homebrew_formula/bin/$homebrew_executable" \
    "$homebrew_version_line" \
    "$@"
}

report_macports_tool_version() {
  macports_tool_label=$1
  macports_executable=$2
  macports_version_line=$3
  shift 3
  report_tool_version \
    "$macports_tool_label" \
    "$MACPORTS_PREFIX/bin/$macports_executable" \
    "$macports_version_line" \
    "$@"
}

report_shell_runtime() {
  ui_summary_line 'Shell runtime' 'standalone (local extraction; no framework updater)'
}

show_installed_tool_versions() {
  is_non_interactive && return 0

  printf '\n' >&3
  ui_begin "$(icon_label "$ICON_SUCCESS" 'Installed tool versions')"

  ui_section 'Zsh runtime'
  report_shell_runtime

  if [ "$PLATFORM" = macos ]; then
    ui_line '' ''
    ui_section 'Package manager'
    if [ "$PACKAGE_MANAGER" = macports ]; then
      report_tool_version 'MacPorts' "$MACPORTS_PORT" 1 version
    else
      homebrew_prefix=$(brew --prefix 2>/dev/null || true)
      report_tool_version 'Homebrew' brew 1 --version
    fi
  fi

  ui_line '' ''
  ui_section 'Base command-line tools'
  if [ "$PACKAGE_MANAGER" = macports ]; then
    report_macports_tool_version 'Git' git 1 --version
    report_macports_tool_version 'bat' bat 1 --version
    report_macports_tool_version 'eza' eza 2 --version
    report_macports_tool_version 'fd' fd 1 --version
    report_macports_tool_version 'delta' delta 1 --version
    report_macports_tool_version 'htop' htop 1 --version
    report_macports_tool_version 'ripgrep' rg 1 --version
    report_macports_tool_version 'tmux' tmux 1 -V
    report_macports_tool_version 'tree' tree 1 --version
    report_macports_tool_version 'Wget' wget 1 --version
    report_macports_tool_version 'Chafa' chafa 1 --version
    report_macports_tool_version 'MediaInfo' mediainfo 2 --Version
    report_macports_tool_version 'Poppler' pdftotext 1 -v
    report_macports_tool_version 'file' file 1 --version
    report_macports_tool_version 'DNS tools' dig 1 -v
  elif [ "$PACKAGE_MANAGER" = homebrew ]; then
    report_homebrew_tool_version 'Git' git git 1 --version
    report_homebrew_tool_version 'bat' bat bat 1 --version
    report_homebrew_tool_version 'eza' eza eza 2 --version
    report_homebrew_tool_version 'fd' fd fd 1 --version
    report_homebrew_tool_version 'delta' git-delta delta 1 --version
    report_homebrew_tool_version 'htop' htop htop 1 --version
    report_homebrew_tool_version 'ripgrep' ripgrep rg 1 --version
    report_homebrew_tool_version 'tmux' tmux tmux 1 -V
    report_homebrew_tool_version 'tree' tree tree 1 --version
    report_homebrew_tool_version 'Wget' wget wget 1 --version
    report_homebrew_tool_version 'Chafa' chafa chafa 1 --version
    report_homebrew_tool_version 'MediaInfo' mediainfo mediainfo 2 --Version
    report_homebrew_tool_version 'Poppler' poppler pdftotext 1 -v
    report_homebrew_tool_version 'file' file file 1 --version
    report_homebrew_tool_version 'DNS tools' bind dig 1 -v
  else
    report_tool_version 'Git' git 1 --version
    report_tool_version 'bat' batcat 1 --version
    report_tool_version 'eza' eza 2 --version
    report_tool_version 'fd' fdfind 1 --version
    report_tool_version 'delta' delta 1 --version
    report_tool_version 'htop' htop 1 --version
    report_tool_version 'ripgrep' rg 1 --version
    report_tool_version 'tmux' tmux 1 -V
    report_tool_version 'tree' tree 1 --version
    report_tool_version 'Wget' wget 1 --version
    report_tool_version 'Chafa' chafa 1 --version
    report_tool_version 'MediaInfo' mediainfo 2 --Version
    report_tool_version 'Poppler' pdftotext 1 -v
    report_tool_version 'file' file 1 --version
    report_tool_version 'DNS tools' dig 1 -v
    report_tool_version 'grc' grc 1 --version
    report_tool_version 'pip' python3 1 -m pip --version
    report_tool_version 'command-not-found package' dpkg-query 1 -W "-f=\${Version}\n" command-not-found
  fi

  ui_line '' ''
  ui_section 'Interactive selections'
  case $editor in
    vim)
      if [ "$PACKAGE_MANAGER" = macports ]; then
        report_macports_tool_version 'Vim' vim 1 --version
      elif [ "$PACKAGE_MANAGER" = homebrew ]; then
        report_homebrew_tool_version 'Vim' vim vim 1 --version
      else
        report_tool_version 'Vim' vim 1 --version
      fi
      ;;
    nano)
      if [ "$PACKAGE_MANAGER" = macports ]; then
        report_macports_tool_version 'Nano' nano 1 --version
      elif [ "$PACKAGE_MANAGER" = homebrew ]; then
        report_homebrew_tool_version 'Nano' nano nano 1 --version
      else
        report_tool_version 'Nano' nano 1 --version
      fi
      ;;
    fresh)
      if [ "$PACKAGE_MANAGER" = macports ]; then
        report_macports_tool_version 'Fresh' fresh 1 --version
      elif [ "$PACKAGE_MANAGER" = homebrew ]; then
        report_homebrew_tool_version 'Fresh' fresh-editor fresh 1 --version
      else
        report_tool_version 'Fresh' fresh 1 --version
      fi
      ;;
    micro)
      if [ "$PACKAGE_MANAGER" = macports ]; then
        report_macports_tool_version 'Micro' micro 1 --version
      elif [ "$PACKAGE_MANAGER" = homebrew ]; then
        report_homebrew_tool_version 'Micro' micro micro 1 --version
      else
        report_tool_version 'Micro' micro 1 --version
      fi
      ;;
  esac

  if [ "$use_mise" = true ]; then
    report_tool_version 'Mise' mise 1 --version
    ui_summary_line 'Mise channel' "$mise_actual_channel"
  fi

  report_tool_version 'Lig' lig 1 --version
  ui_summary_line 'Lig channel' "$lig_actual_channel"

  case $show_fastfetch in
    always | first-pty)
      report_tool_version 'Fastfetch' fastfetch 1 --version
      ui_summary_line 'Fastfetch channel' "$fastfetch_actual_channel"
      ;;
  esac

  if [ "$prompt" = ohmyposh ]; then
    report_tool_version 'Oh My Posh' oh-my-posh 1 --version
    ui_summary_line 'Oh My Posh channel' "$omp_actual_channel"
  fi

  ui_end
}

ui_summary() {
  UI_ERROR=
  while :; do
    ui_clear
    ui_begin "$(icon_label "$ICON_WIZARD" 'Review installation plan')"
    ui_section 'System and operations'
    ui_summary_line 'Platform' "$PLATFORM"
    ui_summary_line 'Package manager' "$package_manager_action"
    ui_summary_line 'Git' "$git_action"
    ui_summary_line 'Repository' "$repository_action"
    ui_summary_line 'Base packages' "$base_packages_action"
    if [ "$PLATFORM" = macos ] && [ "$MACOS_ARCH" = x86_64 ] &&
      [ "$PACKAGE_MANAGER" = homebrew ]; then
      ui_text "$INTEL_HOMEBREW_NOTICE" "$COLOR_YELLOW$COLOR_BOLD"
    fi
    ui_summary_line 'Mise' "$(human_boolean "$use_mise")"
    [ "$use_mise" != true ] || ui_summary_line 'Mise channel' "$mise_install_channel"
    ui_line '' ''
    ui_section 'Zsh preferences'
    ui_summary_line 'Prompt' "$prompt"
    [ "$prompt" != ohmyposh ] || ui_summary_line 'Oh My Posh channel' "$omp_install_channel"
    ui_summary_line 'Editor' "$editor"
    ui_summary_line 'Fastfetch' "$show_fastfetch"
    case $show_fastfetch in always|first-pty) ui_summary_line 'Fastfetch channel' "$fastfetch_install_channel" ;; esac
    ui_summary_line 'Lig channel' "$lig_install_channel"
    ui_summary_line 'Load SSH keys' "$(human_boolean "$load_ssh_key")"
    ui_summary_line 'Show SSH keys' "$(human_boolean "$show_ssh_key")"
    ui_summary_line 'Require SSH askpass' "$(human_boolean "$askpass_require")"
    ui_line '' ''
    ui_text "$(icon_label "$ICON_SUCCESS" 'No installation operation has been performed yet.')" "$COLOR_GREEN$COLOR_BOLD"
    ui_line '' ''
    ui_line "$COLOR_BOLD$COLOR_GREEN" "$(icon_label "$ICON_CONTINUE" '[y] Confirm and apply this plan')"
    ui_line "$COLOR_YELLOW" "$(icon_label "$ICON_RESTART" '[r] Restart the wizard')"
    ui_line "$COLOR_RED" "$(icon_label "$ICON_QUIT" '[q] Quit and do nothing')"
    ui_show_error
    ui_end
    ui_read_key
    case $UI_KEY in
      y) return 0 ;;
      r) return 1 ;;
      q) exit 0 ;;
      *) UI_ERROR="Press y to confirm, r to restart, or q to quit." ;;
    esac
  done
}

# Import a previous preference namespace without retaining runtime aliases.
# Detect it from known preference suffixes, independently of its spelling.
normalize_zsh_preferences() {
  awk '
    function canonical(name, plain, leading) {
      plain = name
      sub(/^_+/, "", plain)
      leading = substr(name, 1, length(name) - length(plain))
      if (previous != "" && index(plain, previous "_") == 1)
        name = leading "DOTSH" substr(plain, length(previous) + 1)
      if (previous != "" && name == tolower(previous) "_zshenv") return "dotsh_zshenv"
      if (name == "DOTSH_USE_FZF_TAB") return "DOTSH_USE_FZF"
      return name
    }
    function rewrite(line, result, i, c, nextc, token, j) {
      result = ""
      for (i = 1; i <= length(line); i++) {
        c = substr(line, i, 1)
        if (quote == single) {
          result = result c
          if (c == single) quote = ""
          continue
        }
        if (c == "\\") {
          result = result c substr(line, i + 1, 1)
          i++
          continue
        }
        if (c == single && quote == "") { quote = c; result = result c; continue }
        if (c == "\"") { quote = quote == "" ? c : ""; result = result c; continue }
        if (c == "#" && quote == "" && (i == 1 || substr(line, i - 1, 1) ~ /[[:space:];]/))
          return result substr(line, i)
        if (c == "$") {
          result = result c
          if (substr(line, i + 1, 1) == "{") { result = result "{"; i++ }
          token = substr(line, i + 1)
          if (match(token, /^[A-Za-z_][A-Za-z0-9_]*/)) {
            token = substr(token, 1, RLENGTH)
            result = result canonical(token)
            i += length(token)
          }
          continue
        }
        if (quote == "" && c ~ /[A-Za-z_]/) {
          token = substr(line, i)
          match(token, /^[A-Za-z_][A-Za-z0-9_]*/)
          token = substr(token, 1, RLENGTH)
          nextc = substr(line, i + length(token), 1)
          result = result (nextc == "=" ? canonical(token) : token)
          i += length(token) - 1
          continue
        }
        result = result c
      }
      return result
    }
    BEGIN { single = sprintf("%c", 39) }
    NR == FNR {
      if ($0 ~ /^[[:space:]]*export [A-Z][A-Z0-9]*_USE_FZF(_TAB)?=/) {
        candidate = $0
        sub(/^[[:space:]]*export /, "", candidate)
        sub(/=.*/, "", candidate)
        fzf_names[candidate] = 1
      }
      if ($0 ~ /^[[:space:]]*export [A-Z][A-Z0-9]*_(PROMPT|STARTUP_PROFILE(_DEFAULT)?|SHOW_FASTFETCH|USE_MISE|USE_OH_MY_POSH|SSH_LOAD_KEY|SSH_SHOW_KEY|SSH_ASKPASS_REQUIRE)=/) {
        candidate = $0
        sub(/^[[:space:]]*export /, "", candidate)
        sub(/=.*/, "", candidate)
        namespace = candidate
        sub(/_.*/, "", namespace)
        if (!seen[candidate]++) score[namespace]++
      }
      next
    }
    {
      if (!selected++) {
        if (score["DOTSH"] >= 2) {
          previous = "DOTSH"
        } else {
          for (namespace in score) {
            if (score[namespace] >= 2 && score[namespace] > highest) {
              highest = score[namespace]; previous = namespace; ambiguous = 0
            } else if (score[namespace] == highest && highest >= 2) {
              ambiguous = 1
            }
          }
          if (ambiguous) {
            print "Ambiguous preference namespaces; migration was not applied." > "/dev/stderr"
            exit 1
          }
        }
        if (previous == "DOTSH") previous = ""
      }
      if ($0 ~ /^[[:space:]]*export [A-Z][A-Z0-9]*_USE_FZF_TAB=/) {
        candidate = $0
        sub(/^[[:space:]]*export /, "", candidate)
        sub(/=.*/, "", candidate)
        if ((candidate == "DOTSH_USE_FZF_TAB" || candidate == previous "_USE_FZF_TAB") &&
            (fzf_names["DOTSH_USE_FZF"] || fzf_names[previous "_USE_FZF"])) next
      }
      if (previous != "") sub("\\." tolower(previous) "-zprof-enabled", ".dotsh-zprof-enabled")
      $0 = rewrite($0)
      print
    }
  ' "$1" "$1"
}

generate_zshenv() {
  info 'Configuring Zsh preferences'

  source_file="$DOTFILES_DIR/zsh/.zshenv.init"
  generated_file="$DOTFILES_DIR/zsh/home/.zshenv"
  if is_non_interactive && [ -f "$generated_file" ]; then
    if normalize_zsh_preferences "$generated_file" | grep -q '^  dotsh_zshenv=' &&
       [ ! -e "$generated_file.pre-standalone" ]; then
      cp -p "$generated_file" "$generated_file.pre-standalone"
    fi
  fi
  [ -f "$source_file" ] || die "Missing Zsh template: $source_file"
  normalized_preferences=$(normalize_zsh_preferences "$source_file") || die 'Cannot normalize Zsh preferences.'

  mkdir -p "$(dirname "$generated_file")"
  temporary_file=$(mktemp "${generated_file}.tmp.XXXXXX") || die "Cannot create temporary Zsh environment file: $generated_file"

  generated_intel_package_manager=${DOTSH_INTEL_PACKAGE_MANAGER:-${DOTFILES_INTEL_PACKAGE_MANAGER:-macports}}
  case $generated_intel_package_manager in
    macports | homebrew) ;;
    *) generated_intel_package_manager=macports ;;
  esac

  GENERATED_DOTFILES_DIR=$(shell_single_quote "$DOTFILES_DIR")
  GENERATED_EDITOR_PATH=
  if [ "$PLATFORM" = macos ]; then
    case $editor in
      vim | nano)
        generated_editor_path=$(managed_editor_path "$editor") || die 'Cannot determine the managed editor path.'
        GENERATED_EDITOR_PATH=$(shell_single_quote "$generated_editor_path")
        ;;
    esac
  fi
  export GENERATED_DOTFILES_DIR GENERATED_EDITOR_PATH

  printf '%s\n' "$normalized_preferences" | awk \
    -v intel_package_manager="$generated_intel_package_manager" \
    -v prompt="$prompt" \
    -v editor="$editor" \
    -v show_fastfetch="$show_fastfetch" \
    -v use_mise="$use_mise" \
    -v use_fzf="${use_fzf:-true}" \
    -v load_ssh_key="$load_ssh_key" \
    -v show_ssh_key="$show_ssh_key" \
    -v askpass_require="$askpass_require" '
      BEGIN { skip_bootstrap = 0; skip_startup_profile = 0 }
      /^  dotsh_zshenv=/ { skip_bootstrap = 1; next }
      skip_bootstrap && /^  : \$\{ZDOTDIR:=~\}/ { skip_bootstrap = 0 }
      skip_bootstrap { next }
      /^  case \$\{DOTSH_STARTUP_PROFILE:-\$DOTSH_STARTUP_PROFILE_DEFAULT\} in$/ {
        skip_startup_profile = 1
        next
      }
      skip_startup_profile {
        if (/^  esac$/) skip_startup_profile = 0
        next
      }
      /^  export DOTSH_STARTUP_PROFILE(_DEFAULT)?=/ { next }
      /^  export DOTSH_USE_FZF=/ { next }
      /source "\$DOTFILES_DIR\/zsh\/helpers\/tool-bootstrap.zsh"/ { next }
      /^if \[ -n "\$\{ZSH_VERSION-\}" \]; then/ {
        print
        print "  setopt no_global_rcs"
        print "  [[ ! -o interactive ]] || umask o-w"
        print "  export DOTSH_USE_FZF=" use_fzf
        next
      }
      /^  setopt no_global_rcs$/ { next }
      /^  \[\[ ! -o interactive \]\] \|\| umask o-w$/ { next }
      /if \[\[ \$\(uname -m\) == x86_64 \]\]; then/ { $0 = "    if [[ $CPUTYPE == x86_64 ]]; then" }
      /^  export DOTFILES_DIR=/ { $0 = "  export DOTFILES_DIR=" ENVIRON["GENERATED_DOTFILES_DIR"] }
      /^  export DOTSH_INTEL_PACKAGE_MANAGER=/ { $0 = "  export DOTSH_INTEL_PACKAGE_MANAGER=" intel_package_manager; }
      /^  export DOTSH_PROMPT=/ { $0 = "  export DOTSH_PROMPT=" prompt; }
      /^  export DOTSH_SHOW_FASTFETCH=/ { $0 = "  export DOTSH_SHOW_FASTFETCH=" show_fastfetch; }
      /^  export DOTSH_USE_FZF_FROM_[A-Z0-9_]+=/ { next }
      /^  export FZF_COMPLETION_TRIGGER=/ {
        print "  if [[ $DOTSH_USE_FZF == true ]]; then"
        print "  " $0
        print "  fi"
        next
      }
      /^  export DOTSH_USE_MISE=/ { $0 = "  export DOTSH_USE_MISE=" use_mise; }
      /^  export DOTSH_SSH_LOAD_KEY=/ { $0 = "  export DOTSH_SSH_LOAD_KEY=" load_ssh_key; }
      /^  export DOTSH_SSH_SHOW_KEY=/ { $0 = "  export DOTSH_SSH_SHOW_KEY=" show_ssh_key; }
      /^  export DOTSH_SSH_ASKPASS_REQUIRE=/ { $0 = "  export DOTSH_SSH_ASKPASS_REQUIRE=" askpass_require; }
      /^  export EDITOR=/ {
        print "  export EDITOR=\"" editor "\""
        if (ENVIRON["GENERATED_EDITOR_PATH"] != "")
          print "  EDITOR=" ENVIRON["GENERATED_EDITOR_PATH"]
        next
      }
      { print }
    ' >| "$temporary_file" || {
    rm -f "$temporary_file"
    die "Cannot generate Zsh environment file: $generated_file"
  }
  mv -f "$temporary_file" "$generated_file" || {
    rm -f "$temporary_file"
    die "Cannot install generated Zsh environment file: $generated_file"
  }
  unset GENERATED_DOTFILES_DIR GENERATED_EDITOR_PATH
  # A previous wordcode file must not restore the removed legacy bootstrap.
  rm -f "$generated_file.zwc"
}

configure_non_interactive() {
  # Keep package selection aligned with the defaults in zsh/.zshenv.init.
  prompt=ohmyposh
  editor=micro
  show_fastfetch=first-pty
  use_mise=true
  omp_install_method=${omp_install_method:-package-manager}
  fastfetch_install_method=${fastfetch_install_method:-package-manager}
  mise_install_method=${mise_install_method:-package-manager}
  lig_install_method=${lig_install_method:-package-manager}
  use_fzf=true
  load_ssh_key=false
  show_ssh_key=false
  askpass_require=false
}

value_from_choices() {
  printf '%s\n' "$normalized_choices" | awk -v variable="$1" '
    $0 ~ "^  export " variable "=" {
      sub("^  export " variable "=", "")
      sub(/[[:space:]]+#.*/, "")
      gsub(/^\"|\"$/, "")
      if ($0 ~ /^\$\{[A-Za-z_][A-Za-z0-9_]*:=.*\}$/) {
        sub(/^\$\{[A-Za-z_][A-Za-z0-9_]*:=/, "")
        sub(/\}$/, "")
      }
      gsub(/^"|"$/, "")
      if (substr($0, 1, 1) == sprintf("%c", 39)) $0 = substr($0, 2, length($0) - 2)
      print
      exit
    }
  '
}

load_saved_fzf_preference() {
  use_fzf=true
  choices_file="$DOTFILES_DIR/zsh/home/.zshenv"
  [ -f "$choices_file" ] || return 0
  normalized_choices=$(normalize_zsh_preferences "$choices_file") || die 'Cannot read saved Zsh preferences.'
  saved_fzf=$(value_from_choices DOTSH_USE_FZF)
  case $saved_fzf in
    true | false) use_fzf=$saved_fzf ;;
  esac
}

load_non_interactive_choices() {
  choices_file="$DOTFILES_DIR/zsh/home/.zshenv"
  [ -f "$choices_file" ] || return 0
  normalized_choices=$(normalize_zsh_preferences "$choices_file") || die 'Cannot read saved Zsh preferences.'

  saved_value=$(value_from_choices EDITOR)
  case $saved_value in
    '') ;;
    micro | fresh | vim | nano) editor=$saved_value ;;
    *) die "Saved EDITOR value is invalid: $saved_value" ;;
  esac

  saved_value=$(value_from_choices DOTSH_SHOW_FASTFETCH)
  if [ -n "$saved_value" ]; then
    show_fastfetch=$(normalize_fastfetch_mode "$saved_value") ||
      die "Saved DOTSH_SHOW_FASTFETCH value is invalid: $saved_value"
  fi

  for choice in \
    'use_mise DOTSH_USE_MISE' \
    'use_fzf DOTSH_USE_FZF' 'load_ssh_key DOTSH_SSH_LOAD_KEY' \
    'show_ssh_key DOTSH_SSH_SHOW_KEY' 'askpass_require DOTSH_SSH_ASKPASS_REQUIRE'; do
    choice_name=${choice%% *}
    choice_variable=${choice#* }
    choice_value=$(value_from_choices "$choice_variable")
    case $choice_value in
      '') ;;
      true | false)
        case $choice_name in
          use_mise) use_mise=$choice_value ;;
          use_fzf) use_fzf=$choice_value ;;
          load_ssh_key) load_ssh_key=$choice_value ;;
          show_ssh_key) show_ssh_key=$choice_value ;;
          askpass_require) askpass_require=$choice_value ;;
        esac
        ;;
      *) die "Saved $choice_variable value is invalid: $choice_value" ;;
    esac
  done
  saved_prompt=$(value_from_choices DOTSH_PROMPT)
  case $saved_prompt in
    '' | powerlevel10k)
      saved_oh_my_posh=$(value_from_choices DOTSH_USE_OH_MY_POSH)
      case $saved_oh_my_posh in
        '') ;;
        true) prompt=ohmyposh ;;
        false) prompt=minimal ;;
        *) die "Saved DOTSH_USE_OH_MY_POSH value is invalid: $saved_oh_my_posh" ;;
      esac
      ;;
    ohmyposh | minimal) prompt=$saved_prompt ;;
    *) die "Saved DOTSH_PROMPT value is invalid: $saved_prompt" ;;
  esac
  return 0
}

install_editor() {
  if editor_available; then
    info "$editor already installed; skipping installation"
    link_editor_config
    return 0
  fi
  case $editor in
    vim)
      if [ "$PACKAGE_MANAGER" = macports ]; then
        install_macports_ports vim
      elif [ "$PACKAGE_MANAGER" = homebrew ]; then
        brew install -y vim
      else
        run_apt_get install -y vim
      fi
      ;;
    nano)
      if [ "$PACKAGE_MANAGER" = macports ]; then
        install_macports_ports nano
      elif [ "$PACKAGE_MANAGER" = homebrew ]; then
        brew install -y nano
      else
        run_apt_get install -y nano
      fi
      ;;
    fresh) install_fresh ;;
    micro) install_micro ;;
  esac
  editor_available || die "Editor installation failed: $editor"
  link_editor_config
}

managed_editor_path() {
  case $PACKAGE_MANAGER in
    macports) printf '%s/bin/%s\n' "$MACPORTS_PREFIX" "$1" ;;
    homebrew)
      managed_brew_prefix=$(brew --prefix) || die 'Cannot determine the Homebrew prefix.'
      [ -n "$managed_brew_prefix" ] || die 'Cannot determine the Homebrew prefix.'
      printf '%s/opt/%s/bin/%s\n' "$managed_brew_prefix" "$1" "$1"
      ;;
    *) return 1 ;;
  esac
}

editor_available() {
  if [ "$PLATFORM" = macos ]; then
    case $editor in
      vim | nano)
        editor_path=$(managed_editor_path "$editor") || return 1
        [ -x "$editor_path" ]
        return
        ;;
    esac
  fi
  selected_tool_available "$editor"
}

selected_tool_available() {
  selected_tool=$1
  if [ "$selected_tool" = vim ] && [ "$PLATFORM" != macos ]; then
    selected_vim=$(command -v vim 2>/dev/null || true)
    [ -n "$selected_vim" ] &&
      "$selected_vim" --version 2>/dev/null | grep -q -- '+eval'
    return
  fi

  command -v "$selected_tool" >/dev/null 2>&1 ||
    [ -x "$HOME/.local/bin/$selected_tool" ] && return 0

  if [ "$PLATFORM" != macos ]; then
    return 1
  fi

  selected_macports_prefix=${MACPORTS_PREFIX:-/opt/local}
  [ -x "$selected_macports_prefix/bin/$selected_tool" ] && return 0
  [ "$selected_macports_prefix" = /opt/local ] ||
    [ ! -x "/opt/local/bin/$selected_tool" ] || return 0

  selected_homebrew_prefix=${HOMEBREW_PREFIX:-}
  [ -z "$selected_homebrew_prefix" ] ||
    [ ! -x "$selected_homebrew_prefix/bin/$selected_tool" ] || return 0
  [ ! -x "/opt/homebrew/bin/$selected_tool" ] || return 0
  [ ! -x "/usr/local/bin/$selected_tool" ] || return 0

  selected_brew=$(command -v brew 2>/dev/null || true)
  if [ -n "$selected_brew" ]; then
    selected_homebrew_prefix=$($selected_brew --prefix 2>/dev/null || true)
    [ -z "$selected_homebrew_prefix" ] ||
      [ ! -x "$selected_homebrew_prefix/bin/$selected_tool" ] || return 0
  fi
  return 1
}

link_editor_config() {
  editor_config="$DOTFILES_DIR/$editor"
  case $editor in
    nano)
      mkdir -p "$HOME/.cache/nano/backups"
      [ -e "$editor_config" ] && link_path "$editor_config" "$HOME/.config/nano"
      ;;
    vim)
      [ -e "$editor_config" ] && link_path "$editor_config" "$HOME/.config/vim"
      ;;
    *)
      [ -e "$editor_config" ] && link_path "$editor_config" "$HOME/.config/$editor"
      ;;
  esac
}

install_micro() {
  if [ "$PACKAGE_MANAGER" = macports ]; then
    install_macports_ports micro
  elif [ "$PACKAGE_MANAGER" = homebrew ]; then
    brew install -y micro
  else
    run_apt_get install -y micro
  fi
  link_editor_config
}

install_fresh() {
  if [ "$PACKAGE_MANAGER" = macports ]; then
    install_macports_ports fresh
  elif [ "$PACKAGE_MANAGER" = homebrew ]; then
    brew install -y fresh-editor
  else
    architecture=$(dpkg --print-architecture)
    download_url=$(
      curl -fsSL https://api.github.com/repos/sinelaw/fresh/releases/latest |
        grep 'browser_download_url' |
        grep "_${architecture}\.deb" |
        head -n 1 |
        cut -d '"' -f 4
    ) || true
    [ -n "$download_url" ] || die "No Fresh package found for $architecture."
    package_file="${TMPDIR:-/tmp}/fresh-editor.$$.deb"
    TEMP_PACKAGE_FILE=$package_file
    curl -fsSL "$download_url" -o "$package_file"
    run_apt_get install -y "$package_file"
    rm -f "$package_file"
    TEMP_PACKAGE_FILE=
  fi
  link_editor_config
}

report_legacy_mise_artifacts() {
  # Read-only migration aid. The installer no longer creates these artifacts,
  # but an older installation may still have them. Nothing is removed here:
  # report the paths so they can be backed up and migrated deliberately.
  legacy_config_root=${MISE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mise}
  legacy_data_root=${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}
  legacy_artifacts=0

  legacy_dotfiles=$DOTFILES_DIR
  if legacy_dotfiles=$(CDPATH='' cd -- "$DOTFILES_DIR" 2>/dev/null && pwd -P); then :; else legacy_dotfiles=$DOTFILES_DIR; fi

  if [ -L "$legacy_config_root" ]; then
    legacy_target=$(CDPATH='' cd -- "$legacy_config_root" 2>/dev/null && pwd -P) || legacy_target=
    case ${legacy_target:-} in
      "$legacy_dotfiles"|"$legacy_dotfiles"/*)
        info "Mise configuration $legacy_config_root links into $legacy_dotfiles; checkout edits are live configuration. Back it up before detaching it."
        legacy_artifacts=1
        ;;
    esac
  fi

  legacy_fragment="$legacy_config_root/conf.d/dotsh-runtimes.toml"
  if [ -L "$legacy_fragment" ]; then
    legacy_fragment_target=$(readlink "$legacy_fragment") || legacy_fragment_target=
    case ${legacy_fragment_target:-} in
      "$legacy_dotfiles/mise/runtime-prompt/generated/managed.toml"|"$legacy_dotfiles/mise/runtime-prompt/generated/discovery.toml"|"$DOTFILES_DIR/mise/runtime-prompt/generated/managed.toml"|"$DOTFILES_DIR/mise/runtime-prompt/generated/discovery.toml")
        info "Mise fragment managed by this checkout: $legacy_fragment"
        ;;
      *)
        info "Unverified Mise fragment: $legacy_fragment -> ${legacy_fragment_target:-unresolved}; inspect its owner before unlinking"
        ;;
    esac
    legacy_artifacts=1
  fi

  legacy_plugin="$legacy_data_root/plugins/dotsh-runtime-discovery"
  if [ -L "$legacy_plugin" ] || [ -e "$legacy_plugin" ]; then
    legacy_plugin_target=
    [ -L "$legacy_plugin" ] && legacy_plugin_target=$(readlink "$legacy_plugin")
    case ${legacy_plugin_target:-} in
      "$legacy_dotfiles/mise/runtime-prompt/plugin"|"$DOTFILES_DIR/mise/runtime-prompt/plugin")
        info "Mise plugin managed by this checkout: $legacy_plugin (left in place; review before unlinking)"
        ;;
      *)
        info "Unverified Mise plugin: $legacy_plugin; inspect its owner before changing it"
        ;;
    esac
    legacy_artifacts=1
  fi

  if [ -e "${XDG_DATA_HOME:-$HOME/.local/share}/dotsh-mise/system" ]; then
    info "Legacy proxy installations: ${XDG_DATA_HOME:-$HOME/.local/share}/dotsh-mise/system (keep them until dependents migrate)"
    legacy_artifacts=1
  fi

  if [ "$legacy_artifacts" = 1 ]; then
    info 'Potential legacy Mise artifacts detected; see docs/mise-runtime-prompt.md before removing anything.'
  fi
  return 0
}

install_mise() {
  mkdir -p "$HOME/.local/bin"
  if command -v mise >/dev/null 2>&1 || [ -x "$HOME/.local/bin/mise" ]; then
    mise_actual_channel='already present (source unknown)'
    info 'Mise already installed; skipping installation'
  elif [ "$mise_install_channel" = "$PACKAGE_MANAGER" ] && package_manager_has_tool mise; then
    mise_actual_channel=$PACKAGE_MANAGER
    case $PACKAGE_MANAGER in
      macports) install_macports_ports mise ;;
      homebrew) brew install -y mise ;;
      apt) run_apt_get install -y mise ;;
    esac
  else
    mise_actual_channel='official release'
    info 'Installing Mise with the official installer'
    MISE_INSTALL_PATH="$HOME/.local/bin/mise"
    export MISE_INSTALL_PATH
    curl -fsSL https://mise.run | sh
  fi
  PATH="$HOME/.local/bin:$PATH"
  export PATH
  command -v mise >/dev/null 2>&1 || [ -x "$HOME/.local/bin/mise" ] || return 1
  # Mise owns its configuration. Do not replace an existing user directory or
  # install generated prompt hooks and activation caches.
  report_legacy_mise_artifacts
}

install_fastfetch() {
  if selected_tool_available fastfetch; then
    fastfetch_actual_channel='already present (source unknown)'
    info 'Fastfetch already installed; skipping installation'
    link_path "$DOTFILES_DIR/fastfetch" "$HOME/.config/fastfetch"
    return 0
  fi
  if [ "$fastfetch_install_channel" = "$PACKAGE_MANAGER" ] && package_manager_has_tool fastfetch && [ "$PACKAGE_MANAGER" = macports ]; then
    fastfetch_actual_channel=$PACKAGE_MANAGER
    install_macports_ports fastfetch
  elif [ "$fastfetch_install_channel" = "$PACKAGE_MANAGER" ] && package_manager_has_tool fastfetch && [ "$PACKAGE_MANAGER" = homebrew ]; then
    fastfetch_actual_channel=$PACKAGE_MANAGER
    brew install -y fastfetch
  elif [ "$fastfetch_install_channel" = "$PACKAGE_MANAGER" ] && package_manager_has_tool fastfetch && [ "$PACKAGE_MANAGER" = apt ]; then
    fastfetch_actual_channel=$PACKAGE_MANAGER
    run_apt_get install -y fastfetch
  else
    fastfetch_actual_channel='official release'
    install_fastfetch_release
  fi
  selected_tool_available fastfetch || die 'Fastfetch installation failed.'
  link_path "$DOTFILES_DIR/fastfetch" "$HOME/.config/fastfetch"
}

install_fastfetch_release() {
  case $(uname -s):$(uname -m) in
    Darwin:*)
      fastfetch_asset=fastfetch-macos-universal.zip
      ;;
    Linux:x86_64|Linux:amd64)
      fastfetch_asset=fastfetch-linux-amd64.deb
      ;;
    Linux:aarch64|Linux:arm64)
      fastfetch_asset=fastfetch-linux-aarch64.deb
      ;;
    *) die "No official Fastfetch release asset for $(uname -s)/$(uname -m)." ;;
  esac
  TEMP_DOWNLOAD_DIR=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-fastfetch.XXXXXX") ||
    die 'Cannot create a temporary directory for Fastfetch.'
  fastfetch_archive="$TEMP_DOWNLOAD_DIR/$fastfetch_asset"
  curl -fsSL "https://github.com/fastfetch-cli/fastfetch/releases/latest/download/$fastfetch_asset" -o "$fastfetch_archive"
  if [ "$PLATFORM" = macos ]; then
    have unzip || die 'unzip is required to install Fastfetch from its official release.'
    unzip -q "$fastfetch_archive" -d "$TEMP_DOWNLOAD_DIR"
    fastfetch_binary="$TEMP_DOWNLOAD_DIR/fastfetch-macos-universal/usr/bin/fastfetch"
    [ -x "$fastfetch_binary" ] || die 'The official Fastfetch archive did not contain its binary.'
    mkdir -p "$HOME/.local/bin"
    install -m 755 "$fastfetch_binary" "$HOME/.local/bin/fastfetch"
  else
    run_apt_get install -y "$fastfetch_archive"
  fi
  rm -rf -- "$TEMP_DOWNLOAD_DIR"
  TEMP_DOWNLOAD_DIR=
}

install_oh_my_posh() {
  if selected_tool_available oh-my-posh; then
    omp_actual_channel='already present (source unknown)'
    info 'Oh My Posh already installed; skipping installation'
    link_path "$DOTFILES_DIR/oh-my-posh" "$HOME/.config/oh-my-posh"
    return 0
  fi
  if [ "$omp_install_channel" = "$PACKAGE_MANAGER" ] && package_manager_has_tool oh-my-posh && [ "$PACKAGE_MANAGER" = macports ]; then
    omp_actual_channel=$PACKAGE_MANAGER
    install_macports_ports oh-my-posh
  elif [ "$omp_install_channel" = "$PACKAGE_MANAGER" ] && package_manager_has_tool oh-my-posh && [ "$PACKAGE_MANAGER" = homebrew ]; then
    omp_actual_channel=$PACKAGE_MANAGER
    brew install -y oh-my-posh
  elif [ "$omp_install_channel" = "$PACKAGE_MANAGER" ] && package_manager_has_tool oh-my-posh && [ "$PACKAGE_MANAGER" = apt ]; then
    omp_actual_channel=$PACKAGE_MANAGER
    run_apt_get install -y oh-my-posh
  else
    omp_actual_channel='official release'
    mkdir -p "$HOME/.local/bin"
    have bash || die 'bash is required to install Oh My Posh.'
    TEMP_PACKAGE_FILE=$(mktemp "${TMPDIR:-/tmp}/oh-my-posh-install.XXXXXX") ||
      die 'Cannot create a temporary file for the Oh My Posh installer.'
    curl -fsSL https://ohmyposh.dev/install.sh -o "$TEMP_PACKAGE_FILE"
    bash "$TEMP_PACKAGE_FILE" -d "$HOME/.local/bin"
    rm -f -- "$TEMP_PACKAGE_FILE"
    TEMP_PACKAGE_FILE=
  fi
  selected_tool_available oh-my-posh || die 'Oh My Posh installation failed.'
  link_path "$DOTFILES_DIR/oh-my-posh" "$HOME/.config/oh-my-posh"
}

install_lig_local() {
  if selected_tool_available lig; then
    lig_actual_channel='already present (source unknown)'
    info 'Lig already installed; skipping installation'
    return 0
  fi

  if [ "$lig_install_channel" = "$PACKAGE_MANAGER" ] && package_manager_has_tool lig; then
    lig_actual_channel=$PACKAGE_MANAGER
    case $PACKAGE_MANAGER in
      macports) install_macports_ports lig ;;
      homebrew) brew install -y lig ;;
      apt) run_apt_get install -y lig ;;
    esac
  else
    lig_actual_channel='official release'
    mkdir -p "$HOME/.local/bin"
    info 'Installing the latest compatible Lig release'
    curl -fsSL \
      https://github.com/KevenGoncalves/lig/releases/latest/download/install.sh |
      LIG_INSTALL_DIR="$HOME/.local/bin" sh
  fi
  selected_tool_available lig || die 'Lig installation failed.'
}

apply_installation() {
  info 'Starting installation'
  PATH="$HOME/.local/bin:$PATH"
  export PATH
  setup_platform
  info "Detected platform: $PLATFORM"
  install_git
  clone_repository
  DOTFILES_DIR=$(cd "$DOTFILES_DIR" && pwd -P) || die 'Cannot resolve the dotfiles checkout path.'
  export DOTFILES_DIR
  install_required_packages_once

  if is_non_interactive; then
    load_non_interactive_choices
  fi
  apply_config_choices
  if is_non_interactive; then
    resolve_tool_install_channels
  fi

  generate_zshenv
  zshenv_source="$DOTFILES_DIR/zsh/home/.zshenv"
  success 'Generated Zsh preferences'

  install_base_links "$zshenv_source"
  install_uv_defaults
  success 'Created base configuration links'
  info "Installing selected editor: $editor"
  install_editor
  success "Editor ready: $editor"

  info 'Installing Lig'
  install_lig_local
  success "Lig ready ($lig_actual_channel)"

  if [ "$use_mise" = true ]; then
    info 'Preparing Mise integration'
    install_mise
    success "Mise ready ($mise_actual_channel)"
  fi
  case $show_fastfetch in
    always | first-pty)
      info 'Installing Fastfetch'
      install_fastfetch
      success "Fastfetch ready ($fastfetch_actual_channel)"
      ;;
  esac
  if [ "$prompt" = ohmyposh ]; then
    info 'Installing Oh My Posh'
    install_oh_my_posh
    success "Oh My Posh ready ($omp_actual_channel)"
  fi
  success 'Selected tools and configurations are ready'
  return 0
}

main() {
  parse_arguments "$@"
  check_unprivileged_invocation

  if is_non_interactive; then
    info 'Starting non-interactive mode'
    check_prerequisites
    detect_platform
    check_package_manager_prerequisites
    info "Detected platform: $PLATFORM"
    if [ "$PLATFORM" = macos ] && [ "$MACOS_ARCH" = x86_64 ] &&
      [ "$PACKAGE_MANAGER" = homebrew ]; then
      info "$INTEL_HOMEBREW_NOTICE"
    fi
    configure_non_interactive
  else
    check_interactive_terminal
    ui_intro
    check_prerequisites
    detect_platform

    while :; do
      set_interactive_defaults
      collect_interactive_choices
      check_package_manager_prerequisites
      inspect_installation_state
      ui_summary && break
    done

    ui_clear
    info 'Applying the approved installation plan'
  fi

  apply_installation

  if ! is_non_interactive; then
    show_installed_tool_versions
  fi

  success 'Installation complete. Start a new Zsh login session to load the configuration.'
}

main "$@"
