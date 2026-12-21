#!/usr/bin/env bash
# Tests for bin/minion. Run: bash tests/test_minion.sh
set -u
src="$(cd "$(dirname "$0")/.." && pwd)"
# A failed mktemp must stop the test: an empty $work would point the cleanup at the current directory.
work=$(mktemp -d "${TMPDIR:-/tmp}/minion-test.XXXXXX") && [ -n "$work" ] && work=$(cd "$work" && pwd -P) || { echo "cannot create a temporary directory"; exit 1; }
trap 'rm -rf "$work"' EXIT
fails=0
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
commit() { git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@t commit -qm "${2:-x}"; }

# Copy the repo and use a lock pointing to two local source repos.
mkdir -p "$work/core/bin" "$work/core/skills"
cp "$src/bin/minion" "$work/core/bin/"; cp -R "$src/lib" "$work/core/"
minion="$work/core/bin/minion"
mkdir -p "$work/a/skills/one" "$work/a/skills/two" "$work/a/skills/drop" "$work/a/misc/three"
for s in one two drop; do printf -- '---\nname: %s\n---\n' "$s" > "$work/a/skills/$s/SKILL.md"; done
printf -- '---\nname: three\n---\n' > "$work/a/misc/three/SKILL.md"
printf 'MIT a\n' > "$work/a/LICENSE"
printf 'own license\n' > "$work/a/skills/two/LICENSE.txt"
git -C "$work/a" init -q && commit "$work/a"
mkdir -p "$work/b"
printf -- '---\nname: b\n---\n' > "$work/b/SKILL.md"
git -C "$work/b" init -q && commit "$work/b"
a1=$(git -C "$work/a" rev-parse HEAD); b1=$(git -C "$work/b" rev-parse HEAD)
lockfile() { printf '# comment\n\n   \n  # indented\n%s  %s  skills/* !skills/drop\n%s  %s  .\n' "$work/a" "$1" "$work/b" "$2" > "$work/core/skills/third-party.lock"; }
lockfile "$a1" "$b1"

# init: create the directory once and leave existing contents unchanged on later runs.
export MINION_HOME="$work/home"
out=$("$minion" init); [ "$out" = "created $work/home/workstreams" ] || fail "init-create: $out"
echo keep > "$work/home/workstreams/mine"
out=$("$minion" init); [ "$out" = "$work/home/workstreams already exists" ] || fail "init-again: $out"
[ "$(cat "$work/home/workstreams/mine")" = keep ] || fail "init-kept"

# install: select by glob, exclude by !glob, name a root skill after its repo, and add the nearest license.
out=$("$minion" skills install) || fail "install exited with a nonzero status: $out"
tp="$work/core/skills/third-party"
[ "$(ls "$tp" | tr '\n' ' ')" = 'b one two ' ] || fail "install-set: $(ls "$tp" | tr '\n' ' ')"
[ "$(cat "$tp/one/LICENSE")" = 'MIT a' ] || fail "license-nearest"
[ ! -e "$tp/two/LICENSE" ] && [ "$(cat "$tp/two/LICENSE.txt")" = 'own license' ] || fail "license-own-kept"
[ ! -e "$tp/b/.git" ] || fail "no-git-dir"
grep -qx "one $work/a $a1" "$tp/.sources" || fail "sources-recorded"
cmp -s "$work/core/skills/third-party.lock" "$tp/.lock" || fail "lock-recorded"
# The core folder links each installed skill into .claude/skills and .agents/skills.
[ "$(readlink "$work/core/.claude/skills/one")" = "$tp/one" ] && [ "$(readlink "$work/core/.agents/skills/b")" = "$tp/b" ] || fail "install-core-links"
# A link that cannot be made does not undo the install, and leaves no lock behind; skills link retries it.
rm -rf "$work/core/.claude/skills" && echo file > "$work/core/.claude/skills"
out=$("$minion" skills install 2>&1) || fail "link-failure-fails-install: $out"
case "$out" in *"minion skills link"*) ;; *) fail "link-failure-note: $out" ;; esac
[ ! -e "$work/core/.minion-lock" ] || fail "link-failure-left-a-lock"
rm "$work/core/.claude/skills"; "$minion" skills link && [ "$(readlink "$work/core/.claude/skills/one")" = "$tp/one" ] || fail "skills-link"
# A stale link that cannot be removed (read-only folder) is reported the same way.
ln -s /nowhere "$work/core/.claude/skills/stale"; chmod 555 "$work/core/.claude/skills"
out=$("$minion" skills install 2>&1); rc=$?; chmod 755 "$work/core/.claude/skills"
[ "$rc" = 0 ] && case "$out" in *"cannot remove"*"minion skills link"*) true ;; *) false ;; esac || fail "stale-link-failure: $rc $out"
rm "$work/core/.claude/skills/stale"

# A failed fetch leaves installed skills unchanged.
lockfile 0000000000000000000000000000000000000000 "$b1"
"$minion" skills install > /dev/null 2>&1 && fail "bad-commit: accepted"
[ -f "$tp/one/SKILL.md" ] || fail "bad-commit: old skills are missing"

# A pattern with no matches stops installation.
printf '%s  %s  skills/one skills/typo\n' "$work/a" "$a1" > "$work/core/skills/third-party.lock"
"$minion" skills install > /dev/null 2>&1 && fail "pattern-matches-nothing: accepted"

# Two skills with the same name stop installation.
mkdir -p "$work/a/misc/one" && printf -- '---\nname: one\n---\n' > "$work/a/misc/one/SKILL.md" && commit "$work/a"
printf '%s  %s  skills/one misc/one\n' "$work/a" "$(git -C "$work/a" rev-parse HEAD)" > "$work/core/skills/third-party.lock"
"$minion" skills install > /dev/null 2>&1 && fail "duplicate-name: accepted"

# update: use each source's latest commit and keep comments.
lockfile "$a1" "$b1"
echo more >> "$work/b/SKILL.md" && commit "$work/b"
b2=$(git -C "$work/b" rev-parse HEAD)
out=$("$minion" skills update) || fail "update exited with a nonzero status: $out"
grep -q "  $b2  \.$" "$work/core/skills/third-party.lock" || fail "update-moved"
head -1 "$work/core/skills/third-party.lock" | grep -qx '# comment' || fail "update-kept-comment"
grep -qx '  # indented' "$work/core/skills/third-party.lock" && grep -qx '   ' "$work/core/skills/third-party.lock" || fail "update-kept-blank-lines"
grep -q more "$tp/b/SKILL.md" || fail "update-installed"

# update: keep the last line even without a newline; restore the old lock if installation fails.
printf '%s  %s  .' "$work/b" "$b2" > "$work/core/skills/third-party.lock"
"$minion" skills update > /dev/null || fail "update-no-newline exited with a nonzero status"
grep -q "  $b2  \.$" "$work/core/skills/third-party.lock" || fail "update-no-newline: last line is missing"
printf '%s  %s  nothing-matches\n' "$work/b" "$b2" > "$work/core/skills/third-party.lock"
cp "$work/core/skills/third-party.lock" "$work/lock.before"
"$minion" skills update > /dev/null 2>&1 && fail "update-bad: accepted"
cmp -s "$work/lock.before" "$work/core/skills/third-party.lock" || fail "update-bad: lock changed"

# A copy failure during the update leaves the lock and skills unchanged.
lockfile "$a1" "$b1"; "$minion" skills install > /dev/null
echo more >> "$work/a/skills/one/SKILL.md" && commit "$work/a"
cp "$work/core/skills/third-party.lock" "$work/lock.before"
mkdir -p "$work/badcp"
printf '#!/bin/sh\ncase "$*" in *skills/one*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v cp)" > "$work/badcp/cp"; chmod +x "$work/badcp/cp"
PATH="$work/badcp:$PATH" "$minion" skills update > /dev/null 2>&1 && fail "update-cp-fails: accepted"
cmp -s "$work/lock.before" "$work/core/skills/third-party.lock" || fail "update-cp-fails: lock changed"
[ -f "$tp/one/SKILL.md" ] && ! grep -q more "$tp/one/SKILL.md" || fail "update-cp-fails: skills changed"
[ ! -e "$tp.new" ] && [ ! -e "$tp.old" ] || fail "update-cp-fails: left a temporary directory"
a1=$(git -C "$work/a" rev-parse HEAD)

# The next install recovers an interrupted swap when only skills/third-party.old remains.
lockfile "$a1" "$b1"
mv "$tp" "$tp.old"
"$minion" skills install > /dev/null || fail "recover exited with a nonzero status"
[ -f "$tp/one/SKILL.md" ] && [ ! -e "$tp.old" ] || fail "recover"

# minion finds its repo through both absolute and relative symlinks.
ln -s "$minion" "$work/linked"
(cd "$work" && ln -s core/bin/minion rel)
rm -rf "$tp"
"$work/linked" skills install > /dev/null && [ -f "$tp/one/SKILL.md" ] || fail "symlinked-absolute"
rm -rf "$tp"
(cd / && "$work/rel" skills install > /dev/null) && [ -f "$tp/one/SKILL.md" ] || fail "symlinked-relative"

[ "$fails" -eq 0 ] && echo "ok" || { echo "failed tests: $fails"; exit 1; }
