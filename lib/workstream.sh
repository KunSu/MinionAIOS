# shellcheck shell=bash
# Workstream commands. bin/minion loads this file and defines root, home and die.
#
# A workstream is a folder: ~/.minion/workstreams/<name>/. Claude Code and Codex read rules, skills,
# settings and MCP servers from the session's starting folder. Sessions started in a workstream
# folder load the core plus that workstream. You edit:
#   AGENTS.md             rules: the first line imports the core AGENTS.md; the rest lists your changes;
#                         a line containing "overrides rule N" takes precedence over core rule N if they conflict
#   CLAUDE.md             @AGENTS.md (Claude Code asks once to load the core rules imported by AGENTS.md)
#   claude-settings.json  Claude Code settings that differ from the core's .claude/settings.json
#   mcp.json              MCP servers, {"mcpServers": {...}}, for Claude Code and Codex (not tracked by git)
#   codex-config.toml     Codex settings, used as is (not tracked by git: MCP servers there can hold tokens)
#   skills/ agents/ commands/   the workstream's own skills, and Claude Code subagents and commands
#   sessions/             one folder per session for its corrections.md (AGENTS.md rule 7)
# `minion workstream update` generates the following files, listed in the workstream's .gitignore:
#   AGENTS.override.md    rules with every import expanded for Codex, which does not expand imports
#   .claude/settings.json merged settings (workstream takes precedence), MINION_WORKSTREAM, MCP approvals
#                         and the core's SessionStart hook (hooks/session-start.sh)
#   .mcp.json             merged MCP servers (workstream takes precedence)
#   .codex/config.toml    codex-config.toml plus the stdio and HTTP servers from .mcp.json
#   .codex/hooks.json     the core's SessionStart hook for Codex
#   .claude/skills/ .agents/skills/ .claude/agents/ .claude/commands/   links; the workstream's win
# The core folder gets the same links. The user layer (~/.claude, ~/.claude.json, ~/.codex, ~/.agents)
# loads in every folder. new and update list its items; minion never changes the user layer.
# To move items into a workstream, ask an agent; see "Moving your existing setup into a workstream" in README.md.

# shellcheck disable=SC2154 # bin/minion sets home before it sources this file
ws_root="$home/workstreams"

ws_usage() {
  cat >&2 <<'EOF'
usage: minion workstream new [<name>] [--git]
       minion workstream update [<name>]
       minion workstream whoami
EOF
}

# A name is lowercase ASCII letters, digits and hyphens, not starting with a hyphen. The case pattern checks
# the whole string (grep would accept one good line of several) and lists the letters, since a range such as
# [a-z] can match capitals and accented letters in some locales.
ws_valid() { case "$1" in ''|-*|*[!abcdefghijklmnopqrstuvwxyz0123456789-]*) return 1 ;; esac; }
ws_list() {
  local d n
  for d in "$ws_root"/*/; do
    n=$(basename "$d")
    if [ -f "$d/AGENTS.md" ] && ws_valid "$n"; then echo "$n"; fi
  done
}
ws_phys() { (cd "$1" && pwd -P); }
# shellcheck disable=SC2088 # a literal ~ on purpose: shown to the user, or matched in a link target
ws_tilde() { case "$1" in "$HOME"/*) echo "~/${1#"$HOME"/}" ;; *) echo "$1" ;; esac; }
# An @import path as Claude Code reads it: ~ for $HOME, and a space written as "\ ".
ws_import() { ws_tilde "$1" | sed 's/ /\\ /g'; }
ws_sum() { if [ -f "$1" ]; then cksum < "$1"; else echo none; fi; }
ws_need_jq() { command -v jq > /dev/null 2>&1 || die "jq was not found; run install.sh"; }
# ws_resolve <path>: follow symlinks to the file they point to (bash 3.2 has no readlink -f).
ws_resolve() {
  local p=$1 t i=0
  while [ -L "$p" ] && [ "$i" -lt 40 ]; do
    t=$(readlink "$p")
    case "$t" in /*) p=$t ;; *) p="$(dirname "$p")/$t" ;; esac
    i=$((i + 1))
  done
  printf '%s\n' "$p"
}
ws_lockdir=''
ws_tmp() {
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/minion.XXXXXX") && [ -n "$tmp" ] || die "cannot create a temporary directory"
  trap 'rm -rf "$tmp"; if [ -n "$ws_lockdir" ]; then rmdir "$ws_lockdir" 2> /dev/null; fi' EXIT
}
# ws_lock <dir>: only one minion process at a time writes the generated files in <dir>.
ws_lock() {
  local i=0
  [ -w "$1" ] || die "cannot write $(ws_tilde "$1")"
  until mkdir "$1/.minion-lock" 2> /dev/null; do
    i=$((i + 1))
    [ "$i" -lt 50 ] || die "another minion process is updating $(ws_tilde "$1"); if none is running, remove $(ws_tilde "$1/.minion-lock")"
    sleep 0.2
  done
  ws_lockdir="$1/.minion-lock"
}
ws_unlock() { if [ -n "$ws_lockdir" ]; then rmdir "$ws_lockdir" 2> /dev/null || true; ws_lockdir=''; fi; }
# ws_replace <dest> <src>: give <dest> the content of <src> through a temporary file beside it, so readers
# never see half a file. An existing <dest> keeps its permissions; a new one is readable only by you
# (mktemp makes it so), since settings and MCP servers can hold tokens.
ws_replace() {
  local t
  t=$(mktemp "$1.minion.XXXXXX") || die "cannot write $(ws_tilde "$1")"
  if [ -f "$1" ]; then cp -p "$1" "$t"; fi
  cat "$2" > "$t" && mv -f "$t" "$1"
}
# Replace $1 with $2 only when their contents differ, so unchanged files keep their mtime.
ws_put() { if ! cmp -s "$2" "$1"; then ws_replace "$1" "$2"; fi; }
# ws_real_dirs <folder>: refuse to write through a symlinked folder, which could lead into the user layer.
ws_real_dirs() {
  local p
  for p in .claude .agents .codex .claude/skills .claude/agents .claude/commands .agents/skills; do
    if [ -L "$1/$p" ]; then die "$(ws_tilde "$1/$p") is a symlink; minion writes generated files only into real folders"; fi
  done
}

# Interactive input requires a terminal; MINION_PICK_STDIN=1 lets tests supply input through a pipe.
ws_interactive() { [ -t 0 ] || [ "${MINION_PICK_STDIN:-}" = 1 ]; }

# Each run uses a new backup folder, ~/Downloads/minion-backup-<date>-<time>/, preserving paths under $HOME.
# For a symlink, copy its target's contents and record the link in symlinks.txt.
ws_bak=''
ws_backup_init() {
  local b i=1
  if [ -n "$ws_bak" ]; then return 0; fi
  b="$HOME/Downloads/minion-backup-$(date +%Y%m%d-%H%M%S)"; ws_bak=$b
  while [ -e "$ws_bak" ]; do ws_bak="$b-$i"; i=$((i + 1)); done
  mkdir -p "$ws_bak" || die "cannot create $(ws_tilde "$ws_bak")"
}
ws_backup() {
  local rel t
  ws_backup_init
  case "$1" in "$HOME"/*) rel=${1#"$HOME"/} ;; *) rel="root$1" ;; esac
  if [ -e "$ws_bak/$rel" ] || [ -L "$ws_bak/$rel" ]; then return 0; fi
  mkdir -p "$ws_bak/$(dirname "$rel")" || die "cannot back up $(ws_tilde "$1")"
  if [ -L "$1" ]; then
    printf '%s -> %s\n' "$rel" "$(readlink "$1")" >> "$ws_bak/symlinks.txt"
    t=$(ws_resolve "$1")
    if [ -d "$t" ]; then cp -RPp "$t" "$ws_bak/$rel" || die "cannot back up $(ws_tilde "$1")"
    elif [ -f "$t" ]; then cp -p "$t" "$ws_bak/$rel" || die "cannot back up $(ws_tilde "$1")"; fi
  else cp -RPp "$1" "$ws_bak/$rel" || die "cannot back up $(ws_tilde "$1")"; fi
}

# ws_tokens: print the @import paths in stdin's lines, outside ``` fences and `code spans`, one per line.
ws_tokens() {
  awk '/^```/ { f = !f; next } !f { gsub(/`[^`]*`/, ""); print }' |
  grep -oE '(^|[[:space:]])@([^[:space:]\\]|\\ )+' | sed 's/^[[:space:]]*@//' || true
}
# ws_flatten <file> <depth> [skip-core]: expand @imports as Claude Code does.
# Replace a whole-line import with the file's contents. For an inline import, keep the line and append
# the contents. Leave imports as text inside ``` fences or `code spans`, when files are missing, or
# beyond four hops. Print each file once; $tmp/seen tracks printed files. skip-core=1 omits the core
# AGENTS.md. Start at depth 1 for a file imported by CLAUDE.md.
ws_flatten() {
  local f=$1 depth=$2 skip=${3:-0} line dir fence=0 tok
  dir=$(dirname "$f")
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in '```'*) fence=$((1 - fence)); printf '%s\n' "$line"; continue ;; esac
    if [ "$fence" = 0 ]; then
      case "$line" in
        @*) case "$(printf '%s' "${line#@}" | sed 's/\\ //g')" in
              *[[:space:]]*|'') ;;
              *) ws_import_file "$dir" "${line#@}" "$depth" "$skip" || printf '%s\n' "$line"; continue ;;
            esac ;;
      esac
    fi
    printf '%s\n' "$line"
    if [ "$fence" = 0 ]; then
      printf '%s\n' "$line" | ws_tokens > "$tmp/tokens.$depth"
      while IFS= read -r tok; do ws_import_file "$dir" "$tok" "$depth" "$skip" || true; done < "$tmp/tokens.$depth"
    fi
  done < "$f"
}
# ws_import_file <dir> <path as written> <depth> <skip-core>: print an imported file with its imports expanded.
# Fail if the file is missing or beyond four hops.
ws_import_file() {
  local target p
  target=$(printf '%s' "$2" | sed 's/\\ / /g')
  # shellcheck disable=SC2088 # a literal ~ on purpose: shown to the user, or matched in a link target
  case "$target" in '~/'*) target="$HOME/${target#'~/'}" ;; /*) ;; *) target="$1/$target" ;; esac
  if [ "$3" -ge 4 ] || [ ! -f "$target" ]; then return 1; fi
  p="$(ws_phys "$(dirname "$target")")/$(basename "$target")"
  # shellcheck disable=SC2154 # bin/minion sets root before it sources this file
  if [ "$4" = 1 ] && [ "$p" = "$root/AGENTS.md" ]; then return 0; fi
  if grep -qxF -- "$p" "$tmp/seen" 2> /dev/null; then return 0; fi
  printf '%s\n' "$p" >> "$tmp/seen"
  ws_flatten "$target" $(($3 + 1)) "$4"
}
ws_seen() { printf '%s/%s\n' "$(ws_phys "$(dirname "$1")")" "$(basename "$1")" > "$tmp/seen"; }

# ws_overrides <name>: print each "overrides rule N" line of the workstream (and the files it imports, except the
# core) with the title of the core rule it replaces.
ws_overrides() {
  local line n title
  ws_seen "$ws_root/$1/AGENTS.md"
  ws_flatten "$ws_root/$1/AGENTS.md" 1 1 |
  LC_ALL=C awk '/^```/ { f = !f; next } !f && match(tolower($0), /overrides rule[ \t]+[0-9]+/) { s = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", s); print s "\t" $0 }' |
  while IFS='	' read -r n line; do
    title=$(LC_ALL=C awk -v n="$n" 'index($0, "## " n ". ") == 1 { print substr($0, length("## " n ". ") + 1); exit }' "$root/AGENTS.md")
    line=$(printf '%s' "$line" | sed 's/^[[:space:]]*[-*][[:space:]]*//')
    if [ -n "$title" ]; then printf '  %s  [core rule %s: %s]\n' "$line" "$n" "$title"
    else printf '  %s  [warning: the core has no rule %s]\n' "$line" "$n"; fi
  done
}

# ws_entries <kind> <workstream dir, or empty for the core>: print one "<name>\t<path>" line per entry to link.
# For skills, list workstream folders containing SKILL.md, then core skills, then third-party skills.
# For agents and commands, list entries in agents/ and commands/. The first entry with a given name wins.
ws_entries() {
  local kind=$1 f
  {
    if [ "$kind" = skills ]; then
      for f in ${2:+"$2"/skills/*/SKILL.md} "$root"/skills/*/SKILL.md "$root"/skills/third-party/*/SKILL.md; do
        if [ -f "$f" ]; then printf '%s\t%s\n' "$(basename "$(dirname "$f")")" "$(dirname "$f")"; fi
      done
    else
      for f in ${2:+"$2"/$kind/*} "$root/$kind"/*; do
        if [ -e "$f" ]; then printf '%s\t%s\n' "$(basename "$f")" "$f"; fi
      done
    fi
  } | awk -F'\t' '!seen[$1]++'
}
# ws_link_dir <dir> <list>: create one link in <dir> per "<name>\t<target>" line of <list>.
# minion manages this folder: remove stale links and keep entries that are not links, with a note.
ws_link_dir() {
  local dir=$1 list=$2 e name target
  if [ ! -s "$list" ] && [ ! -d "$dir" ]; then return 0; fi
  mkdir -p "$dir" || die "cannot create $(ws_tilde "$dir")"
  for e in "$dir"/* "$dir"/.[!.]*; do
    if [ ! -e "$e" ] && [ ! -L "$e" ]; then continue; fi
    name=$(basename "$e")
    if [ -L "$e" ]; then
      target=$(awk -F'\t' -v n="$name" '$1 == n { print $2; exit }' "$list")
      if [ "$(readlink "$e")" != "$target" ]; then rm "$e" || die "cannot remove $(ws_tilde "$e")"; fi
    else
      echo "minion: keeping $(ws_tilde "$e"): minion did not create it; add your own entries to the folder's skills/, agents/ or commands/" >&2
    fi
  done
  while IFS='	' read -r name target; do
    if [ -e "$dir/$name" ] || [ -L "$dir/$name" ]; then continue; fi
    # -n: if another process just created a link, do not follow it into its target directory
    ln -sn "$target" "$dir/$name" 2> /dev/null || [ "$(readlink "$dir/$name" 2> /dev/null)" = "$target" ] ||
      die "cannot link $(ws_tilde "$dir/$name")"
  done < "$list"
}
# ws_link_all <folder> <workstream dir, or empty for the core>
ws_link_all() {
  ws_entries skills "$2" > "$tmp/skills"; ws_link_dir "$1/.claude/skills" "$tmp/skills"; ws_link_dir "$1/.agents/skills" "$tmp/skills"
  ws_entries agents "$2" > "$tmp/agents"; ws_link_dir "$1/.claude/agents" "$tmp/agents"
  ws_entries commands "$2" > "$tmp/commands"; ws_link_dir "$1/.claude/commands" "$tmp/commands"
}
# ws_hook <claude|codex> <workstream dir>: the command line that runs the core's SessionStart hook.
ws_hook() { printf '%s %s %s' "$(ws_sq "$root/hooks/session-start.sh")" "$1" "$(ws_sq "$2")"; }
ws_sq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }   # quote for sh
ws_link_core() { ws_real_dirs "$root"; ws_lock "$root"; ws_link_all "$root" ''; ws_unlock; }

# ws_write <workstream dir> <path in it> <new content>: write a file managed by update.
# Back it up first if it has changed since the last update or was not written by update.
ws_write() {
  local d=$1 rel=$2 f="$1/$2" last
  last=$(awk -F'\t' -v r="$rel" '$1 == r { print $2; exit }' "$d/.minion-sync" 2> /dev/null || true)
  if [ -L "$f" ]; then   # writing or chmod would follow the link; put a file in its place
    ws_backup "$f"
    echo "minion: replacing $(ws_tilde "$f"): it is a symlink; backed up to $(ws_tilde "$ws_bak")" >&2
    rm -f "$f"
  elif [ -f "$f" ] && ! cmp -s "$3" "$f" && [ "$(ws_sum "$f")" != "$last" ]; then
    ws_backup "$f"
    echo "minion: replacing $(ws_tilde "$f"): changed outside minion; backed up to $(ws_tilde "$ws_bak")" >&2
  fi
  mkdir -p "$(dirname "$f")"
  ws_put "$f" "$3"
  case "$rel" in AGENTS.override.md) ;; *) chmod 600 "$f" ;; esac   # settings and MCP servers can hold tokens
  ws_record "$d" "$rel" "$(ws_sum "$f")"
}
# ws_record <workstream dir> <path in it> [sum]: note in .minion-sync what update last wrote there (no sum:
# forget the path). Written after every file, so a update that stops halfway leaves a correct record.
ws_record() {
  { awk -F'\t' -v r="$2" '$1 != r' "$1/.minion-sync" 2> /dev/null || true
    if [ -n "${3:-}" ]; then printf '%s\t%s\n' "$2" "$3"; fi; } | sort > "$tmp/record"
  ws_put "$1/.minion-sync" "$tmp/record"
}
# ws_drop <workstream dir> <path in it>: remove a file update no longer writes, backing up outside changes.
ws_drop() {
  local d=$1 rel=$2 f="$1/$2" last
  if [ ! -f "$f" ]; then return 0; fi
  last=$(awk -F'\t' -v r="$rel" '$1 == r { print $2; exit }' "$d/.minion-sync" 2> /dev/null || true)
  if [ "$(ws_sum "$f")" != "$last" ]; then ws_backup "$f"; echo "minion: removing $(ws_tilde "$f"); backed up to $(ws_tilde "$ws_bak")" >&2; fi
  rm -f "$f"
  ws_record "$d" "$rel"
}

# ws_obj <file> <out>: copy a JSON object file to <out>, or write {} when the file is missing.
ws_obj() {
  if [ ! -f "$1" ]; then echo '{}' > "$2"; return 0; fi
  jq -e 'type == "object"' "$1" > /dev/null 2>&1 || die "$(ws_tilde "$1"): expected a JSON object"
  cp "$1" "$2"
}
# ws_servers <file> <out>: write the file's mcpServers object to <out> ({} when missing).
ws_servers() {
  if [ ! -f "$1" ]; then echo '{}' > "$2"; return 0; fi
  jq -e 'type == "object" and ((.mcpServers // {}) | type == "object" and all(.[]; type == "object"))' "$1" > /dev/null 2>&1 ||
    die "$(ws_tilde "$1"): expected {\"mcpServers\": {\"<name>\": {...}}}"
  jq '.mcpServers // {}' "$1" > "$2"
}

# ws_toml_servers <toml file>: print the names of the MCP servers a Codex config defines, in any TOML
# form: [mcp_servers.<name>] tables, keys under [mcp_servers], and dotted mcp_servers.<name> keys. An
# inline table assigned to mcp_servers itself prints "*" (every name may be taken).
ws_toml_servers() {
  if [ ! -f "$1" ]; then return 0; fi
  awk '
    # keys(s, seg): split the dotted key at the start of s into seg[1..n]; return n
    function keys(s, seg,   n, c, part) {
      n = 0
      while (1) {
        sub(/^[ \t]+/, "", s); c = substr(s, 1, 1)
        if (c == "\"" || c == "\047") {
          s = substr(s, 2); part = ""
          while (length(s) > 0 && substr(s, 1, 1) != c) {
            if (c == "\"" && substr(s, 1, 1) == "\\") { part = part substr(s, 2, 1); s = substr(s, 3) }
            else { part = part substr(s, 1, 1); s = substr(s, 2) }
          }
          s = substr(s, 2)
        } else {
          if (!match(s, /^[A-Za-z0-9_-]+/)) return n
          part = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
        }
        seg[++n] = part; sub(/^[ \t]+/, "", s)
        if (substr(s, 1, 1) != ".") return n
        s = substr(s, 2)
      }
    }
    /^[ \t]*\[/ { h = $0; sub(/^[ \t]*\[+/, "", h); m = keys(h, seg)
      t = (m >= 1 && seg[1] == "mcp_servers") ? (m == 1 ? "servers" : "server") : "other"
      if (t == "server") print seg[2]; next }
    /^[ \t]*(#|$)/ { next }
    { m = keys($0, seg)
      if (t == "" && m >= 1 && seg[1] == "mcp_servers") print (m >= 2 ? seg[2] : "*")
      else if (t == "servers" && m >= 1) print seg[1] }
  ' "$1" | sort -u
}

# ws_codex <workstream dir>: print .codex/config.toml: codex-config.toml unchanged, followed by [mcp_servers]
# tables from $tmp/mcp for servers Codex supports and codex-config.toml does not already define.
ws_codex() {
  local d=$1 a n why
  if [ -f "$d/codex-config.toml" ]; then cat "$d/codex-config.toml"; fi
  ws_toml_servers "$d/codex-config.toml" | jq -R . | jq -s . > "$tmp/defined"
  if jq -e 'any(.[]; . == "*")' "$tmp/defined" > /dev/null; then
    echo "minion: codex-config.toml defines mcp_servers as an inline table; add Codex MCP servers there" >&2
    return 0
  fi
  cat > "$tmp/servers.jq" <<'JQ'
def bare: test("\\A[A-Za-z0-9_-]+\\z");   # \z: $ also matches before a final newline
def k: if bare then . else tojson end;
def s: tostring | tojson;   # a JSON string is also a TOML basic string
def kind: .type // (if .url then "http" else "stdio" end);
def vars: [.. | strings | select(contains("${"))] | length > 0;
def why($n): if ($n | bare | not) then "Codex accepts only letters, digits, _ and - in server names"
  elif kind == "stdio" then
    (if (.command | type) != "string" then "it has no command"
     elif .args != null and (.args | type) != "array" then "its args are not a list"
     elif vars then "it uses ${...}, which Codex does not expand" else null end)
  elif kind == "http" then
    (if (.url | type) != "string" then "it has no url" elif vars then "it uses ${...}, which Codex does not expand" else null end)
  else "Codex supports only stdio and HTTP servers, not \(kind)" end;
def table($n; $name; $o): if ($o | type) == "object" and ($o | length) > 0
  then "\n\n[mcp_servers.\($n | k).\($name)]\n" + ($o | to_entries | map("\(.key | k) = \(.value | s)") | join("\n")) else "" end;
.mcpServers | to_entries[] | .key as $n | .value
| if ($defined[0] | any(.[]; . == $n)) then (if $mode == "notes" then "kept\t\($n | k)\t" else empty end)
  elif why($n) != null then (if $mode == "notes" then "skip\t\($n | k)\t\(why($n))" else empty end)
  elif $mode == "notes" then empty
  elif kind == "stdio" then "\n[mcp_servers.\($n | k)]\ncommand = \(.command | s)"
    + (if .args != null then "\nargs = [\(.args | map(s) | join(", "))]" else "" end) + table($n; "env"; .env)
  else "\n[mcp_servers.\($n | k)]\nurl = \(.url | s)" + table($n; "http_headers"; .headers) end
JQ
  jq -r --slurpfile defined "$tmp/defined" --arg mode tables -f "$tmp/servers.jq" "$tmp/mcp" > "$tmp/tables"
  if [ -s "$tmp/tables" ]; then printf '\n# Generated by minion workstream update: MCP servers from mcp.json and the core.\n'; cat "$tmp/tables"; fi
  jq -r --slurpfile defined "$tmp/defined" --arg mode notes -f "$tmp/servers.jq" "$tmp/mcp" |
  while IFS='	' read -r a n why; do
    if [ "$a" = kept ]; then echo "minion: Codex uses the MCP server $n defined in codex-config.toml" >&2
    else echo "minion: MCP server $n is for Claude Code only: $why" >&2; fi
  done
}

# ws_core_check <workstream dir>: warn when AGENTS.md does not start by importing this core's AGENTS.md.
ws_core_check() {
  local first target
  first=$(head -n 1 "$1/AGENTS.md")
  case "$first" in
    @*) ;;
    *) echo "minion: $(ws_tilde "$1/AGENTS.md") does not start with an import of the core; sessions there get no core rules" >&2; return 0 ;;
  esac
  target=$(printf '%s' "${first#@}" | sed 's/\\ / /g')
  # shellcheck disable=SC2088 # a literal ~ on purpose: shown to the user, or matched in a link target
  case "$target" in '~/'*) target="$HOME/${target#'~/'}" ;; /*) ;; *) target="$1/$target" ;; esac
  if [ ! -f "$target" ]; then
    echo "minion: $(ws_tilde "$1/AGENTS.md") imports $(ws_tilde "$target"), which does not exist; sessions there get no core rules" >&2
  elif [ "$(ws_phys "$(dirname "$target")")/$(basename "$target")" != "$root/AGENTS.md" ]; then
    echo "minion: $(ws_tilde "$1/AGENTS.md") imports $(ws_tilde "$target"), not this core's $(ws_tilde "$root/AGENTS.md")" >&2
  fi
}

ws_update_one() {
  local name=$1 d size f
  d=$(ws_phys "$ws_root/$name")
  ws_real_dirs "$d"
  ws_lock "$d"
  ws_core_check "$d"
  if [ -L "$d/CLAUDE.md" ] && [ ! -e "$d/CLAUDE.md" ]; then
    echo "minion: $(ws_tilde "$d/CLAUDE.md") points to $(readlink "$d/CLAUDE.md"), which does not exist; sessions there get no rules" >&2
  elif [ ! -f "$d/CLAUDE.md" ]; then printf '@AGENTS.md\n' > "$d/CLAUDE.md"; echo "minion: restored $(ws_tilde "$d/CLAUDE.md")" >&2; fi
  ws_seen "$d/AGENTS.md"
  { printf '<!-- Generated by minion workstream update from AGENTS.md. Edit AGENTS.md, then run update. -->\n\n'; ws_flatten "$d/AGENTS.md" 1; } > "$tmp/rules"
  ws_write "$d" AGENTS.override.md "$tmp/rules"
  size=$(wc -c < "$tmp/rules" | tr -d ' ')
  if [ "$size" -gt 32768 ]; then
    echo "minion: $(ws_tilde "$d/AGENTS.override.md") is over 32 KiB; Codex reads only the first 32 KiB unless you increase project_doc_max_bytes" >&2
  fi
  ws_obj "$root/.claude/settings.json" "$tmp/core-settings"; ws_obj "$d/claude-settings.json" "$tmp/ws-settings"
  ws_servers "$root/.mcp.json" "$tmp/core-mcp"; ws_servers "$d/mcp.json" "$tmp/ws-mcp"
  jq -n --slurpfile c "$tmp/core-mcp" --slurpfile w "$tmp/ws-mcp" '{mcpServers: ($c[0] + $w[0])}' > "$tmp/mcp"
  # Merge workstream settings over the core's: objects merge; arrays and other values are replaced.
  # Add MINION_WORKSTREAM and approval for the servers in .mcp.json, effective once the folder is trusted.
  # Add the core's SessionStart hook after any the settings define (AGENTS.md rule 7). Drop the core's own entry
  # for it, which runs the hook for core sessions and would find no hooks/ folder in the workstream.
  jq -n --slurpfile c "$tmp/core-settings" --slurpfile w "$tmp/ws-settings" --slurpfile m "$tmp/mcp" --arg name "$name" \
    --arg hook "$(ws_hook claude "$d")" '
    ($m[0].mcpServers | keys) as $servers
    | ($c[0] | if (.hooks.SessionStart? | type) == "array"
        then .hooks.SessionStart |= map(select(tostring | contains("hooks/session-start.sh") | not)) else . end) as $core
    | ($core * $w[0]) | .env = ((.env // {}) + {MINION_WORKSTREAM: $name})
    | if ((.hooks // {}) | type) == "object" and ((.hooks.SessionStart // []) | type) == "array"
      then .hooks.SessionStart = ((.hooks.SessionStart // []) + [{hooks: [{type: "command", command: $hook}]}]) else . end
    | if ($servers | length) > 0 then .enabledMcpjsonServers = (((.enabledMcpjsonServers // []) + $servers) | unique) else . end' > "$tmp/settings"
  if ! grep -qF session-start.sh "$tmp/settings"; then
    echo "minion: $(ws_tilde "$d/claude-settings.json"): hooks.SessionStart is not a list, so Claude Code gets no corrections hook (rule 7)" >&2
  fi
  ws_write "$d" .claude/settings.json "$tmp/settings"
  ws_write "$d" .mcp.json "$tmp/mcp"
  ws_codex "$d" > "$tmp/codex"
  if [ -s "$tmp/codex" ]; then ws_write "$d" .codex/config.toml "$tmp/codex"; else ws_drop "$d" .codex/config.toml; fi
  # Codex reads project hooks from .codex/hooks.json as well as config.toml, so the hook never touches codex-config.toml.
  if [ ! -f "$d/.codex/hooks.json" ]; then
    echo "minion: Codex runs the minion SessionStart hook in $(ws_tilde "$d") only after you trust the folder and the hook once: run /hooks in Codex" >&2
  fi
  jq -n --arg hook "$(ws_hook codex "$d")" '{hooks: {SessionStart: [{hooks: [{type: "command", command: $hook}]}]}}' > "$tmp/codex-hooks"
  ws_write "$d" .codex/hooks.json "$tmp/codex-hooks"
  ws_link_all "$d" "$d"
  for f in "$d"/skills/* "$d"/agents/* "$d"/commands/*; do
    if [ -L "$f" ] && [ ! -e "$f" ]; then echo "minion: $(ws_tilde "$f") points to $(readlink "$f"), which does not exist" >&2; fi
  done
  ws_unlock
  echo "updated $(ws_tilde "$d")" >&2
  ws_overrides "$name" >&2
}

# ws_user_layer: list user-layer items that load in every folder, one "<kind>\t<file>\t<detail>" line per item.
# Include rules, skills, subagents, commands, hooks, permissions, enabled plugins and MCP servers.
# Leave out login, memory and other settings.
ws_cc() { echo "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"; }
ws_cj() { if [ -n "${CLAUDE_CONFIG_DIR:-}" ]; then echo "$CLAUDE_CONFIG_DIR/.claude.json"; else echo "$HOME/.claude.json"; fi; }
ws_cx() { echo "${CODEX_HOME:-$HOME/.codex}"; }
ws_user_layer() {
  local cc cj cx f
  cc=$(ws_cc); cj=$(ws_cj); cx=$(ws_cx)
  { if [ -s "$cc/CLAUDE.md" ]; then echo "$cc/CLAUDE.md"; fi
    if [ -s "$cx/AGENTS.override.md" ]; then echo "$cx/AGENTS.override.md"; elif [ -s "$cx/AGENTS.md" ]; then echo "$cx/AGENTS.md"; fi
    if [ -d "$cc/rules" ]; then find -L "$cc/rules" -type f -name '*.md' 2> /dev/null | sort; fi
  } | while IFS= read -r f; do printf 'rules\t%s\t\n' "$f"; done
  for f in "$cc"/skills/* "$HOME"/.agents/skills/* "$cx"/skills/*; do
    if [ -e "$f" ] || [ -L "$f" ]; then printf 'skill\t%s\t\n' "$f"; fi
  done
  for f in "$cc"/agents/*; do if [ -e "$f" ] || [ -L "$f" ]; then printf 'agent\t%s\t\n' "$f"; fi; done
  for f in "$cc"/commands/*; do if [ -e "$f" ] || [ -L "$f" ]; then printf 'command\t%s\t\n' "$f"; fi; done
  if [ -f "$cc/settings.json" ]; then
    jq -r --arg f "$cc/settings.json" '
      (if (.hooks // {}) | length > 0 then "hooks\t\($f)\t" else empty end),
      (if (.permissions // {}) | length > 0 then "permissions\t\($f)\t" else empty end),
      ((.enabledPlugins // {}) | to_entries[] | select(.value == true) | "plugin\t\($f)\t\(.key)")' "$cc/settings.json" 2> /dev/null || true
  fi
  if [ -f "$cj" ]; then jq -r --arg f "$cj" '(.mcpServers // {}) | keys[] | "mcp\t\($f)\t\(.)"' "$cj" 2> /dev/null || true; fi
  ws_toml_servers "$cx/config.toml" | while IFS= read -r f; do
    if [ "$f" = '*' ]; then f='(an inline mcp_servers table)'; fi
    printf 'codex-mcp\t%s\t%s\n' "$cx/config.toml" "$f"
  done
}
ws_report() {
  if [ ! -s "$1" ]; then return 0; fi
  echo "minion: these user-layer items load in every folder, including the core folder:" >&2
  # Skills, subagents and commands are counted per folder: a user layer can hold dozens.
  awk -F'\t' -v h="$HOME" '
    function short(p) { return index(p, h "/") == 1 ? "~/" substr(p, length(h) + 2) : p }
    $1 == "skill" || $1 == "agent" || $1 == "command" {
      d = $2; sub(/\/[^\/]*$/, "", d); k = $1 "s"; if (k == "agents") k = "subagents"
      if (!((k, d) in n)) { order[++m] = k SUBSEP d } n[k, d]++; next }
    { k = $1; if (k == "mcp") k = "MCP server"; else if (k == "codex-mcp") k = "Codex MCP server"
      printf "  %-17s %s%s\n", k, short($2), ($3 != "" ? ": " $3 : "") }
    END { for (i = 1; i <= m; i++) { split(order[i], p, SUBSEP); printf "  %-17s %s/ (%d)\n", p[1], short(p[2]), n[p[1], p[2]] } }
  ' "$1" >&2
  echo "  To move them into a workstream, ask your agent; see \"Moving your existing setup into a workstream\" in $(ws_tilde "$root/README.md")" >&2
}

ws_new() {
  local name='' git=0 a d
  ws_need_jq
  for a in "$@"; do
    case "$a" in --git) git=1 ;; -*) ws_usage; exit 2 ;; *) [ -z "$name" ] || { ws_usage; exit 2; }; name=$a ;; esac
  done
  if [ -z "$name" ]; then
    ws_interactive || die "provide a workstream name: minion workstream new <name>"
    printf 'Workstream name [personal]: ' >&2
    read -r name || name=''
    name=${name:-personal}
  fi
  ws_valid "$name" || die "$name: use lowercase letters, digits and hyphens; start with a letter or digit"
  case "$name" in core|none) die "$name is reserved: minion workstream whoami uses it for folders outside any workstream" ;; esac
  d="$ws_root/$name"
  [ ! -e "$d" ] && [ ! -L "$d" ] || die "$(ws_tilde "$d") already exists; to regenerate its files, run: minion workstream update $name"
  ws_tmp
  mkdir -p "$d/skills" "$d/sessions" || die "cannot create $(ws_tilde "$d")"
  if printf '%s\n' "$root$ws_root" | LC_ALL=C grep -q '[^A-Za-z0-9._/~ -]'; then
    echo "minion: $(ws_tilde "$root") or $(ws_tilde "$ws_root") contains characters other than letters, digits, spaces and ._-~/; Claude Code may not read imports from these paths" >&2
  fi
  printf '@%s\n\n# %s\n' "$(ws_import "$root/AGENTS.md")" "$name" > "$d/AGENTS.md"
  printf '@AGENTS.md\n' > "$d/CLAUDE.md"
  # Settings and MCP servers can contain tokens, so only you can read these files.
  (umask 077
   echo '{}' > "$d/claude-settings.json"
   printf '{\n  "mcpServers": {}\n}\n' > "$d/mcp.json"
   printf '# Codex settings for this workstream (TOML). minion workstream update copies them to .codex/config.toml.\n' > "$d/codex-config.toml")
  printf '# Generated by minion workstream update\nAGENTS.override.md\n.claude/\n.mcp.json\n.agents/\n.codex/\n.minion-sync\n.minion-lock/\n# MCP servers often hold tokens\nmcp.json\ncodex-config.toml\n' > "$d/.gitignore"
  if [ "$git" = 1 ]; then git -C "$d" init -q; fi
  ws_link_core
  ws_update_one "$name"
  ws_user_layer > "$tmp/found"; ws_report "$tmp/found"
  cat >&2 <<EOF
created $(ws_tilde "$d")
  AGENTS.md             rules that differ from the core; to override core rule N, end the line with: overrides rule N
  claude-settings.json  Claude Code settings; mcp.json: MCP servers; codex-config.toml: Codex settings; skills/: skills
after making changes, run: minion workstream update $name
start a session: cd $(ws_tilde "$d") && claude   (or codex)
  Claude Code asks once for permission to load the core rules imported by AGENTS.md. Answer yes.
  If Codex does not ask you to trust the folder, use /permissions to trust it.
EOF
}

ws_update() {
  local names n
  ws_need_jq
  case "${1:-}" in -*) ws_usage; exit 2 ;; esac
  [ $# -le 1 ] || { ws_usage; exit 2; }
  if [ $# -eq 1 ]; then
    ws_valid "$1" && [ -f "$ws_root/$1/AGENTS.md" ] || die "no such workstream: $1"
    names=$1
  else names=$(ws_list); fi
  ws_tmp
  ws_link_core
  for n in $names; do ws_update_one "$n"; done
  if [ -z "$names" ]; then echo "minion: no workstreams yet; create one with: minion workstream new" >&2; fi
  ws_user_layer > "$tmp/found"; ws_report "$tmp/found"
}

# ws_whoami: print the session's workstream: MINION_WORKSTREAM (which update puts in the Claude Code
# settings), else the workstream folder this directory is in; "core" in the core folder. Exit 1 for
# neither, 2 if MINION_WORKSTREAM names a workstream that does not exist.
ws_whoami() {
  local n p r
  ws_tmp
  if [ -n "${MINION_WORKSTREAM:-}" ]; then
    n=$MINION_WORKSTREAM
    ws_valid "$n" && [ -f "$ws_root/$n/AGENTS.md" ] || { echo "minion: MINION_WORKSTREAM names a workstream that does not exist: $n" >&2; exit 2; }
    echo "$n"; echo "  folder: $(ws_tilde "$ws_root/$n")" >&2; ws_overrides "$n" >&2; return 0
  fi
  p=$(pwd -P)
  if [ -d "$ws_root" ]; then
    r=$(ws_phys "$ws_root")
    case "$p/" in
      "$r"/*/*) n=${p#"$r"/}; n=${n%%/*}
        if ws_valid "$n" && [ -f "$r/$n/AGENTS.md" ]; then echo "$n"; echo "  folder: $(ws_tilde "$r/$n")" >&2; ws_overrides "$n" >&2; return 0; fi ;;
    esac
  fi
  case "$p/" in "$root"/*) echo core; echo "  folder: $(ws_tilde "$root")" >&2; return 0 ;; esac
  echo none
  echo "  this folder is outside all workstreams: sessions here load only your user layer" >&2
  exit 1
}

ws_main() {
  case "${1:-}" in
    new) shift; ws_new "$@" ;;
    update) shift; ws_update "$@" ;;
    whoami) shift; [ $# -eq 0 ] || { ws_usage; exit 2; }; ws_whoami ;;
    *) ws_usage; if [ -d "$ws_root" ] && [ -n "$(ws_list)" ]; then echo "workstreams: $(ws_list | tr '\n' ' ')" >&2; fi; exit 2 ;;
  esac
}
