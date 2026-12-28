---
name: promote-correction
description: Promote a recurring correction to the MinionAIOS core. Use when another user would hit the same problem (core rule 7), or when the user asks to promote a correction.
metadata:
  version: 0.1.0
---

## 1. Pick the entry

Take the entry from this session's `corrections.md` (the path SessionStart gave you). If the path is missing or the entry
is unclear, ask. Go on only if it will happen again and another user would hit it. If it affects only this user, choose
the level as in step 2, show the proposed change, write it in the workstream only after an explicit yes, and set the
entry's status to `fixed`.

## 2. Choose the level

Follow rule 7's order: architecture, then environment, then a rule. Say in one sentence why each higher level does not work.
Done when the entry's fix names the level, the place and the change.

## 3. Draft

Clone https://github.com/KunSu/MinionAIOS into a new `mktemp -d` folder and create a branch. After cloning, work there inside a
sandbox that can write only to that folder and temporary folders until you show the user the draft in step 4, if the
harness offers one; tell the user if it does not.
Follow the clone's AGENTS.md; build an architecture or environment fix with the `tdd` skill. Commit on the branch; the
commit stays in the clone.
Done when every `tests/test_*.sh` (with a temporary HOME) and `bin/minion check` pass on that commit.

## 4. Review and ask

Review the branch against `main` with the `code-review` skill (mattpocock/skills), giving it the entry as the spec; fix
what it finds by amending the commit and rerun step 3's checks. Write the pull request body with the
`pr` skill. Show the user the entry, the level, the diff, the commit message, the pull request body and the results, with
private and company details kept out. Ask for an explicit yes to push and open a draft pull request, and to fork the repo
if needed (a fork is a public repo on the user's account). A yes covers exactly what you showed. On no, note it in the entry and stop.

## 5. Publish

Fork if approved, push, open the draft pull request against `KunSu/MinionAIOS` with the body you showed, and set the entry's status to
`promoted` with its link.
