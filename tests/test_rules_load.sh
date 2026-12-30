#!/usr/bin/env bash
# Checks that Claude Code and Codex load the core rules in a workstream, in a git folder and in a plain one.
# Run: bash tests/test_rules_load.sh
# It runs the installed claude and codex without a model call or a login: Claude Code reports the rule files it
# loads to an InstructionsLoaded hook, and a UserPromptSubmit hook stops the prompt; `codex debug prompt-input`
# prints what Codex would send, and `codex mcp list` shows the MCP servers it would start. A temporary HOME,
# CLAUDE_CONFIG_DIR and CODEX_HOME keep the human's own login, settings and trust list out of it.
# Each case checks the state decision.md describes (2026-12-20), before and after the one-time approval:
#   Claude Code loads the core imported from outside the folder only after the human approves it once.
#   Codex reads AGENTS.override.md in any folder, but .codex/config.toml (settings, MCP servers) only once trusted.
# The approval and the trust are seeded the way the tools record them, so a release that renames either fails here.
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
cp -R "$src/hooks" "$src/templates" "$src/.claude" "$src/.codex" "$core/"
# The corrections hook (rule 7) logs what it gives the agent, so the checks below see that Claude Code ran it.
mv "$core/hooks/session-start.sh" "$core/hooks/session-start.real"
printf '#!/bin/sh\n"$(dirname "$0")/session-start.real" "$@" | tee -a %s\n' "'$work/hook.log'" > "$core/hooks/session-start.sh"
chmod +x "$core/hooks/session-start.sh"
canary="rules-load-canary-$$"
printf '\n%s\n' "$canary" >> "$core/AGENTS.md"
core_rules="$core/AGENTS.md"

# Run the agents as a new user with no login: nothing from the human's environment, only PATH and the temporary homes.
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
# got_hook <dir>: yes if the corrections hook gave the last session a corrections.md under <dir>/sessions/.
got_hook() { if grep -qF "record the correction in $1/sessions/" "$work/hook.log"; then echo yes; else echo no; fi; }
# codex_hook <dir>: yes if Codex started in <dir> gets this session's corrections.md from the hook. It runs the hook
# without the one-time /hooks trust (--dangerously-bypass-hook-trust: this test vets the hook), points the model at
# nowhere, and stops Codex once the hook has run or after 30 seconds.
codex_hook() {
  local pid i=0
  : > "$work/hook.log"
  (cd "$1" && exec env -i PATH="$PATH" HOME="$home" TMPDIR="$work" CODEX_HOME="$home/.codex" "$codex" exec \
    --dangerously-bypass-hook-trust --skip-git-repo-check -c model_provider=minion_test \
    -c 'model_providers.minion_test={name="minion_test",base_url="http://127.0.0.1:9/v1",wire_api="responses"}' hi) \
    < /dev/null > "$work/codex.out" 2>&1 & pid=$!
  while [ "$i" -lt 30 ] && ! grep -q . "$work/hook.log"; do sleep 1; i=$((i + 1)); done
  sleep 1; kill "$pid" 2> /dev/null; wait "$pid" 2> /dev/null
  got_hook "$1"
}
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
    : > "$work/hook.log"
    expect "claude, $kind, approved: loads the core rules" yes "$(claude_loads_core "$d")"
    expect "claude, $kind: gets this session's corrections.md from the hook" yes "$(got_hook "$d")"
  fi
  if [ -n "$codex" ]; then
    expect "codex, $kind, not trusted: reads the core rules" yes "$(codex_reads "$d" "$canary")"
    expect "codex, $kind, not trusted: ignores .codex/config.toml" no "$(codex_reads "$d" "$canary-config")"
    expect "codex, $kind, not trusted: starts no workstream MCP server" no "$(codex_spy "$d")"
    codex_trust "$(cd "$d" && pwd -P)"
    expect "codex, $kind, trusted: reads .codex/config.toml" yes "$(codex_reads "$d" "$canary-config")"
    expect "codex, $kind, trusted: has the workstream MCP server" yes "$(codex_spy "$d")"
    expect "codex, $kind, trusted: gets this session's corrections.md from the hook" yes "$(codex_hook "$d")"
  fi
done
# A session in the core itself: the core's own .claude/settings.json and .codex/hooks.json run the hook. (Codex runs hooks only
# after the user trusts them with /hooks; codex_hook skips that step.)
if [ -n "$claude" ]; then
  : > "$work/hook.log"; claude_loads_core "$core" > /dev/null
  expect "claude, core: gets this session's corrections.md from the hook" yes "$(got_hook "$core")"
fi
if [ -n "$codex" ]; then
  codex_trust "$core"
  expect "codex, core: gets this session's corrections.md from the hook" yes "$(codex_hook "$core")"
fi

# A project repo inside a workstream, where the human usually works. decision.md (2026-12-20) gives no guarantee
# that such a session loads all of the workstream's configuration, so these checks measure and print what each
# tool loads: rules, skills, settings and the corrections hook, and MCP servers. "Not loaded" is a finding, not a
# failure; only a probe that cannot run fails. The project gets its own one-time approval and trust, as the human
# would give when first starting each tool there.
ws="$MINION_HOME/workstreams/plain"; proj="$ws/project"
mkdir -p "$proj" "$ws/skills/rules-load-spy-skill" && git -C "$proj" init -q || fail "create a project repo in the workstream"
printf -- '---\nname: rules-load-spy-skill\ndescription: Probe skill for test_rules_load.sh.\n---\nNothing to do.\n' > "$ws/skills/rules-load-spy-skill/SKILL.md"
"$core/bin/minion" workstream update > /dev/null 2>&1 || fail "minion workstream update (project repo)"
# measure <label> <yes|no|anything else = the probe failed>
measure() { case "$2" in yes) echo "info  $1: loaded" ;; no) echo "info  $1: not loaded" ;; *) fail "$1: $2" ;; esac; }
# has <file> <text>: yes or no.
has() { if grep -qF -- "$2" "$1"; then echo yes; else echo no; fi; }
if [ -n "$claude" ]; then
  claude_approve "$proj"
  : > "$work/loaded"; : > "$work/hook.log"
  (cd "$proj" && limited 60 run "$claude" -p --output-format stream-json --verbose --settings "$work/claude-hooks.json" hi) > "$work/claude.out" 2>&1
  # The stream's first line is the init event, written before any model call: it lists skills and MCP servers.
  grep '^{' "$work/claude.out" | jq -c 'select(.type == "system" and .subtype == "init")' 2> /dev/null | head -n 1 > "$work/init.json"
  if [ -s "$work/init.json" ]; then
    rules=no
    while IFS= read -r f; do
      [ -f "$f" ] && [ "$(cd "$(dirname "$f")" && pwd -P)/$(basename "$f")" = "$core_rules" ] && rules=yes
    done < "$work/loaded"
    skills=$(jq -r 'if any(.skills[]?; . == "rules-load-spy-skill") then "yes" else "no" end' "$work/init.json")
    mcp=$(jq -r 'if any(.mcp_servers[]?; .name == "rules-load-spy") then "yes" else "no" end' "$work/init.json")
    hook=$(has "$work/hook.log" "record the correction in")
  else
    rules="claude did not start: $(tail -n 3 "$work/claude.out" | tr '\n' ' ')"; skills=$rules; mcp=$rules; hook=$rules
  fi
  measure "claude, project repo in a workstream: core rules" "$rules"
  measure "claude, project repo in a workstream: workstream skills" "$skills"
  measure "claude, project repo in a workstream: workstream settings (corrections hook)" "$hook"
  measure "claude, project repo in a workstream: workstream MCP servers" "$mcp"
fi
if [ -n "$codex" ]; then
  codex_trust "$(cd "$proj" && pwd -P)"
  measure "codex, project repo in a workstream: core rules" "$(codex_reads "$proj" "$canary")"
  measure "codex, project repo in a workstream: workstream skills" "$(codex_reads "$proj" rules-load-spy-skill)"
  config=$(codex_reads "$proj" "$canary-config"); codex_hook "$proj" > /dev/null; hook=$(has "$work/hook.log" "record the correction in")
  case "$config/$hook" in
    yes/yes) settings=yes ;; no/no) settings=no ;;
    yes/no | no/yes) settings=no; echo "info  codex, project repo in a workstream: .codex/config.toml $config, corrections hook $hook" ;;
    *) settings=$config ;;
  esac
  measure "codex, project repo in a workstream: workstream settings (.codex/config.toml and corrections hook)" "$settings"
  measure "codex, project repo in a workstream: workstream MCP servers" "$(codex_spy "$proj")"
fi
[ -z "$claude" ] || echo "      claude $(run "$claude" --version 2> /dev/null)"
[ -z "$codex" ] || echo "      $(run "$codex" --version 2> /dev/null)"
[ "$fails" -eq 0 ] && echo "ok" || { echo "failed tests: $fails"; exit 1; }
