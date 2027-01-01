#!/usr/bin/env bash
# Installs MinionAIOS for real, as a new human would, and times it: clone the repo to ~/MinionAIOS, run install.sh,
# then check that Claude Code and Codex load the core rules in the "personal" workstream it creates.
# Run: bash tests/test_fresh_install.sh   (on a disposable Mac: it uses the network, Homebrew and the real HOME tools)
# GitHub's macOS image comes with Homebrew and the Command Line Tools, so the time of those two steps is not measured
# there. Claude Code and Codex are the human's own installs, so the test expects both on PATH and does not time them.
# MINION_FRESH_LIMIT sets the limit in seconds (default 600, the 10 minutes in docs/north-star.md).
set -u
src="$(cd "$(dirname "$0")/.." && pwd)"
limit=${MINION_FRESH_LIMIT:-600}
# Stop if mktemp fails: an empty $work would make cleanup target the current directory.
work=$(mktemp -d "${TMPDIR:-/tmp}/fresh-install.XXXXXX") && [ -n "$work" ] && work=$(cd "$work" && pwd -P) || { echo "cannot create a temporary directory"; exit 1; }
trap 'rm -rf "$work"' EXIT
fails=0
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
ok() { echo "ok    $1"; }
for t in claude codex jq; do command -v "$t" > /dev/null 2>&1 || { echo "FAIL $t is not installed"; exit 1; }; done
claude=$(command -v claude); codex=$(command -v codex)

# A new human: an empty HOME, and a PATH without ~/.local/bin or anything installed for the other CI jobs.
home="$work/home"; mkdir -p "$home"
export HOME="$home"
unset MINION_HOME MINION_BIN CLAUDE_CONFIG_DIR CODEX_HOME MINION_WORKSTREAM
git clone -q "$src" "$home/MinionAIOS" || { echo "FAIL git clone"; exit 1; }
core=$(cd "$home/MinionAIOS" && pwd -P)

start=$(date +%s)
bash "$core/install.sh" --yes < /dev/null > "$work/install.log" 2>&1; rc=$?
took=$(( $(date +%s) - start ))
cat "$work/install.log"
echo "install took ${took}s (limit ${limit}s; Homebrew and the Command Line Tools came with the image and are not included)"
[ "$rc" = 0 ] || fail "install.sh exited with $rc"
[ "$took" -le "$limit" ] || fail "install.sh took ${took}s, over the ${limit}s limit"

ws="$home/.minion/workstreams/personal"
[ "$(readlink "$home/.local/bin/minion")" = "$core/bin/minion" ] && ok "minion links to the core" || fail "no minion link in ~/.local/bin"
[ -f "$ws/AGENTS.md" ] && ok "the personal workstream exists" || fail "no personal workstream"
n=$(find "$core/skills/third-party" -name SKILL.md 2> /dev/null | wc -l | tr -d ' ')
[ "$n" -gt 0 ] && ok "$n third-party skills installed" || fail "no third-party skills installed"
# The tools install.sh added come from Homebrew, which a new shell finds through `brew shellenv`.
brew=$(command -v brew || echo /opt/homebrew/bin/brew); eval "$("$brew" shellenv)"
for t in gitleaks shellcheck; do command -v "$t" > /dev/null 2>&1 && ok "$t is installed" || fail "$t is missing after install.sh"; done

# Claude Code and Codex in the workstream, with no login, as in tests/test_rules_load.sh: Claude Code reports the rule
# files it loads to an InstructionsLoaded hook and a UserPromptSubmit hook stops the prompt; `codex debug prompt-input`
# prints what Codex would send. The one-time approval of the core import is seeded the way Claude Code records it.
run() {
  env -i PATH="$PATH" HOME="$home" TMPDIR="$work" CLAUDE_CONFIG_DIR="$home/.claude" CODEX_HOME="$home/.codex" \
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 ANTHROPIC_API_KEY=sk-ant-test ANTHROPIC_BASE_URL=http://127.0.0.1:9 "$@" < /dev/null
}
mkdir -p "$home/.claude" "$home/.codex"
jq -n --arg log "$work/loaded" '{hooks: {
  InstructionsLoaded: [{hooks: [{type: "command", command: ("jq -r .file_path >> \u0027" + $log + "\u0027")}]}],
  UserPromptSubmit: [{hooks: [{type: "command", command: "echo stopped by test_fresh_install >&2; exit 2"}]}]}}' > "$work/claude-hooks.json"
jq -n --arg a "$ws" --arg b "$(cd "$ws" && pwd -P)" \
  'reduce ($a, $b) as $p ({}; .projects[$p] = {hasClaudeMdExternalIncludesApproved: true, hasClaudeMdExternalIncludesWarningShown: true})' \
  > "$home/.claude/.claude.json"
: > "$work/loaded"
(cd "$ws" && run "$claude" -p --settings "$work/claude-hooks.json" hi) > "$work/claude.out" 2>&1
loaded=no
while IFS= read -r f; do
  [ -f "$f" ] && [ "$(cd "$(dirname "$f")" && pwd -P)/$(basename "$f")" = "$core/AGENTS.md" ] && loaded=yes
done < "$work/loaded"
[ "$loaded" = yes ] && ok "claude loads the core rules in the personal workstream" || fail "claude did not load the core rules: $(tail -n 3 "$work/claude.out" | tr '\n' ' ')"
first=$(head -n 3 "$core/AGENTS.md" | tail -n 1)   # the core's first rule line, which every session gets
if (cd "$ws" && run "$codex" debug prompt-input hi) > "$work/codex.out" 2>&1 && grep -qF -- "$first" "$work/codex.out"; then
  ok "codex reads the core rules in the personal workstream"
else
  fail "codex did not read the core rules: $(tail -n 3 "$work/codex.out" | tr '\n' ' ')"
fi

[ "$fails" -eq 0 ] && echo "ok" || { echo "failed tests: $fails"; exit 1; }
