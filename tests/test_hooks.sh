#!/usr/bin/env bash
# Tests for hooks/session-start.sh, the SessionStart hook (AGENTS.md rule 7). Run: bash tests/test_hooks.sh
# The hook runs as: session-start.sh <claude|codex> <folder>, with the hook input JSON on stdin.
set -u
src="$(cd "$(dirname "$0")/.." && pwd -P)"
# Stop if mktemp fails: an empty $work would make cleanup target the current directory.
work=$(mktemp -d "${TMPDIR:-/tmp}/hooks-test.XXXXXX") && [ -n "$work" ] && work=$(cd "$work" && pwd -P) || { echo "cannot create a temporary directory"; exit 1; }
trap 'rm -rf "$work"' EXIT
fails=0
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
hook="$src/hooks/session-start.sh"
[ -x "$hook" ] || fail "hook-executable"   # update writes a command line that runs the file itself
ws="$work/it's a ws"; mkdir -p "$ws/sessions"   # a quote and spaces in the path
ctx() { printf '%s' "$2" | bash "$hook" "$1" "$ws" | jq -r .hookSpecificOutput.additionalContext; }

# It names this session's corrections.md and the template, and creates nothing.
out=$(ctx claude '{"session_id":"abc-123","cwd":"x","source":"startup"}')
case "$out" in
  *"$ws/sessions/"[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]"-claude-abc-123/corrections.md"*"$src/templates/corrections.md"*"promote-correction skill"*) ;;
  *) fail "context: $out" ;;
esac
[ -z "$(ls -A "$ws/sessions")" ] || fail "created-files: $(ls "$ws/sessions")"
case "$(ctx codex '{"session_id":"cx-9"}')" in *"-codex-cx-9/corrections.md"*) ;; *) fail "codex-harness" ;; esac

# A resumed session keeps the folder it started with, even on a later date.
mkdir "$ws/sessions/2020-01-01-claude-abc-123"
case "$(ctx claude '{"session_id":"abc-123"}')" in *"2020-01-01-claude-abc-123/corrections.md"*) ;; *) fail "resume-folder" ;; esac
rmdir "$ws/sessions/2020-01-01-claude-abc-123"

# It works when sessions/ is gone: the agent creates the folder at the first correction.
rmdir "$ws/sessions"
case "$(ctx claude '{"session_id":"s1"}')" in *"$ws/sessions/"*"-claude-s1/corrections.md"*) ;; *) fail "no-sessions-folder" ;; esac
mkdir "$ws/sessions"

# Whenever it cannot give the path, it still exits 0, so the session starts, and says why to the human and the agent.
# skipped <label> <reason text>: stdin is the hook output.
skipped() {
  local o; o=$(cat)
  printf '%s' "$o" | jq -er .systemMessage 2> /dev/null | grep -q "will not be recorded.*$2" \
    && printf '%s' "$o" | jq -r .hookSpecificOutput.additionalContext | grep -q 'In your first reply, tell the user' || fail "$1: $o"
}
long=$(printf '%0300d' 0)
for bad in '{"session_id":"../x"}:characters other than' '{"session_id":"a b"}:characters other than' '{}:no session_id' \
  'not json:not JSON' ':no session_id' "{\"session_id\":\"$long\"}:longer than 128"; do
  printf '%s' "${bad%:*}" | bash "$hook" claude "$ws" | skipped "odd-input (${bad%:*})" "${bad##*:}"
  [ "${PIPESTATUS[1]}" = 0 ] || fail "odd-input-rc (${bad%:*})"
done
for args in "other $ws:not told whether" "claude $work/missing:does not exist" ":not told whether"; do
  # shellcheck disable=SC2086 # split on purpose: each case is a list of arguments
  echo '{"session_id":"x1"}' | bash "$hook" ${args%:*} | skipped "odd-args (${args%:*})" "${args##*:}"
done
[ -z "$(ls -A "$ws/sessions")" ] || fail "odd-created-files: $(ls "$ws/sessions")"
# A core without the template.
mkdir -p "$work/bare/hooks"; cp "$hook" "$work/bare/hooks/"
echo '{"session_id":"x1"}' | bash "$work/bare/hooks/session-start.sh" claude "$ws" | skipped no-template "templates/corrections.md"

# The core's own .claude/settings.json and .codex/hooks.json find the checkout the session runs in, wherever it is.
fc="$work/some where/core"; mkdir -p "$fc/sub"
cp -R "$src/hooks" "$src/templates" "$src/.claude" "$src/.codex" "$fc/"
git -C "$fc" init -q
cc=$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$fc/.claude/settings.json")
out=$(cd "$fc/sub" && echo '{"session_id":"core-1"}' | sh -c "$cc" | jq -r .hookSpecificOutput.additionalContext)
case "$out" in *"$fc/sessions/"*"-claude-core-1/corrections.md"*"$fc/templates/corrections.md"*) ;; *) fail "core-claude: $out" ;; esac
xc=$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$fc/.codex/hooks.json")
out=$(cd "$fc/sub" && echo '{"session_id":"core-2"}' | sh -c "$xc" | jq -r .hookSpecificOutput.additionalContext)
case "$out" in *"$fc/sessions/"*"-codex-core-2/corrections.md"*) ;; *) fail "core-codex: $out" ;; esac

[ "$fails" -eq 0 ] && echo "ok" || { echo "failed tests: $fails"; exit 1; }
