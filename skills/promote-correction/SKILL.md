---
name: promote-correction
description: Promote a recurring correction from corrections.md into the user's workstream, then, if every MinionAIOS user would hit it, to the core as a draft pull request. Use after recording a correction that will happen again, or when the user asks to fix or promote a correction.
metadata:
  version: 0.1.0
---

## 1. Pick the entry

List the `open` entries whose "will it happen again" is yes: this session's `corrections.md` (the path SessionStart gave
you) and every `sessions/*/corrections.md` beside it. Ask the user which one to fix. Done when one entry is chosen.

## 2. Choose the level

Follow rule 7's order: architecture, then environment, then a rule. Say in one sentence why each higher level does not work.
Done when the entry's fix names the level, the place and the change.

## 3. Fix it in the workstream

Make the change in the workstream the session runs in; in the core, ask which workstream under `~/.minion/workstreams/`.
Show the change and write it after an explicit yes; build an architecture or environment fix with the `tdd` skill.
Run `minion workstream update` so sessions pick it up. If the workstream is a git repo, show the commit and commit
after an explicit yes. Done when the entry's status is `fixed`, with the commit if there is one.

## 4. Decide whether it is shared

A correction is shared when every MinionAIOS user would hit it, whatever their workstream. Say in one sentence whether
this one is and why. If it is personal, stop here. If it is shared, ask whether to propose it to the core; on no, stop.

## 5. Draft

Clone https://github.com/KunSu/MinionAIOS into a new `mktemp -d` folder and create a branch. After cloning, work there inside a
sandbox that can write only to that folder and temporary folders until you show the user the draft in step 6, if the
harness offers one; tell the user if it does not.
Follow the clone's AGENTS.md and DEVELOPMENT.md; build an architecture or environment fix with the `tdd` skill. Commit on the branch; the
commit stays in the clone.
Done when every `tests/test_*.sh` (with a temporary HOME) and `bin/minion check` pass on that commit.

## 6. Review and ask

Review the branch against `main` with the `code-review` skill (mattpocock/skills), giving it the entry as the spec; fix
what it finds by amending the commit and rerun step 5's checks. Write the pull request body with the
`pr` skill. Show the user the entry, the level, the diff, the commit message, the pull request body and the results, with
private and company details kept out. Ask for an explicit yes to push and open a draft pull request, and to fork the repo
if needed (a fork is a public repo on the user's account). A yes covers exactly what you showed. On no, note it in the entry and stop.

## 7. Publish

Fork if approved, push, open the draft pull request against `KunSu/MinionAIOS` with the body you showed, and set the entry's status to
`promoted` with its link. The workstream fix stays until the pull request is merged; then offer to remove it.
