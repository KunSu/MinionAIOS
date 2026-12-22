#!/usr/bin/env bash
# Test install.sh without network access, real Homebrew or real sudo. Each case uses a PATH
# containing only the required system tools and stubs. The lock points to a local repo.
# Run: bash tests/test_install.sh
set -u
src="$(cd "$(dirname "$0")/.." && pwd)"
# A failed mktemp must stop the test: an empty $work would point the cleanup at the current directory.
work=$(mktemp -d "${TMPDIR:-/tmp}/install-test.XXXXXX") && [ -n "$work" ] && work=$(cd "$work" && pwd -P) || { echo "cannot create a temporary directory"; exit 1; }
trap 'rm -rf "$work"' EXIT
fails=0
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

mkdir -p "$work/src/s"
printf -- '---\nname: s\n---\n' > "$work/src/s/SKILL.md"
git -C "$work/src" init -q && git -C "$work/src" add -A && git -C "$work/src" -c user.name=t -c user.email=t@t commit -qm x
sys_tools="bash sh env git awk sed grep cmp mkdir rmdir ln readlink dirname basename cat wc tr sort uname mktemp rm mv cp chmod find ls head tail touch sleep comm true date id"
[ "$(uname)" = Darwin ] && sys_tools="$sys_tools xcode-select"

# fresh <name>: create a repo copy, home and PATH for one case; set $case, $path and $log.
fresh() {
  case="$work/$1"; mkdir -p "$case/core/bin" "$case/core/skills" "$case/path"
  cp "$src/install.sh" "$case/core/" && cp "$src/bin/minion" "$case/core/bin/" && cp -R "$src/lib" "$case/core/"
  printf '%s  %s  s\n' "$work/src" "$(git -C "$work/src" rev-parse HEAD)" > "$case/core/skills/third-party.lock"
  for t in $sys_tools; do ln -s "$(type -P "$t")" "$case/path/$t"; done   # type -P finds the executable file rather than a builtin
  path="$case/path"; log="$case/log"; : > "$log"
}
# rm first: a tool in $path is a symlink to the real one, and writing through it would change the system.
stub() { rm -f "$path/$1"; printf '#!/bin/sh\n%s\n' "$2" > "$path/$1"; chmod +x "$path/$1"; }
tools() { stub jq 'echo jq-1.7.1'; stub gitleaks 'echo 8.28.0'; stub shellcheck 'echo version: 0.11.0'; }
run() { PATH="$path" MINION_HOME="$case/home" MINION_BIN="$case/bin" MINION_BREW_PATHS='' bash "$case/core/install.sh" "$@" 2>&1; }

# 1. All tools present: check the plan, --yes, repeated runs and refusal to proceed without a terminal.
fresh present; tools
plan=$(run --dry-run)
case "$plan" in *"default skills:"*"minion: a link to bin/minion"*"workstreams/: stores your private workstreams"*) ;; *) fail "present-plan: $plan" ;; esac
case "$plan" in *"jq:"*|*"your password"*) fail "present-plan-extra: $plan" ;; esac
[ ! -e "$case/bin" ] && [ ! -e "$case/home" ] && [ ! -e "$case/core/skills/third-party" ] || fail "dry-run made changes"
out=$(run --yes) || fail "present exited with a nonzero status: $out"
case "$out" in *"MinionAIOS is installed."*"already installed:"*"jq 1.7.1, gitleaks 8.28.0, shellcheck 0.11.0"*) ;; *) fail "present-summary: $out" ;; esac
case "$out" in *"skills:            1 in "*) ;; *) fail "present-skills: $out" ;; esac
case "$out" in *"next: add "*"to PATH"*) ;; *) fail "present-path-hint: $out" ;; esac
case "$out" in *"next: start a session: cd "*"workstreams/personal && claude"*) ;; *) fail "present-workstream-hint: $out" ;; esac
[ -f "$case/home/workstreams/personal/AGENTS.md" ] || fail "present-first-workstream"
[ "$(readlink "$case/bin/minion")" = "$case/core/bin/minion" ] && [ -d "$case/home/workstreams" ] && [ -f "$case/core/skills/third-party/s/SKILL.md" ] || fail "present-installed"
[ "$(readlink "$case/core/.claude/skills/s")" = "$case/core/skills/third-party/s" ] && [ "$(readlink "$case/core/.agents/skills/s")" = "$case/core/skills/third-party/s" ] || fail "present-core-links"
rm -rf "$case/core/.claude/skills"
out=$(run --dry-run); case "$out" in "Everything is already installed."*) ;; *) fail "rerun-dry-run: $out" ;; esac
[ ! -e "$case/core/.claude/skills" ] || fail "rerun-dry-run: made links"
out=$(run --yes); case "$out" in "Everything is already installed."*) ;; *) fail "rerun: $out" ;; esac
[ "$(readlink "$case/core/.claude/skills/s")" = "$case/core/skills/third-party/s" ] || fail "rerun-core-links: $out"
mkdir -p "$case/home/workstreams/w" && echo x > "$case/home/workstreams/w/AGENTS.md"
out=$(run --yes); case "$out" in *"next: update your workstreams: minion workstream update"*) ;; *) fail "sync-hint: $out" ;; esac
case "$out" in *"create your first workstream"*) fail "sync-hint: still suggests a first workstream" ;; esac
rm -rf "$case/home/workstreams/w"
rm -rf "$case/core/skills/third-party/s"
out=$(run --yes); [ -f "$case/core/skills/third-party/s/SKILL.md" ] || fail "missing-skill-not-restored: $out"
rm "$case/bin/minion" && echo other > "$case/bin/minion"
plan=$(run --dry-run)
case "$plan" in *"minion: replace it with a link to bin/minion; keep the current one (a file) as "*"minion.backup-"*) ;; *) fail "foreign-plan: $plan" ;; esac
[ "$(cat "$case/bin/minion")" = other ] || fail "foreign-dry-run: changed"
out=$(run --yes) || fail "foreign exited with a nonzero status: $out"
[ "$(readlink "$case/bin/minion")" = "$case/core/bin/minion" ] || fail "foreign-replaced"
[ "$(cat "$case/bin"/minion.backup-*)" = other ] || fail "foreign-kept"
case "$out" in *"replaced:          saved the old minion as "*) ;; *) fail "foreign-summary: $out" ;; esac
rm "$case/bin/minion" "$case/bin"/minion.backup-*
# A foreign symlink (as on a machine with another minion) is replaced too, and an existing backup
# name is never overwritten.
ln -s /some/other/minion "$case/bin/minion"
plan=$(run --dry-run)
case "$plan" in *"keep the current one (a link to /some/other/minion) as "*) ;; *) fail "foreign-link-plan: $plan" ;; esac
rm "$path/date"; stub date 'echo 20260101-000000'   # a fixed clock, so the name collides
echo older > "$case/bin/minion.backup-20260101-000000"
run --yes > /dev/null || fail "foreign-link exited non-zero"
[ "$(cat "$case/bin/minion.backup-20260101-000000")" = older ] || fail "foreign-link: older backup overwritten"
[ "$(readlink "$case/bin/minion.backup-20260101-000000-2")" = /some/other/minion ] || fail "foreign-link: not kept as -2"
find "$case/bin" -type l -lname /some/other/minion | grep -q . || fail "foreign-link: old link not kept"
[ "$(readlink "$case/bin/minion")" = "$case/core/bin/minion" ] || fail "foreign-link: not replaced"
rm -f "$case/bin/minion" "$case/bin"/minion.backup-*
run < /dev/null > /dev/null && fail "no-tty: accepted"
[ ! -e "$case/bin/minion" ] || fail "no-tty: made changes"
# Accessing the same repo through a symlinked directory still recognizes its existing minion link.
ln -s "$case/core" "$case/core-link"
PATH="$path" MINION_HOME="$case/home" MINION_BIN="$case/bin" MINION_BREW_PATHS='' bash "$case/core/install.sh" --yes > /dev/null 2>&1
out=$(PATH="$path" MINION_HOME="$case/home" MINION_BIN="$case/bin" MINION_BREW_PATHS='' bash "$case/core-link/install.sh" --yes 2>&1) || fail "symlinked-repo: $out"
case "$out" in "Everything is already installed."*) ;; *) fail "symlinked-repo: not recognized as installed: $out" ;; esac
find "$case/bin" -name '*backup*' | grep -q . && fail "symlinked-repo: made a backup"

# 2. Tools missing, Homebrew present: run brew install once without asking for a password.
fresh brew; stub jq 'echo jq-1.7.1'
stub brew "case \"\$1\" in shellenv) ;; install) shift; echo \"brew install \$*\" >> '$log'; for t in \"\$@\"; do printf '#!/bin/sh\necho version: 1.0\n' > '$path'/\$t; chmod +x '$path'/\$t; done ;; esac"
plan=$(run --dry-run)
case "$plan" in *"gitleaks: finds passwords and keys in files"*"shellcheck: finds bugs in the repo's shell scripts"*) ;; *) fail "brew-plan: $plan" ;; esac
case "$plan" in *Homebrew*|*"your password"*) fail "brew-plan-extra: $plan" ;; esac
out=$(run --yes) || fail "brew exited with a nonzero status: $out"
[ "$(cat "$log")" = "brew install gitleaks shellcheck" ] || fail "brew-install: $(cat "$log")"
case "$out" in *"installed now:     gitleaks version: 1.0, shellcheck 1.0"*) ;; *) fail "brew-summary: $out" ;; esac

# 3. No Homebrew: run sudo -v once, install Homebrew and tools, and print a PATH hint for brew.
fresh nobrew; stub jq 'echo jq-1.7.1'; stub gitleaks 'echo 8.28.0'; stub id 'echo 1000'
stub sudo "echo \"sudo \$*\" >> '$log'; case \"\$1\" in -v) exit 0 ;; -n) shift ;; esac; exec \"\$@\""
mkdir -p "$case/brewbin"
cat > "$case/brewstub" <<EOF
#!/bin/sh
case "\$1" in
  --version) echo "Homebrew 4.5.0" ;;
  shellenv) ;;
  install) echo "brew \$*" >> '$log'; printf '#!/bin/sh\necho version: 0.11.0\n' > '$path/shellcheck'; chmod +x '$path/shellcheck' ;;
esac
EOF
stub curl "echo \"curl \$*\" >> '$log'; echo \"cp '$case/brewstub' '$case/brewbin/brew'; chmod +x '$case/brewbin/brew'\""
runb() { PATH="$path" MINION_HOME="$case/home" MINION_BIN="$case/bin" MINION_BREW_PATHS="$case/brewbin/brew" bash "$case/core/install.sh" "$@" 2>&1; }
plan=$(runb --dry-run)
case "$plan" in *"1. Homebrew: the package manager that installs shellcheck"*"2. shellcheck:"*"Installation needs your password once (sudo)."*) ;; *) fail "nobrew-plan: $plan" ;; esac
out=$(runb --yes) || fail "nobrew exited with a nonzero status: $out"
[ "$(grep -c '^sudo -v$' "$log")" = 1 ] || fail "nobrew-one-password: $(cat "$log")"
grep -q '^curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh$' "$log" || fail "nobrew-installer: $(cat "$log")"
grep -q '^brew install shellcheck$' "$log" || fail "nobrew-brew-install: $(cat "$log")"
case "$out" in *"already installed: git "*", jq 1.7.1, gitleaks 8.28.0"*"installed now:     Homebrew 4.5.0, shellcheck 0.11.0"*) ;; *) fail "nobrew-summary: $out" ;; esac
case "$out" in *"next: add Homebrew and its tools to PATH"*"brewbin/brew shellenv"*) ;; *) fail "nobrew-brew-hint: $out" ;; esac
grep -q '^sudo -n true$' "$log" || fail "nobrew-keepalive: $(cat "$log")"

# 3b. Linux without git and without Homebrew: git comes from the system package manager, in the same plan.
fresh nogit; tools
rm "$path/git" "$path/uname"
stub uname 'echo Linux'
stub apt-get "echo \"apt-get \$*\" >> '$log'; case \"\$1\" in install) ln -s $(type -P git) '$path/git' ;; esac"
stub id 'echo 1000'   # not root, so sudo is used
stub sudo "echo \"sudo \$*\" >> '$log'; case \"\$1\" in -v) exit 0 ;; -n) shift ;; esac; exec \"\$@\""
plan=$(run --dry-run)
case "$plan" in *"1. git: needed before anything else; installed with apt-get"*"Installation needs your password once (sudo)."*) ;; *) fail "nogit-plan: $plan" ;; esac
out=$(run --yes) || fail "nogit exited non-zero: $out"
grep -q '^apt-get install -y git$' "$log" || fail "nogit-install: $(cat "$log")"
case "$out" in *"installed now:     git "*) ;; *) fail "nogit-summary: $out" ;; esac
# A failing apt-get update stops the install instead of reporting success.
rm "$path/git"; : > "$log"
stub apt-get "echo \"apt-get \$*\" >> '$log'; case \"\$1\" in update) exit 100 ;; esac"
out=$(run --yes) && fail "nogit-update-fails: accepted: $out"
case "$out" in *"apt-get update failed"*) ;; *) fail "nogit-update-fails: $out" ;; esac
! grep -q '^apt-get install' "$log" || fail "nogit-update-fails: installed anyway"
# apt-get reporting success without git appearing is caught too.
stub apt-get "echo \"apt-get \$*\" >> '$log'"
out=$(run --yes) && fail "nogit-still-missing: accepted"
case "$out" in *"git is still missing after apt-get ran"*) ;; *) fail "nogit-still-missing: $out" ;; esac

# 3c. As root on Linux (a container): no sudo at all, and no password line.
fresh asroot; tools
rm "$path/git" "$path/uname"; stub uname 'echo Linux'; stub id 'echo 0'
stub apt-get "echo \"apt-get \$*\" >> '$log'; case \"\$1\" in install) ln -s $(type -P git) '$path/git' ;; esac"
plan=$(run --dry-run)
case "$plan" in *"your password"*) fail "asroot-plan: $plan" ;; esac
out=$(run --yes) || fail "asroot exited non-zero: $out"
grep -q '^apt-get install -y git$' "$log" || fail "asroot-install: $(cat "$log")"

# 3d. Not root and no sudo: stop before asking, and say what to do.
fresh nosudo; tools
rm "$path/git" "$path/uname"; stub uname 'echo Linux'; stub id 'echo 1000'; stub apt-get 'exit 0'
out=$(run --yes) && fail "nosudo: accepted"
case "$out" in *"install sudo or run bash install.sh as root"*) ;; *) fail "nosudo: $out" ;; esac

# 4. macOS without the Command Line Tools: do not run git or open a dialog before consent.
#    Then install without a dialog and list git as newly installed.
if [ "$(uname)" = Darwin ]; then
  fresh clt; tools; stub id 'echo 1000'
  rm "$path/xcode-select" "$path/git"
  stub git "[ -f '$case/clt' ] || echo \"git \$* before consent\" >> '$log'; exec $(command -v git) \"\$@\""
  stub xcode-select "case \"\$1\" in -p) [ -f '$case/clt' ] ;; *) echo \"xcode-select \$*\" >> '$log' ;; esac"
  stub softwareupdate "case \"\$1\" in -l) echo '* Label: Command Line Tools for Xcode-16.0' ;; -i) [ -f /tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress ] && echo \"softwareupdate \$*\" >> '$log'; touch '$case/clt' ;; esac"
  stub sudo "echo \"sudo \$*\" >> '$log'; case \"\$1\" in -v) exit 0 ;; -n) shift ;; esac; exec \"\$@\""
  plan=$(run --dry-run)
  case "$plan" in *"Apple's Command Line Tools: provide git"*"Installation needs your password once (sudo)."*) ;; *) fail "clt-plan: $plan" ;; esac
  [ ! -s "$log" ] || fail "clt-dry-run-touched: $(cat "$log")"
  out=$(run --yes) || fail "clt exited with a nonzero status: $out"
  ! grep -q 'before consent' "$log" || fail "clt-git-before-install: $(cat "$log")"
  grep -q '^softwareupdate -i Command Line Tools for Xcode-16.0$' "$log" || fail "clt-install: $(cat "$log")"
  [ "$(grep -c '^sudo -v$' "$log")" = 1 ] || fail "clt-one-password"
  grep -q '^xcode-select --switch /Library/Developer/CommandLineTools$' "$log" || fail "clt-switch: $(cat "$log")"
  case "$out" in *"installed now:     Command Line Tools (git "*) ;; *) fail "clt-summary: $out" ;; esac
fi

# 5. When run with a shell other than bash (dash on Linux), print a clear error before any syntax error.
if ! sh -c '[ -n "${BASH_VERSION:-}" ]'; then
  out=$(HOME="$work/h5" MINION_HOME="$work/h5/m" MINION_BIN="$work/h5/b" sh "$src/install.sh" --dry-run 2>&1 < /dev/null)
  case "$out" in *"run with bash"*) ;; *) fail "not-bash: $out" ;; esac
fi

[ "$fails" -eq 0 ] && echo "ok" || { echo "failed tests: $fails"; exit 1; }
