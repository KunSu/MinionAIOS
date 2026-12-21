#!/usr/bin/env bash
# Install MinionAIOS in one step: list what this machine still needs and explain why,
# ask once, then install it all. Running again skips what is already installed.
#
# Usage: bash install.sh [--yes] [--dry-run]
#   --yes      skip confirmation      --dry-run  print the plan and stop
# MINION_HOME overrides ~/.minion, MINION_BIN overrides ~/.local/bin.
if [ -z "${BASH_VERSION:-}" ]; then echo "install.sh: run with bash: bash install.sh" >&2; exit 1; fi
set -eu

die() { echo "install.sh: $*" >&2; exit 1; }
yes=0 dry=0
for a in "$@"; do
  case "$a" in --yes) yes=1 ;; --dry-run) dry=1 ;; *) die "unknown option: $a (see usage at the top of this file)" ;; esac
done
[ "${BASH_VERSINFO[0]}" -gt 3 ] || { [ "${BASH_VERSINFO[0]}" -eq 3 ] && [ "${BASH_VERSINFO[1]}" -ge 2 ]; } || die "requires bash 3.2 or newer (found $BASH_VERSION)"

root=$(cd "$(dirname "$0")" && pwd -P)   # use the physical path so the link compares equal from any path
bindir=${MINION_BIN:-$HOME/.local/bin}
home=${MINION_HOME:-$HOME/.minion}
minion="$root/bin/minion"
lock="$root/skills/third-party.lock"
link="$bindir/minion"
os=$(uname)
short() { case "$1" in "$HOME"/*) echo "~${1#"$HOME"}" ;; *) echo "$1" ;; esac; }

find_brew() {  # MINION_BREW_PATHS replaces the usual install locations (for tests)
  command -v brew 2> /dev/null && return
  local b
  for b in ${MINION_BREW_PATHS-/opt/homebrew/bin/brew /usr/local/bin/brew /home/linuxbrew/.linuxbrew/bin/brew}; do
    if [ -x "$b" ]; then echo "$b"; return; fi
  done
}
orig_path=$PATH
brew=$(find_brew || true)
if [ -n "$brew" ]; then eval "$("$brew" shellenv)"; fi   # include tools already installed through Homebrew

# The plan uses "name|why" lines. With set -u, bash 3.2 fails on an empty "${a[@]}", so use
# ${a[@]+...} guards. Homebrew and Apple's Command Line Tools need sudo.
plan=() tplan=() tools=() already=() newly=() syspkgs=() sudo=0 clt=0 syspkg=''
if [ "$os" = Darwin ] && ! xcode-select -p > /dev/null 2>&1; then
  clt=1 sudo=1   # without these tools, /usr/bin/git is a stub that opens a dialog; do not call it
  plan+=("Apple's Command Line Tools|provide git, which this setup depends on")
elif git --version > /dev/null 2>&1; then
  already+=("git $(git --version | awk '{ print $3 }')")
elif [ "$os" = Darwin ]; then
  die "git cannot run; reinstall Apple's Command Line Tools (xcode-select --install), then run bash install.sh again"
elif [ -n "$brew" ]; then
  tools+=(git); tplan+=("git|required throughout this setup")
else
  syspkgs+=(git)   # Linux without git: Homebrew itself needs git, so the system package manager installs it
fi
version() {
  case "$1" in
    git) git --version | awk '{ print $3 }' ;;
    jq) jq --version | sed 's/^jq-//' ;;
    gitleaks) gitleaks version ;;
    shellcheck) shellcheck --version | awk '/^version:/ { print $2 }' ;;
  esac
}
need() {  # need <command> <why>
  if command -v "$1" > /dev/null 2>&1; then already+=("$1 $(version "$1")"); else tools+=("$1"); tplan+=("$1|$2"); fi
}
need jq "reads and merges JSON settings files"
need gitleaks "finds passwords and keys in files"
need shellcheck "finds bugs in the repo's shell scripts"
if [ ${#tools[@]} -gt 0 ] && [ -z "$brew" ]; then
  sudo=1
  command -v curl > /dev/null 2>&1 || syspkgs+=(curl)   # the Homebrew installer downloads with curl
  plan+=("Homebrew|the package manager that installs ${tools[*]}")
fi
if [ ${#syspkgs[@]} -gt 0 ]; then
  for pm in apt-get dnf yum zypper pacman; do
    if command -v "$pm" > /dev/null 2>&1; then syspkg=$pm; break; fi
  done
  [ -n "$syspkg" ] || die "${syspkgs[*]} missing; install with your package manager, then run bash install.sh again"
  sudo=1
  plan=("${syspkgs[*]}|needed before anything else; installed with $syspkg" ${plan[@]+"${plan[@]}"})
fi
plan+=(${tplan[@]+"${tplan[@]}"})

# Installed skills are current if they match this lock and none are missing.
skills_ok() {
  local t="$root/skills/third-party" name
  cmp -s "$lock" "$t/.lock" 2> /dev/null && [ -f "$t/.sources" ] || return 1
  while read -r name _; do [ -f "$t/$name/SKILL.md" ] || return 1; done < "$t/.sources"
}
skills_ok || plan+=("default skills|skills pinned in skills/third-party.lock, copied to $(short "$root")/skills/third-party/")
backup=''
if [ -L "$link" ] && [ "$(readlink "$link")" = "$minion" ]; then :
elif [ -e "$link" ] || [ -L "$link" ]; then  # replace the existing minion and keep a backup beside it
  backup="$link.backup-$(date +%Y%m%d-%H%M%S)"
  k=1; while [ -e "$backup" ] || [ -L "$backup" ]; do k=$((k + 1)); backup="$link.backup-$(date +%Y%m%d-%H%M%S)-$k"; done
  if [ -L "$link" ]; then was="a link to $(readlink "$link")"; elif [ -d "$link" ]; then was="a directory"; else was="a file"; fi
  plan+=("$(short "$link")|replace it with a link to bin/minion; keep the current one ($was) as $(short "$backup")")
else plan+=("$(short "$link")|a link to bin/minion, so you can run minion from any directory"); fi
[ -d "$home/workstreams" ] || plan+=("$(short "$home")/workstreams/|stores your private workstreams")
# A first workstream, so a session can start right after installing.
first=''
if ! ls "$home"/workstreams/*/AGENTS.md > /dev/null 2>&1; then
  first=personal; plan+=("$(short "$home")/workstreams/$first/|your first workstream; start Claude Code or Codex there")
fi

profile() {  # the shell startup file that sets PATH
  case "$(basename "${SHELL:-sh}")" in
    zsh) echo ~/.zshrc ;;
    bash) if [ "$os" = Darwin ]; then echo ~/.bash_profile; else echo ~/.bashrc; fi ;;
    *) echo "your shell's startup file" ;;
  esac
}
summary() {
  local t="$root/skills/third-party"
  echo "MinionAIOS is installed."
  [ ${#already[@]} -eq 0 ] || echo "  already installed: $(IFS=,; echo "${already[*]}" | sed 's/,/, /g')"
  [ ${#newly[@]} -eq 0 ] || echo "  installed now:     $(IFS=,; echo "${newly[*]}" | sed 's/,/, /g')"
  echo "  minion:            $(short "$link") -> $(short "$minion")"
  [ -z "$backup" ] || echo "  replaced:          saved the old minion as $(short "$backup")"
  echo "  skills:            $(wc -l < "$t/.sources" | tr -d ' ') in $(short "$t")/, pinned in skills/third-party.lock"
  echo "  workstreams:       $(short "$home")/workstreams/"
  case ":$PATH:" in
    *":$bindir:"*) ;;
    *) echo "  next: add $(short "$bindir") to PATH by adding this line to $(short "$(profile)"): export PATH=\"$bindir:\$PATH\"" ;;
  esac
  if [ -n "$brew" ] && ! PATH=$orig_path command -v brew > /dev/null 2>&1; then
    echo "  next: add Homebrew and its tools to PATH by adding this line to $(short "$(profile)"): eval \"\$($brew shellenv)\""
  fi
  if [ -n "$first" ]; then
    echo "  next: start a session: cd $(short "$home")/workstreams/$first && claude   (or codex)"
  else
    echo "  next: update your workstreams: minion workstream update"
  fi
}

if [ ${#plan[@]} -eq 0 ]; then
  echo "Everything is already installed."
  if [ "$dry" = 0 ]; then "$minion" skills link; fi   # let sessions in the core folder load its skills through these links
  summary
  exit 0
fi
echo "MinionAIOS will install:"
i=0
for p in ${plan[@]+"${plan[@]}"}; do i=$((i + 1)); printf '  %d. %s: %s\n' "$i" "${p%%|*}" "${p#*|}"; done
is_root=0; [ "$(id -u)" = 0 ] && is_root=1
if [ "$sudo" = 1 ] && [ "$is_root" = 0 ]; then
  command -v sudo > /dev/null 2>&1 || die "this needs sudo, which is missing; install sudo or run bash install.sh as root"
  echo "Installation needs your password once (sudo)."
fi
[ "$dry" = 0 ] || exit 0
if [ "$yes" = 0 ]; then
  [ -t 0 ] || die "input is not a terminal; run bash install.sh --yes to install without confirmation"
  printf 'Install? [Y/n] '
  read -r answer || answer=n
  case "$answer" in ''|y|Y|yes|Yes) ;; *) echo "Nothing was changed."; exit 1 ;; esac
fi

root() { if [ "$is_root" = 1 ]; then "$@"; else sudo "$@"; fi; }   # root needs no sudo (containers)
if [ "$sudo" = 1 ] && [ "$is_root" = 0 ]; then
  sudo -v   # ask for the password once; the loop keeps sudo authorization active during installation
  ( set +e; while kill -0 $$ 2> /dev/null; do sudo -n true; sleep 50; done ) > /dev/null 2>&1 &
  keep=$!
  trap 'kill "$keep" 2> /dev/null || true' EXIT
fi
if [ "$clt" = 1 ]; then
  # Homebrew's method for installing without a dialog: this flag makes softwareupdate list the Command Line Tools.
  flag=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
  touch "$flag"
  label=$(softwareupdate -l 2> /dev/null | sed -n 's/^[* ]*Label: \(Command Line Tools.*\)$/\1/p' | sort -V | tail -1)
  if [ -n "$label" ]; then
    root softwareupdate -i "$label" || true
    root xcode-select --switch /Library/Developer/CommandLineTools || true
  fi
  rm -f "$flag"
  if ! xcode-select -p > /dev/null 2>&1; then  # if installation without a dialog fails, open Apple's dialog and wait
    xcode-select --install > /dev/null 2>&1 || true
    echo "Finish installing the Command Line Tools in the dialog; this script will wait (Ctrl-C to stop)."
    until xcode-select -p > /dev/null 2>&1; do sleep 5; done
  fi
  git --version > /dev/null 2>&1 || die "git still cannot run after installing the Command Line Tools"
  newly+=("Command Line Tools (git $(version git))")
fi
if [ -n "$syspkg" ]; then
  case "$syspkg" in
    apt-get) root apt-get update -q || die "apt-get update failed; see the messages above"
             root apt-get install -y "${syspkgs[@]}" || die "apt-get could not install ${syspkgs[*]}" ;;
    pacman) root pacman -S --needed --noconfirm "${syspkgs[@]}" || die "pacman could not install ${syspkgs[*]}; a full system upgrade (pacman -Syu) may be needed first" ;;
    *) root "$syspkg" install -y "${syspkgs[@]}" || die "$syspkg could not install ${syspkgs[*]}" ;;
  esac
  for x in "${syspkgs[@]}"; do
    command -v "$x" > /dev/null 2>&1 || die "$x is still missing after $syspkg ran; see the messages above"
  done
  for x in "${syspkgs[@]}"; do if [ "$x" = git ]; then newly+=("git $(version git)"); else newly+=("$x"); fi; done
fi
if [ ${#tools[@]} -gt 0 ]; then
  if [ -z "$brew" ]; then
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    brew=$(find_brew || true)
    [ -n "$brew" ] || die "Homebrew installation failed; see the messages above"
    newly+=("Homebrew $("$brew" --version | awk 'NR == 1 { print $2 }')")
  fi
  eval "$("$brew" shellenv)"
  "$brew" install "${tools[@]}"
  for x in "${tools[@]}"; do newly+=("$x $(version "$x")"); done
fi
skills_ok || "$minion" skills install
"$minion" skills link
if [ -n "$backup" ]; then mv "$link" "$backup"; fi
if [ ! -L "$link" ]; then mkdir -p "$bindir"; ln -s "$minion" "$link"; fi
MINION_HOME=$home "$minion" init > /dev/null
if [ -n "$first" ]; then MINION_HOME=$home "$minion" workstream new "$first" || die "could not create the workstream $first; see the messages above"; fi
echo
summary
