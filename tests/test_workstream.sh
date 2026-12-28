#!/usr/bin/env bash
# Tests for `minion workstream`. Run: bash tests/test_workstream.sh
# Use a repo copy and temporary HOME and MINION_HOME values to avoid reading or changing the real user layer.
set -u
src="$(cd "$(dirname "$0")/.." && pwd)"
# Stop if mktemp fails: an empty $work would make cleanup target the current directory.
work=$(mktemp -d "${TMPDIR:-/tmp}/workstream-test.XXXXXX") && [ -n "$work" ] && work=$(cd "$work" && pwd -P) || { echo "cannot create a temporary directory"; exit 1; }
trap 'rm -rf "$work"' EXIT
fails=0
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
has() { grep -qF -- "$2" "$3" || fail "$1: missing '$2' in $3"; }
skill() { mkdir -p "$1"; printf -- '---\nname: %s\n---\n%s\n' "$(basename "$1")" "$2" > "$1/SKILL.md"; }
mode() { ls -l "$1" | cut -c1-10; }
esc() { printf '%s' "$1" | sed 's/ /\\ /g'; }   # an @import path with spaces written as "\ "

# Set up a core with numbered rules, one core skill, two third-party skills, settings and an MCP server.
core="$work/core"; mkdir -p "$core/bin" "$core/lib" "$core/.claude"
cp "$src/bin/minion" "$core/bin/"; cp "$src/lib/workstream.sh" "$core/lib/"; cp -R "$src/hooks" "$src/templates" "$core/"
printf '# AGENTS.md\n\n## 1. 语言\n- 用中文。\n\n## 2. 怎么问用户问题\n- 一次问完。\n' > "$core/AGENTS.md"
printf '@AGENTS.md\n' > "$core/CLAUDE.md"
skill "$core/skills/own" core; skill "$core/skills/third-party/shared" third-party; skill "$core/skills/third-party/plain" third-party
# The core's settings run the hook for core sessions; workstreams get their own entry instead (see the hook wiring below).
jq -n --slurpfile h "$src/.claude/settings.json" '{permissions: {allow: ["Read"]}, env: {CORE: "1"}, model: "core-model",
  hooks: {SessionStart: ([{hooks: [{type: "command", command: "core-own-hook"}]}] + $h[0].hooks.SessionStart)}}' > "$core/.claude/settings.json"
printf '%s\n' '{"mcpServers":{"core-srv":{"command":"core-mcp","args":["--stdio"]}}}' > "$core/.mcp.json"
unset CLAUDE_CONFIG_DIR CODEX_HOME MINION_WORKSTREAM MINION_PICK_STDIN
export HOME="$work/home" MINION_HOME="$work/home/.minion"
mkdir -p "$HOME/Downloads" "$HOME/elsewhere"
minion="$core/bin/minion"; ws="$MINION_HOME/workstreams"; w="$ws/work"; imp=$(esc "$core/AGENTS.md")
cd "$HOME/elsewhere" || exit 1

# new: create editable files, run update, validate names and initialize git only when requested.
"$minion" workstream new work 2> "$work/new.err" || fail "new exited non-zero: $(cat "$work/new.err")"
for f in AGENTS.md CLAUDE.md claude-settings.json mcp.json codex-config.toml .gitignore AGENTS.override.md .claude/settings.json .mcp.json .codex/config.toml .minion-sync; do
  [ -f "$w/$f" ] || fail "new-file: $f"
done
[ -d "$w/skills" ] && [ -d "$w/sessions" ] || fail "new-dirs"
[ "$(head -1 "$w/AGENTS.md")" = "@$imp" ] || fail "new-import: $(head -1 "$w/AGENTS.md")"
[ "$(cat "$w/CLAUDE.md")" = '@AGENTS.md' ] || fail "new-claude-md"
for g in AGENTS.override.md .claude/ .mcp.json .agents/ .codex/ .minion-sync mcp.json codex-config.toml; do grep -qxF "$g" "$w/.gitignore" || fail "new-gitignore: $g"; done
[ ! -e "$w/.git" ] && [ ! -e "$w/.minion-lock" ] && [ ! -e "$core/.minion-lock" ] || fail "new-no-git-no-lock"
# Settings and MCP servers can hold tokens: readable only by you, both the files you write and the ones update writes.
for f in claude-settings.json mcp.json codex-config.toml .claude/settings.json .mcp.json .codex/config.toml; do
  [ "$(mode "$w/$f")" = -rw------- ] || fail "new-private: $f is $(mode "$w/$f")"
done
has new-hint "start a session: cd ~/.minion/workstreams/work && claude" "$work/new.err"
"$minion" workstream new home --git 2> /dev/null && [ -d "$ws/home/.git" ] || fail "new-git"
for bad in Zed café -x 'a b' 'a/b' core none; do "$minion" workstream new "$bad" 2> /dev/null && fail "new-bad-name: $bad"; [ ! -e "$ws/$bad" ] || fail "new-bad-name-created: $bad"; done
# A name with a second line is refused whole, so it cannot lead out of the workstreams folder.
"$minion" workstream new "$(printf 'ok\n/../../../evil')" 2> /dev/null && fail "new-two-line-name: accepted"
[ ! -e "$HOME/evil" ] && [ -z "$(find "$ws" -mindepth 1 -maxdepth 1 -name 'ok?')" ] || fail "new-two-line-name: created something"
"$minion" workstream new one two 2> /dev/null && fail "new-two-names: accepted"
"$minion" workstream new work 2> "$work/err" && fail "new-existing: accepted"; has new-existing-hint 'run: minion workstream update work' "$work/err"
out=$(printf '\n' | MINION_PICK_STDIN=1 "$minion" workstream new 2>&1) && [ -f "$ws/personal/AGENTS.md" ] || fail "new-default-name: $out"
"$minion" workstream new < /dev/null 2> /dev/null && fail "new-no-name-no-tty: accepted"
"$minion" workstream run work 2> /dev/null; [ $? = 2 ] || fail "run-is-gone"

# A core under $HOME is imported as ~/..., the way the default install at ~/MinionAIOS is.
cp -R "$core" "$HOME/MinionAIOS"
"$HOME/MinionAIOS/bin/minion" workstream new homecore 2> /dev/null || fail "homecore exited non-zero"
[ "$(head -1 "$ws/homecore/AGENTS.md")" = '@~/MinionAIOS/AGENTS.md' ] && grep -qF -- '- 用中文。' "$ws/homecore/AGENTS.override.md" || fail "homecore-import"
rm -rf "$ws/homecore"

# Rules for Codex: imports expanded the way Claude Code reads them.
mkdir -p "$w/rules"
printf 'WS-RULE-FILE\n' > "$w/rules/extra.md"; printf 'INLINE-RULE\n' > "$w/rules/inline.md"; printf 'SPACED-RULE\n' > "$w/rules/a b.md"
printf 'HOP2\n@hop3.md\n' > "$w/rules/hop2.md"; printf 'HOP3\n@hop4.md\n' > "$w/rules/hop3.md"; printf 'HOP4\n@hop5.md\n' > "$w/rules/hop4.md"; printf 'HOP5\n' > "$w/rules/hop5.md"
printf '@%s\n\n# work\n- WS-LINE\n@rules/extra.md\n@rules/extra.md\n- Read @rules/inline.md for conventions.\n- Not this: `@rules/hop5.md`\n@rules/a\\ b.md\n@rules/hop2.md\n```\n@rules/extra.md\n```\n' "$imp" > "$w/AGENTS.md"
"$minion" workstream update work 2> "$work/update.err" || fail "update exited non-zero: $(cat "$work/update.err")"
o="$w/AGENTS.override.md"
has codex-rules-core '- 用中文。' "$o"; has codex-rules-ws '- WS-LINE' "$o"; has codex-rules-inline 'INLINE-RULE' "$o"; has codex-rules-spaces 'SPACED-RULE' "$o"
grep -qxF -- '- Read @rules/inline.md for conventions.' "$o" || fail "codex-rules-inline-line-kept"
[ "$(grep -c WS-RULE-FILE "$o")" = 1 ] || fail "codex-rules-once: $(grep -c WS-RULE-FILE "$o")"
grep -qx '@rules/extra.md' "$o" || fail "codex-rules-fence-kept"
grep -qxF -- '@hop5.md' "$o" && ! grep -qx HOP5 "$o" && grep -qx HOP4 "$o" || fail "codex-rules-four-hops"
head -1 "$o" | grep -q 'Generated by minion workstream update' || fail "codex-rules-header"

# Settings: the workstream's on top of the core's, MINION_WORKSTREAM, approval of every .mcp.json server.
printf '%s\n' '{"permissions":{"allow":["Bash(ls:*)"]},"env":{"A":"1"}}' > "$w/claude-settings.json"
printf '%s\n' '{"mcpServers":{"ws-srv":{"type":"http","url":"https://example.com/mcp","headers":{"X-Key":"v"}},"core-srv":{"command":"ws-core-mcp"},"sse-srv":{"type":"sse","url":"https://example.com/sse"},"argy":{"command":"odd","args":["-a"],"env":{"K":"a\"b","x.y":"1"}},"inl":{"command":"i"},"dot":{"command":"d"},"var":{"command":"v","env":{"TOKEN":"${TOKEN}"}},"nocmd":{"args":["x"]},"sq":{"command":"s"},"sp":{"command":"s"},"qq":{"command":"q"}}}' > "$w/mcp.json"
printf 'model = "gpt"\n\n[mcp_servers.core-srv]\ncommand = "own-codex-def"\n\n[mcp_servers]\ninl = { command = "native" }\n' > "$w/codex-config.toml"
printf 'mcp_servers.dot.command = "native"\n%s\n' "$(cat "$w/codex-config.toml")" > "$w/codex-config.toml.new" && mv "$w/codex-config.toml.new" "$w/codex-config.toml"
printf "\n[mcp_servers.'sq']\ncommand = \"native\"\n[ mcp_servers . sp ]\ncommand = \"native\"\n[\"mcp_servers\".\"qq\"]\ncommand = \"native\"\n" >> "$w/codex-config.toml"
"$minion" workstream update work 2> "$work/update.err" || fail "sync-2 exited non-zero: $(cat "$work/update.err")"
s="$w/.claude/settings.json"
[ "$(jq -r '.permissions.allow | join(",")' "$s")" = 'Bash(ls:*)' ] || fail "settings-array-replaced: $(cat "$s")"
[ "$(jq -r '.env.CORE + .env.A + .env.MINION_WORKSTREAM + .model' "$s")" = '11workcore-model' ] || fail "settings-merge: $(cat "$s")"
[ "$(jq -r '.enabledMcpjsonServers | join(",")' "$s")" = 'argy,core-srv,dot,inl,nocmd,qq,sp,sq,sse-srv,var,ws-srv' ] || fail "settings-mcp-approval: $(cat "$s")"
m="$w/.mcp.json"
[ "$(jq -r '.mcpServers | keys | length' "$m")" = 11 ] && [ "$(jq -r '.mcpServers["core-srv"].command' "$m")" = ws-core-mcp ] || fail "mcp-merge: $(cat "$m")"

# Codex config: codex-config.toml as is, then the servers Codex can run that it does not define itself.
c="$w/.codex/config.toml"
has codex-own 'model = "gpt"' "$c"
[ "$(grep -c '^\[mcp_servers.core-srv\]' "$c")" = 1 ] && ! grep -q ws-core-mcp "$c" || fail "codex-own-table-wins: $(cat "$c")"
! grep -q '^\[mcp_servers.inl\]' "$c" && ! grep -q '^\[mcp_servers.dot\]' "$c" || fail "codex-own-inline-and-dotted-win: $(cat "$c")"
for q in sq sp qq; do [ "$(grep -c "^\[mcp_servers\.$q\]" "$c")" = 0 ] && [ "$(grep -c 'command = "native"' "$c")" -ge 3 ] || fail "codex-own-quoted-and-spaced-win: $q"; done
has codex-http '[mcp_servers.ws-srv]' "$c"; has codex-http-url 'url = "https://example.com/mcp"' "$c"
has codex-headers '[mcp_servers.ws-srv.http_headers]' "$c"; has codex-header 'X-Key = "v"' "$c"
has codex-stdio '[mcp_servers.argy]' "$c"; has codex-args 'args = ["-a"]' "$c"
has codex-env '[mcp_servers.argy.env]' "$c"; has codex-env-escaped 'K = "a\"b"' "$c"; has codex-env-quoted-key '"x.y" = "1"' "$c"
! grep -q 'sse-srv\|\[mcp_servers.var\]\|nocmd' "$c" || fail "codex-skipped-servers-written: $(cat "$c")"
has codex-sse-note 'MCP server sse-srv is for Claude Code only: Codex supports only stdio and HTTP servers, not sse' "$work/update.err"
has codex-var-note 'MCP server var is for Claude Code only: it uses ${...}, which Codex does not expand' "$work/update.err"
has codex-nocmd-note 'MCP server nocmd is for Claude Code only: it has no command' "$work/update.err"
has codex-kept-note "Codex uses the MCP server inl defined in codex-config.toml" "$work/update.err"
# Codex accepts only bare server names, so others are left to Claude Code; other keys are quoted when needed.
p="$ws/personal"; cp -p "$p/mcp.json" "$work/personal-mcp"
printf '%s\n' '{"mcpServers":{"odd name":{"command":"o"},"nl\n":{"command":"n"},"nl":{"command":"n","env":{"K\n":"v\u007f"}}}}' > "$p/mcp.json"
"$minion" workstream update personal 2> "$work/update.err"
! grep -q 'odd\|"nl' "$p/.codex/config.toml" && has codex-env-newline '"K\n" = "v\u007f"' "$p/.codex/config.toml" || fail "codex-bad-names-written: $(cat "$p/.codex/config.toml")"
has codex-name-note 'MCP server "odd name" is for Claude Code only: Codex accepts only letters, digits, _ and - in server names' "$work/update.err"
has codex-name-note-newline 'MCP server "nl\n" is for Claude Code only' "$work/update.err"
cp -p "$work/personal-mcp" "$p/mcp.json"; "$minion" workstream update personal 2> /dev/null
# Without codex-config.toml and MCP servers there is no Codex config.
mv "$core/.mcp.json" "$work/core-mcp"; mv "$w/codex-config.toml" "$work/codex-config"; mv "$w/mcp.json" "$work/ws-mcp"
"$minion" workstream update work 2> /dev/null
[ ! -e "$c" ] || fail "codex-config-dropped"
mv "$work/core-mcp" "$core/.mcp.json"; mv "$work/codex-config" "$w/codex-config.toml"; mv "$work/ws-mcp" "$w/mcp.json"

# SessionStart hook wiring (AGENTS.md rule 7): update adds it after the settings' own hooks, for Claude Code and
# Codex. The hook's own behavior is tested in tests/test_hooks.sh.
printf '%s\n' '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"own-hook"}]}]}}' > "$w/claude-settings.json"
"$minion" workstream update work 2> /dev/null
s="$w/.claude/settings.json"; x="$w/.codex/hooks.json"
[ "$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$s")" = own-hook ] || fail "hook-own-kept: $(cat "$s")"
hc=$(jq -r '.hooks.SessionStart[1].hooks[0].command' "$s")
[ "$hc" = "'$core/hooks/session-start.sh' claude '$w'" ] || fail "hook-claude-command: $hc"
[ "$(jq -r '.hooks.SessionStart[1].hooks[0].type' "$s")" = command ] && [ "$(jq -r '.hooks.SessionStart[0].hooks[0].type' "$x")" = command ] || fail "hook-type-command"
[ "$(jq -r '.hooks.SessionStart | length' "$x")" = 1 ] && [ "$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$x")" = "'$core/hooks/session-start.sh' codex '$w'" ] || fail "hook-codex-command: $(cat "$x")"
! grep -q 'session-start' "$w/.codex/config.toml" || fail "hook-codex-not-in-config-toml"
# Both generated command lines run as written (hook executable, quoting, argument order); Codex's even without sessions/.
echo '{"session_id":"cl-1"}' | sh -c "$hc" | grep -q -- "-claude-cl-1/corrections.md" || fail "hook-claude-command-runs"
xc=$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$x"); mv "$w/sessions" "$work/sessions-saved"
echo '{"session_id":"cx-9"}' | sh -c "$xc" | grep -q -- "-codex-cx-9/corrections.md" || fail "hook-codex-command-runs"
mv "$work/sessions-saved" "$w/sessions"
echo '{}' > "$w/claude-settings.json"; "$minion" workstream update work 2> /dev/null
# The core's own hook entry gives way to the workstream's; the core's other hooks stay.
jq -e --arg ours "'$core/hooks/session-start.sh' claude '$w'" '[.hooks.SessionStart[].hooks[0].command] == ["core-own-hook", $ours]' "$s" > /dev/null || fail "hook-core-entry-replaced: $(cat "$s")"
# A hooks.SessionStart that is not a list is kept as it is, with a note, instead of stopping update.
printf '%s\n' '{"hooks":{"SessionStart":{}}}' > "$w/claude-settings.json"
"$minion" workstream update work 2> "$work/update.err" || fail "hook-bad-shape: update failed: $(cat "$work/update.err")"
has hook-bad-shape-note 'hooks.SessionStart is not a list' "$work/update.err"
[ "$(jq -c '.hooks.SessionStart' "$s")" = '{}' ] || fail "hook-bad-shape-kept: $(cat "$s")"
echo '{}' > "$w/claude-settings.json"; "$minion" workstream update work 2> /dev/null
# update says once that Codex needs /hooks trust: when it first writes the workstream's .codex/hooks.json.
rm "$x"; "$minion" workstream update work 2> "$work/update.err"
has hook-trust-note 'only after you trust the folder and the hook once: run /hooks in Codex' "$work/update.err"
"$minion" workstream update work 2> "$work/update.err"
grep -q 'run /hooks' "$work/update.err" && fail "hook-trust-note-repeated"
# Links: workstream entries win over the core's; stale links go; anything that is not a link stays.
skill "$w/skills/shared" ws; skill "$w/skills/mine" ws
mkdir -p "$w/agents" "$w/commands"; echo agent > "$w/agents/rev.md"; echo cmd > "$w/commands/go.md"
"$minion" workstream update work 2> /dev/null
for sub in .claude/skills .agents/skills; do
  [ "$(readlink "$w/$sub/shared")" = "$w/skills/shared" ] || fail "skills-ws-wins: $sub"
  [ "$(readlink "$w/$sub/own")" = "$core/skills/own" ] && [ "$(readlink "$w/$sub/plain")" = "$core/skills/third-party/plain" ] && [ "$(readlink "$w/$sub/mine")" = "$w/skills/mine" ] || fail "skills-links: $sub"
done
[ "$(readlink "$w/.claude/agents/rev.md")" = "$w/agents/rev.md" ] && [ "$(readlink "$w/.claude/commands/go.md")" = "$w/commands/go.md" ] || fail "agents-commands-links"
rm -rf "$w/skills/mine"; mkdir "$w/.claude/skills/real"
"$minion" workstream update work 2> "$work/update.err"
[ ! -e "$w/.claude/skills/mine" ] && [ ! -L "$w/.claude/skills/mine" ] || fail "skills-stale-removed"
[ -d "$w/.claude/skills/real" ] || fail "skills-real-kept"
has skills-real-note 'keeping ~/.minion/workstreams/work/.claude/skills/real' "$work/update.err"
[ "$(readlink "$core/.claude/skills/own")" = "$core/skills/own" ] && [ "$(readlink "$core/.agents/skills/shared")" = "$core/skills/third-party/shared" ] || fail "core-links"
rmdir "$w/.claude/skills/real"
# A symlinked generated folder is refused, so nothing is written through it.
mkdir -p "$work/elsewhere-claude"; echo '{"mine":true}' > "$work/elsewhere-claude/settings.json"
mv "$ws/personal/.claude" "$work/personal-claude"; ln -s "$work/elsewhere-claude" "$ws/personal/.claude"
"$minion" workstream update personal 2> "$work/update.err" && fail "symlinked-dir: accepted"
has symlinked-dir-note 'is a symlink; minion writes generated files only into real folders' "$work/update.err"
[ "$(cat "$work/elsewhere-claude/settings.json")" = '{"mine":true}' ] || fail "symlinked-dir: wrote through"
rm "$ws/personal/.claude"; mv "$work/personal-claude" "$ws/personal/.claude"

# A generated file that is a link becomes a file (its target keeps its mode); a dangling CLAUDE.md link is
# reported, not written through.
cp "$w/.claude/settings.json" "$work/linked-settings"; chmod 644 "$work/linked-settings"
rm "$w/.claude/settings.json"; ln -s "$work/linked-settings" "$w/.claude/settings.json"
"$minion" workstream update work 2> "$work/update.err"
[ ! -L "$w/.claude/settings.json" ] && [ -f "$w/.claude/settings.json" ] && [ "$(mode "$work/linked-settings")" = -rw-r--r-- ] || fail "file-link-replaced"
has file-link-note 'settings.json: it is a symlink; backed up to' "$work/update.err"
mv "$w/CLAUDE.md" "$work/claude-md"; ln -s "$work/ghost.md" "$w/CLAUDE.md"
"$minion" workstream update work 2> "$work/update.err"
[ ! -e "$work/ghost.md" ] || fail "dangling-claude-md: wrote through"
has dangling-claude-md-note "points to $work/ghost.md, which does not exist" "$work/update.err"
rm "$w/CLAUDE.md"; mv "$work/claude-md" "$w/CLAUDE.md"

# A generated file changed by hand is backed up to ~/Downloads, then written again.
echo '{"edited":true}' > "$w/.claude/settings.json"
"$minion" workstream update work 2> "$work/update.err"
has outside-note 'changed outside minion; backed up to' "$work/update.err"
bak=$(ls -d "$HOME"/Downloads/minion-backup-* | tail -1)
[ "$(cat "$bak/.minion/workstreams/work/.claude/settings.json")" = '{"edited":true}' ] || fail "outside-backup"
[ "$(jq -r '.edited // "gone"' "$w/.claude/settings.json")" = gone ] || fail "outside-regenerated"

# Sync tightens a generated file's mode, stops on a bad mcp.json without leaving a wrong record, and warns
# about a missing core import and links to missing folders.
chmod 644 "$w/.mcp.json"; "$minion" workstream update work 2> /dev/null; [ "$(mode "$w/.mcp.json")" = -rw------- ] || fail "sync-tightens-mode"
cp "$w/mcp.json" "$work/mcp.good"; printf '%s\n' '{"mcpServers":{"bad":"x"}}' > "$w/mcp.json"
"$minion" workstream update work 2> "$work/update.err" && fail "bad-mcp: accepted"
has bad-mcp-note 'expected {"mcpServers": {"<name>": {...}}}' "$work/update.err"
cp "$work/mcp.good" "$w/mcp.json"; "$minion" workstream update work 2> "$work/update.err"
! grep -q 'changed outside minion' "$work/update.err" || fail "bad-mcp: wrong record after the failed update"
ln -s /nonexistent "$w/skills/ghost"; "$minion" workstream update work 2> "$work/update.err"; rm "$w/skills/ghost"
has broken-link-note 'skills/ghost points to /nonexistent, which does not exist' "$work/update.err"
sed -i.bak '1s|.*|@/nowhere/AGENTS.md|' "$ws/personal/AGENTS.md"; "$minion" workstream update personal 2> "$work/update.err"
has core-import-missing 'imports /nowhere/AGENTS.md, which does not exist; sessions there get no core rules' "$work/update.err"
mv "$ws/personal/AGENTS.md.bak" "$ws/personal/AGENTS.md"
chmod 555 "$ws/personal"; "$minion" workstream update personal 2> "$work/update.err"; rc=$?; chmod 755 "$ws/personal"
[ "$rc" != 0 ] && grep -q 'cannot write ~/.minion/workstreams/personal' "$work/update.err" || fail "unwritable-folder: $rc $(cat "$work/update.err")"
mv "$core/.claude" "$work/core-claude"; ln -s "$work/core-claude" "$core/.claude"
"$minion" workstream update work 2> "$work/update.err" && fail "symlinked-core-dir: accepted"
has symlinked-core-dir-note 'is a symlink; minion writes generated files only into real folders' "$work/update.err"
rm "$core/.claude"; mv "$work/core-claude" "$core/.claude"

# A update with nothing to change rewrites nothing.
sleep 1; touch "$work/mark"; sleep 1
"$minion" workstream update work 2> /dev/null
newer=$(find "$w" -type f -newer "$work/mark" | head -3)
[ -z "$newer" ] || fail "sync-idempotent: $newer"

# Overrides: printed with the core rule's title; a missing rule gets a warning; fenced lines are ignored.
printf '@%s\n\n# work\n- Write replies in English. overrides rule 1\n- overrides rule 9 nothing\n```\n- overrides rule 2 in a fence\n```\n' "$imp" > "$w/AGENTS.md"
"$minion" workstream update work 2> "$work/update.err"
has override-1 'Write replies in English. overrides rule 1  [core rule 1: 语言]' "$work/update.err"
has override-9 '[warning: the core has no rule 9]' "$work/update.err"
! grep -q 'in a fence' "$work/update.err" || fail "override-fence"

# Codex reads 32 KiB of rules by default.
head -c 40000 /dev/zero | tr '\0' 'x' | fold -w 100 >> "$ws/home/AGENTS.md"
"$minion" workstream update home 2> "$work/update.err"
has codex-size 'is over 32 KiB' "$work/update.err"

# update without a name covers every workstream; bad arguments fail.
"$minion" workstream update 2> "$work/update.err" || fail "sync-all exited non-zero"
has sync-all-work 'updated ~/.minion/workstreams/work' "$work/update.err"; has sync-all-personal 'updated ~/.minion/workstreams/personal' "$work/update.err"
"$minion" workstream update nope 2> /dev/null && fail "sync-unknown: accepted"
"$minion" workstream update work home 2> /dev/null && fail "sync-two: accepted"
"$minion" workstream update --all 2> /dev/null && fail "sync-flag: accepted"

# whoami: MINION_WORKSTREAM first, then the folder; "core" in the core; "none" (exit 1) elsewhere.
out=$(cd "$w" && "$minion" workstream whoami 2> /dev/null) && [ "$out" = work ] || fail "whoami-root: $out"
mkdir -p "$w/repo/sub"; out=$(cd "$w/repo/sub" && "$minion" workstream whoami 2> /dev/null) && [ "$out" = work ] || fail "whoami-sub: $out"
out=$(cd "$core" && "$minion" workstream whoami 2> /dev/null) && [ "$out" = core ] || fail "whoami-core: $out"
out=$("$minion" workstream whoami 2> /dev/null); rc=$?; [ "$rc" = 1 ] && [ "$out" = none ] || fail "whoami-none: $rc $out"
out=$(cd "$w" && MINION_WORKSTREAM=home "$minion" workstream whoami 2> /dev/null) && [ "$out" = home ] || fail "whoami-env-first: $out"
MINION_WORKSTREAM=nope "$minion" workstream whoami > /dev/null 2>&1; [ $? = 2 ] || fail "whoami-env-missing"

# The user layer: update lists what loads in every folder, and leaves login settings alone.
cc="$HOME/.claude"; mkdir -p "$cc/rules/sub" "$cc/agents" "$cc/commands" "$HOME/.codex" "$HOME/kb" "$HOME/dotfiles"
echo 'KB-RULE' > "$HOME/kb/claude.md"; (cd "$cc" && ln -s ../kb/claude.md CLAUDE.md)
echo 'RULE-FILE' > "$cc/rules/r.md"; echo 'SUB-RULE' > "$cc/rules/sub/n.md"; echo 'SPACED' > "$cc/rules/writing style.md"
printf -- '---\npaths:\n  - "**/*.py"\n---\nPY-ONLY\n' > "$cc/rules/py.md"; printf -- '---\r\nx: 1\r\n---\r\nCRLF\r\n' > "$cc/rules/crlf.md"
printf 'REL\n@policy\n' > "$cc/rules/rel.md"; echo 'POLICY' > "$cc/rules/policy"; printf 'Ask @john.doe about it.\n' > "$cc/rules/mention.md"
skill "$cc/skills/userskill" user; skill "$HOME/kb/kbskill" kb; ln -s "$HOME/kb/kbskill" "$cc/skills/kbskill"
skill "$HOME/.agents/skills/agentskill" agents
ln -s /nonexistent "$HOME/kb/kbskill/broken"   # a dangling link inside a linked skill must not stop the backup
skill "$HOME/.agents/skills/grill" npx; ln -s ../../.agents/skills/grill "$cc/skills/grill"   # the npx skills add -g layout
echo 'AGENT' > "$cc/agents/helper.md"; echo 'CMD' > "$cc/commands/ship.md"
printf '%s\n' '{"hooks":{"Stop":[{"hooks":[]}]},"permissions":{"defaultMode":"auto"},"enabledPlugins":{"p@m":true,"off@m":false},"env":{"CLAUDE_CODE_USE_BEDROCK":"1"},"apiKeyHelper":"x"}' > "$HOME/dotfiles/settings.json"
ln -s "$HOME/dotfiles/settings.json" "$cc/settings.json"
(umask 077; printf '%s\n' '{"mcpServers":{"user-srv":{"command":"u","env":{"T":"secret"}}},"projects":{}}' > "$HOME/dotfiles/claude.json")
ln -s "$HOME/dotfiles/claude.json" "$HOME/.claude.json"
echo 'CODEX-RULE' > "$HOME/.codex/AGENTS.md"; echo 'CODEX-OVERRIDE' > "$HOME/.codex/AGENTS.override.md"; printf '[mcp_servers.cx]\ncommand = "c"\n' > "$HOME/.codex/config.toml"
"$minion" workstream update work 2> "$work/update.err"
has user-layer-howto "To move them into a workstream, ask your agent; see \"Moving your existing setup into a workstream\" in $core/README.md" "$work/update.err"
# shellcheck disable=SC2088 # minion prints these paths with a literal ~
for k in '~/.claude/CLAUDE.md' '~/.claude/rules/r.md' '~/.claude/rules/sub/n.md' '~/.claude/skills/ (3)' '~/.agents/skills/ (2)' 'subagents         ~/.claude/agents/ (1)' 'commands          ~/.claude/commands/ (1)' 'hooks' 'permissions' '~/.claude/settings.json: p@m' '~/.claude.json: user-srv' '~/.codex/AGENTS.override.md' '~/.codex/config.toml: cx'; do
  has "user-layer: $k" "$k" "$work/update.err"
done
! grep -q 'off@m\|apiKeyHelper\|BEDROCK' "$work/update.err" || fail "user-layer: login settings listed"
# shellcheck disable=SC2088 # minion prints these paths with a literal ~
! grep -q '~/.codex/AGENTS.md' "$work/update.err" || fail "user-layer: listed the AGENTS.md that AGENTS.override.md hides"
mkdir -p "$work/cxhome" && echo X > "$work/cxhome/AGENTS.md"
CODEX_HOME="$work/cxhome" "$minion" workstream update work 2> "$work/update.err"
has user-layer-codex-home "$work/cxhome/AGENTS.md" "$work/update.err"
CLAUDE_CONFIG_DIR="$work/cfgdir" bash -c 'mkdir -p "$CLAUDE_CONFIG_DIR" && echo X > "$CLAUDE_CONFIG_DIR/CLAUDE.md"'
CLAUDE_CONFIG_DIR="$work/cfgdir" "$minion" workstream update work 2> "$work/update.err"
has user-layer-config-dir "$work/cfgdir/CLAUDE.md" "$work/update.err"

# new lists the user layer but never changes it or backs it up, in a terminal or not.
snap() {
  (cd "$HOME" && find .claude .claude.json .codex .agents dotfiles kb \( -type f -o -type l \) 2> /dev/null | LC_ALL=C sort |
   while IFS= read -r f; do if [ -L "$f" ]; then printf '%s -> %s\n' "$f" "$(readlink "$f")"; else printf '%s %s %s\n' "$f" "$(mode "$f")" "$(cksum < "$f")"; fi; done)
}
snap > "$work/user-before"; before=$(ls -d "$HOME"/Downloads/minion-backup-* | wc -l | tr -d ' ')
out=$(printf 'y\ny\n' | MINION_PICK_STDIN=1 "$minion" workstream new listed 2>&1) || fail "new-user-layer exited non-zero: $out"
[ "$(printf '%s\n' "$out" | grep -c 'these user-layer items load in every folder')" = 1 ] || fail "new-user-layer: not listed once: $out"
out=$("$minion" workstream new quiet < /dev/null 2>&1) || fail "new-user-layer-no-tty exited non-zero: $out"
case "$out" in *"these user-layer items load in every folder"*) ;; *) fail "new-user-layer-no-tty: not listed" ;; esac
snap > "$work/user-after"
cmp -s "$work/user-before" "$work/user-after" || fail "new-user-layer: changed it: $(diff "$work/user-before" "$work/user-after")"
[ "$(ls -d "$HOME"/Downloads/minion-backup-* | wc -l | tr -d ' ')" = "$before" ] || fail "new-user-layer: made a backup"
[ "$(sed -n '1p;3p' "$ws/listed/AGENTS.md" | tr '\n' ' ')" = "@$imp # listed " ] && [ ! -e "$ws/listed/rules" ] || fail "new-user-layer: moved rules: $(cat "$ws/listed/AGENTS.md")"

# The report points to a README section that exists.
grep -qx '## Moving your existing setup into a workstream' "$src/README.md" || fail "readme-move-section"

[ "$fails" -eq 0 ] && echo "ok" || { echo "failed tests: $fails"; exit 1; }
