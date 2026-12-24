#!/usr/bin/env bash
# Checks that Claude Code and Codex load the core rules in a workstream, in a git folder and in a plain one.
# Run: bash tests/test_rules_load.sh
# It runs the installed claude and codex without a model call or a login: Claude Code reports the rule files it
# loads to an InstructionsLoaded hook, and a UserPromptSubmit hook stops the prompt; `codex debug prompt-input`
# prints what Codex would send, and `codex mcp list` shows the MCP servers it would start. A temporary HOME,
# CLAUDE_CONFIG_DIR and CODEX_HOME keep your own login, settings and trust list out of it.
# Each case checks the state decision.md describes (2026-12-20), before and after the one-time approval:
#   Claude Code loads the core imported from outside the folder only after you approve it once.
#   Codex reads AGENTS.override.md in any folder, but .codex/config.toml (settings, MCP servers) only once trusted.
# The approval and the trust are seeded the way the tools record them. Whether the Claude Code dialog still asks,
# and whether Codex asks to trust a folder that is not a git repo, needs a person: start each once in a new workstream.
# A missing claude or codex is skipped; set MINION_TEST_REQUIRE_AGENTS=1 to fail instead (CI does).
set -u
src="$(cd "$(dirname "$0")/.." && pwd)"
# Stop if mktemp fails: an empty $work would make cleanup target the current directory.
work=$(mktemp -d "${TMPDIR:-/tmp}/rules-load-test.XXXXXX") && [ -n "$work" ] && work=$(cd "$work" && pwd -P) || { echo "cannot create a temporary directory"; exit 1; }
trap 'rm -rf "$work"' EXIT
fails=0
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
ok() { echo "ok    $1"; }
# expect <label> <want: yes|no> <got: yes|no>
expect() { if [ "$2" = "$3" ]; then ok "$1"; else fail "$1: expected $2, got $3"; fi; }

claude=$(command -v claude || true); codex=$(command -v codex || true)
for t in claude codex; do
  if ! command -v "$t" > /dev/null 2>&1; then
    if [ "${MINION_TEST_REQUIRE_AGENTS:-}" = 1 ]; then fail "$t is not installed"; else echo "skip  $t is not installed"; fi
  fi
done
command -v jq > /dev/null 2>&1 || { echo "FAIL jq is not installed"; exit 1; }

# A core at ~/MinionAIOS, as install.sh puts it, so the workstream imports @~/MinionAIOS/AGENTS.md.
home="$work/home"; core="$home/MinionAIOS"; mkdir -p "$core/bin" "$core/lib"
cp "$src/bin/minion" "$core/bin/"; cp "$src/lib/workstream.sh" "$core/lib/"; cp "$src/AGENTS.md" "$src/CLAUDE.md" "$core/"
canary="rules-load-canary-$$"
printf '\n%s\n' "$canary" >> "$core/AGENTS.md"
core_rules="$core/AGENTS.md"

# Run the agents as a new user with no login: nothing from your environment, only PATH and the temporary homes.
run() {
  env -i PATH="$PATH" HOME="$home" TMPDIR="$work" CLAUDE_CONFIG_DIR="$home/.claude" CODEX_HOME="$home/.codex" \
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 ANTHROPIC_API_KEY=sk-ant-test ANTHROPIC_BASE_URL=http://127.0.0.1:9 "$@" < /dev/null
}
# limited <seconds> <command...>: stop a hung agent (macOS has no timeout command).
limited() {
  local s=$1 pid w rc; shift
  "$@" & pid=$!
  ( sleep "$s"; kill "$pid" ) > /dev/null 2>&1 & w=$!
  wait "$pid"; rc=$?
  kill "$w" 2> /dev/null; wait "$w" 2> /dev/null
  return "$rc"
}

export HOME="$home" MINION_HOME="$home/.minion"
unset CLAUDE_CONFIG_DIR CODEX_HOME MINION_WORKSTREAM
mkdir -p "$home/.claude" "$home/.codex"
"$core/bin/minion" workstream new plain > /dev/null 2>&1 || fail "minion workstream new plain"
"$core/bin/minion" workstream new repo --git > /dev/null 2>&1 || fail "minion workstream new repo --git"
for ws in plain repo; do
  d="$MINION_HOME/workstreams/$ws"
  printf 'developer_instructions = "%s-config"\n' "$canary" > "$d/codex-config.toml"
  printf '{"mcpServers": {"rules-load-spy": {"command": "true"}}}\n' > "$d/mcp.json"
done
"$core/bin/minion" workstream update > /dev/null 2>&1 || fail "minion workstream update"

# Claude Code: the hooks write each loaded rule file to $work/loaded and stop before any model call.
jq -n --arg log "$work/loaded" '{hooks: {
  InstructionsLoaded: [{hooks: [{type: "command", command: ("jq -r .file_path >> \u0027" + $log + "\u0027")}]}],
  UserPromptSubmit: [{hooks: [{type: "command", command: "echo stopped by test_rules_load >&2; exit 2"}]}]}}' > "$work/claude-hooks.json"
# claude_loads_core <dir>: yes if Claude Code started in <dir> loads the core AGENTS.md.
claude_loads_core() {
  : > "$work/loaded"
  (cd "$1" && limited 60 run "$claude" -p --settings "$work/claude-hooks.json" hi) > "$work/claude.out" 2>&1
  # The workstream CLAUDE.md always loads; no file at all means claude did not start.
  if ! grep -q . "$work/loaded"; then echo "no rules at all: $(tail -n 3 "$work/claude.out" | tr '\n' ' ')"; return; fi
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    if [ "$(cd "$(dirname "$f")" && pwd -P)/$(basename "$f")" = "$core_rules" ]; then echo yes; return; fi
  done < "$work/loaded"
  echo no
}
# claude_approve <dir>: record the one-time approval of imports from outside <dir>, as the dialog does.
claude_approve() {
  local cfg="$home/.claude/.claude.json"
  [ -f "$cfg" ] || echo '{}' > "$cfg"
  jq --arg a "$1" --arg b "$(cd "$1" && pwd -P)" '
    reduce ($a, $b) as $p (.; .projects[$p] = ((.projects[$p] // {}) + {hasClaudeMdExternalIncludesApproved: true, hasClaudeMdExternalIncludesWarningShown: true}))' \
    "$cfg" > "$work/cfg" && cat "$work/cfg" > "$cfg"
}

# Codex: what it would send, and the MCP servers it would start.
# codex_has <dir> <text> <codex args...>: yes if the output of codex in <dir> contains <text>.
codex_has() {
  local d=$1 text=$2; shift 2
  if ! (cd "$d" && limited 60 run "$codex" "$@") > "$work/codex.out" 2>&1; then
    echo "an error: $(tail -n 3 "$work/codex.out" | tr '\n' ' ')"
  elif grep -qF -- "$text" "$work/codex.out"; then echo yes
  else echo no; fi
}
codex_reads() { codex_has "$1" "$2" debug prompt-input hi; }
codex_spy() { codex_has "$1" rules-load-spy mcp list; }
codex_trust() { printf '\n[projects."%s"]\ntrust_level = "trusted"\n' "$1" >> "$home/.codex/config.toml"; }

for ws in plain repo; do
  d="$MINION_HOME/workstreams/$ws"
  case "$ws" in plain) kind="not a git repo" ;; *) kind="git repo" ;; esac
  if [ -n "$claude" ]; then
    expect "claude, $kind, not approved: skips the core rules" no "$(claude_loads_core "$d")"
    claude_approve "$d"
    expect "claude, $kind, approved: loads the core rules" yes "$(claude_loads_core "$d")"
  fi
  if [ -n "$codex" ]; then
    expect "codex, $kind, not trusted: reads the core rules" yes "$(codex_reads "$d" "$canary")"
    expect "codex, $kind, not trusted: ignores .codex/config.toml" no "$(codex_reads "$d" "$canary-config")"
    expect "codex, $kind, not trusted: starts no workstream MCP server" no "$(codex_spy "$d")"
    codex_trust "$(cd "$d" && pwd -P)"
    expect "codex, $kind, trusted: reads .codex/config.toml" yes "$(codex_reads "$d" "$canary-config")"
    expect "codex, $kind, trusted: has the workstream MCP server" yes "$(codex_spy "$d")"
  fi
done

[ -z "$claude" ] || echo "      claude $(run "$claude" --version 2> /dev/null)"
[ -z "$codex" ] || echo "      $(run "$codex" --version 2> /dev/null)"
[ "$fails" -eq 0 ] && echo "ok" || { echo "failed tests: $fails"; exit 1; }
