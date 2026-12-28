#!/usr/bin/env bash
# SessionStart hook (AGENTS.md rule 7): session-start.sh <claude|codex> <folder>
# <folder> is where the session runs: a workstream (`minion workstream update` writes the command into its
# .claude/settings.json and .codex/hooks.json) or a core checkout (the core's own .claude/settings.json and
# .codex/hooks.json find it when the session starts, so no path is written down).
# It reads the hook input (JSON with session_id) on stdin and tells the agent where this session's
# corrections.md goes. It creates nothing: the agent makes the folder and file at the first correction.
# It always exits 0, so a session always starts. When it cannot give the path, it says why to the human
# (systemMessage; Claude Code shows it, codex exec does not) and has the agent say it in its first reply.
set -u
PATH=$PATH:/opt/homebrew/bin:/usr/local/bin   # sessions from a desktop app may not have jq on PATH
# skip <reason>: no corrections.md for this session. The reason is a fixed text with no " or \, so no jq is needed.
skip() {
  printf '{"systemMessage":"MinionAIOS cannot give this session a corrections.md, the file where the agent records your corrections (core rule 7), so they will not be recorded: %s","hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"MinionAIOS: this session has no corrections.md (%s). In your first reply, tell the user that corrections in this session will not be recorded, and why."}}\n' "$1" "$1"
  exit 0
}
harness=${1:-} dir=${2:-}
case "$harness" in claude | codex) ;; *) skip "the hook was not told whether this is Claude Code or Codex. Run minion workstream update" ;; esac
[ -d "$dir" ] || skip "the hook was given a folder that does not exist. Run minion workstream update"
command -v jq > /dev/null 2>&1 || skip "jq is not installed. MinionAIOS uses jq to read this session's id from the hook input and to write the path it gives the agent. Install it with: brew install jq"
core=$(cd "$(dirname "$0")/.." && pwd -P) || skip "the hook cannot find the MinionAIOS core folder"
[ -f "$core/templates/corrections.md" ] || skip "templates/corrections.md, which every corrections.md starts from, is missing from the MinionAIOS core. Update MinionAIOS"
id=$(jq -r '.session_id // empty' 2> /dev/null) || skip "the hook input is not JSON, so the hook cannot read the session id"
case "$id" in
  '') skip "the hook input has no session_id, which names this session's folder" ;;
  *[!A-Za-z0-9_-]*) skip "the session id has characters other than letters, digits, - and _, so it cannot safely name a folder" ;;
esac
[ "${#id}" -le 128 ] || skip "the session id is longer than 128 characters, too long to name a folder"
f=''
for d in "$dir"/sessions/*-"$harness-$id"; do # a resumed session keeps the folder it started with
  if [ -d "$d" ]; then f=$d; break; fi
done
[ -n "$f" ] || f="$dir/sessions/$(date +%Y-%m-%d)-$harness-$id"
out=$(jq -n --arg f "$f/corrections.md" --arg t "$core/templates/corrections.md" '{hookSpecificOutput: {
  hookEventName: "SessionStart",
  additionalContext: ("MinionAIOS: when the user corrects you in this session, record the correction in " + $f
    + " as core rule 7 says. Create the folder and the file at the first correction, starting from the template "
    + $t + ". When an entry will happen again, offer the user the promote-correction skill to fix it in their workstream.")}}') || skip "jq could not write the hook output"
printf '%s\n' "$out"
