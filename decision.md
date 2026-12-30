# decision.md

This file records decisions that have been discussed and settled. Check it before asking questions.

## 2026-12-17

- Store corrections.md at `sessions/<date>-<claude|codex>-<session-id>/corrections.md`. Get the session id from the SessionStart hook.
- Install humanizer from `blader/humanizer`.
- Override notices: each workstream states in AGENTS.md which core rules it overrides. minion prints them at startup. Do not compare headings automatically.
- Codex's `config.toml`: no merging in the first version. Use the workstream's file if it has one; otherwise, leave it empty.
- The first core checks: run gitleaks, check that `CLAUDE.md` contains `@AGENTS.md`, and run shellcheck. If shellcheck is missing, show `brew install shellcheck`.
- The LICENSE copyright holder is `MinionAIOS contributors`.
- Put decision.md in the project root. Check it before asking questions. If the assumptions have changed, you can ask again, but explain why.

## 2026-12-19

- install.sh installs everything in one run. First, list what the machine is missing and explain in one sentence per item why it is needed. Ask for confirmation once, with no further prompts. Install shellcheck through Homebrew together with jq and gitleaks, without a separate prompt.
- Put `minion` on PATH: make `~/.local/bin/minion` a symlink to `bin/minion`. If it is not on PATH, print instructions for adding it. Do not edit shell configuration files.
- If another program already uses `~/.local/bin/minion`, install.sh states in its plan that it will replace it. After the user agrees, rename the existing file to `minion.backup-<time>` and keep it. MinionAIOS uses only its own `bin/minion`.
- Write harness scripts in shell, with TypeScript as the second choice. Do not use Python. Before using TypeScript, explain why it is needed and which runtime it will use, then wait for approval. This is rule 4 in AGENTS.md. In the fifth commit, make `minion check` report an error if any git-tracked file has a `.py` extension. Third-party skills are not tracked in git, so this does not affect them.
- Use plain bash scripts named `tests/test_*.sh` for tests. Do not use bats.
- Install third-party skills in `skills/third-party/`, which gitignore excludes. Record their sources and pinned commits in `skills/third-party.lock`:
  - mattpocock/skills: install all 27 skills in the engineering and productivity categories. Skip in-progress and misc. Accept that Matt's `code-review` overrides Claude Code's built-in `/code-review`.
  - anthropics/skills: skip doc-coauthoring, skill-creator, web-artifacts-builder, claude-api (it would override the copy built into Claude Code and updated with each release), academy-guide, and discernment-nudge.
  - pstack: install in-your-own-words, ketchup, and sharpen. ketchup borrows bro's tone, so install bro too. Skip create-verification-skill in the first version: its path is hardcoded to `.cursor/skills/`, and it also depends on maintain-verification-skill.
  - humanizer: install `skills/humanizer` from `blader/humanizer`.

## 2026-12-20

- A workstream is a directory. A session uses the rules, skills, settings, and MCP servers of the directory where it starts. Starting in the MinionAIOS directory loads only the core layer. Starting in `~/.minion/workstreams/<name>/` loads the core layer and that workstream. In the CLI, desktop app, and Remote Control, choose a workstream by choosing its directory. No launcher or environment variables are needed. This decision replaces the earlier plan to give each workstream its own configuration directory and launch it with `CLAUDE_CONFIG_DIR` and `CODEX_HOME`.
- Do not separate login or memory by workstream. All directories share one login, including settings related to the login method and the list of trusted directories. Each tool continues to store memory as it normally does. Bedrock support is not required.
- The user layer (`~/.claude`, `~/.claude.json`, `~/.codex`, and `~/.agents`) holds only login, memory, and settings that must live at the user level. Other content there loads in every directory, so `minion workstream update` lists any rules, skills, hooks, permissions, enabled plugins, or MCP servers it finds.
- Use `minion workstream new|update|whoami`. Remove `run` and `use`. update writes the differences between the core layer and the workstream into the workstream directory: `AGENTS.override.md` for Codex to read (with all imports expanded), `.claude/settings.json` (merging core and workstream settings, with workstream settings taking precedence), `.mcp.json`, `.codex/config.toml` (copying `codex-config.toml` as written, then adding stdio and HTTP servers from `mcp.json`), and skill links. Run update after changing a workstream or updating the core layer.
- Claude Code reads rules through imports. The workstream's `CLAUDE.md` contains `@AGENTS.md`, and the first line of `AGENTS.md` imports the core layer. The core layer is outside the directory, so you must approve loading it once when you first start Claude Code from the terminal in each workstream directory. Until then, the desktop app and `claude -p` will not load the core rules. Providing only `AGENTS.md` does not work: when Claude Code reads `AGENTS.md` directly, it does not show an approval dialog for imports outside the directory, so the core rules never load.
- update sets `enabledMcpjsonServers` in `.claude/settings.json` to preapprove the MCP servers it writes. This takes effect once the directory is trusted.
- Print override notices in the terminal when update runs. This replaces the 2026-12-17 decision to print them at minion startup, because the new approach has no separate startup step.
- `minion workstream new` and `update` only list the rules, skills, subagents, commands, hooks, permissions, enabled plugins, and MCP servers in the user layer. minion does not modify the user layer or migrate it automatically. To migrate, follow "Moving your existing setup into a workstream" in README.md manually, or ask an agent to follow it. Automatic migration would need to handle symlinks, frontmatter, relative imports, the directory layout used by `npx skills`, and files written back by running sessions. That code would be hard to review, and mistakes would be costly. This replaces the automatic migration plan from earlier the same day. Do not write a skill to guide migration for now. Keep the system simple and manageable. Before update overwrites generated files that were edited manually, it backs them up to `~/Downloads/minion-backup-<date>-<time>/`.
- Codex loads `.codex/config.toml` only from trusted directories. If a directory is not a git repo, Codex may not ask to trust it. Use `/permissions` to trust the directory in that case. This has not been tested yet.
- For now, there is no guarantee that a session started in a repo inside a workstream loads all configuration. Claude Code loads the workstream's rules and MCP servers, but its skill search stops at the repo's git root, and it does not load the workstream's settings. By default, Codex reads configuration from either the repo or the workstream, not both.
- Cloud sessions are not supported for now.
- Put the user guide in README.md, in English for readers without a technical background. Keep README.html out of the repo for now. Put manual migration instructions in "Moving your existing setup into a workstream" in README.md.
- Do not create a git repo for a workstream by default. Create one only when the user runs `minion workstream new <name> --git`.
- install.sh does not create a workstream or modify `~/.claude` or `~/.codex`. After installation, prompt the user to run `minion workstream new`. This replaces the earlier plan to create the first workstream in minion init. It was later replaced by the installation decision on 2026-12-21.
- Do not switch workstreams after a session starts. To switch, end the current session and use `/handoff` to hand over the work, then start a new session in another directory. `/handoff` uses the handoff skill from mattpocock/skills, installed by install.sh.
- MCP servers often contain tokens, so the workstream's `mcp.json`, `codex-config.toml`, and the configuration generated by update are readable only by the user. Also add `mcp.json` and `codex-config.toml` to `.gitignore`.
- A workstream cannot be named `core` or `none`. These names are already used in the output of `minion workstream whoami`.
- User-layer subagents (`~/.claude/agents`) and commands (`~/.claude/commands`) also belong in their respective workstreams. update links the workstream's `agents/` and `commands/` to `.claude/agents/` and `.claude/commands/`, respectively.

## 2026-12-21

- Rename `minion workstream sync` to `minion workstream update` to use a term users understand more easily.
- Change the override marker from the earlier Chinese phrase to `overrides rule N` so the code uses English consistently.
- install.sh creates the first workstream, `personal`, as part of the same confirmation. New users only need to clone, install, enter the directory, and start an agent. This replaces the 2026-12-20 decision that install.sh does not create a workstream.
- Write README.md in English for readers without a technical background. Start with the fewest steps needed to get going. Give commands one at a time, ready to paste.
- If an MCP server name in `mcp.json` contains characters other than English letters, digits, `_`, or `-`, write it only to Claude Code's configuration. Omit it from Codex's configuration and print the reason.
- Keep `codex-config.toml` out of git too, because its MCP servers may contain tokens. Make the file readable only by the user, just like `mcp.json`.
- Keep the illustrated guide at `docs/README.html` as one self-contained, generated snapshot with no network requests; leave its generator scripts out of the repo because the repo has no Python. The snapshot is the guide until a planned Next.js site on GitHub Pages replaces it, with a link from README.md. This guide is a different file from the local Chinese spec named README.html excluded by the 2026-12-20 decision.
- Write the guide for people who already use Claude Code or Codex. Use the `personal` workstream with Christmas Tree and New Year sharing one `AGENTS.md` and one `skills/` folder, so readers can see how the same workstream rules and skills serve several projects and both agents.
- Draw the layers from top to bottom as Human; Application UI / CLI; MinionAIOS + Workstreams; Agents Harness: Claude/Codex/Gemini; Model. Show Gemini as a future harness because it is not supported yet.
- Draw Claude Code as a terracotta block, Codex as a gradient cloud, Gemini as a water drop, and minion as a white dome cart. Use original drawings that evoke each product without copying its logo.
- Embed National Park, Young Serif and Red Hat Mono under the SIL Open Font License 1.1, with credits in the file. Embedded fonts let the guide keep its typefaces without network requests.

## 2026-12-22

- Keep `minion check` scoped to the MinionAIOS repo, excluding workstreams and their projects: run gitleaks over the repo's git history, check that `CLAUDE.md` contains the line `@AGENTS.md`, run shellcheck on tracked shell scripts, report an error for every git-tracked `.py` file, exit non-zero if any check fails, and name the install command for any missing tool. This keeps the core checks independent of the projects people use with MinionAIOS and tells users how to install missing tools.
- Run shellcheck at severity `warning`, so errors and warnings fail the check and style notes do not. Add a `# shellcheck disable=` comment with the reason on lines that intentionally show a literal `~` to the user, use a case pattern as a glob, or use variables that `bin/minion` sets before sourcing `lib/workstream.sh`, so each exception is explained in the code.
- Keep the core SessionStart hook in `hooks/session-start.sh`; `minion workstream update` appends it after each workstream's own hooks in `.claude/settings.json` and writes it to `.codex/hooks.json`, which leaves `codex-config.toml` untouched, to tell the agent to use `<workstream>/sessions/<date>-<claude|codex>-<session id>/corrections.md`, with no hook for sessions in the core folder. The hook creates nothing: the agent makes the folder and file at the first correction so sessions without corrections leave no empty folders; resumed sessions keep their folder, and Codex runs the hook only after the user trusts it once with `/hooks`.
- Use six fields in each correction entry: time; what the agent did; how the human corrected the agent; will it happen again; fix (level: architecture, environment or rule; place: core or workstream); status (open, fixed or promoted, with a commit or pull request link), using `templates/corrections.md`. End the entry at "will it happen again" when the answer is no, because one-off mistakes do not need system changes.
- Have `promote-correction` draft the change in a fresh clone on a new branch and show the user the diff, so the proposed core fix can be reviewed locally. Open a pull request only after the user's explicit approval each time, because publishing is an outward action under core rule 3.
- Test the hook's own behavior in `tests/test_hooks.sh`. Keep the tests of how update wires the hook in `tests/test_workstream.sh`, including running both generated command lines, so the wiring is tested where update is tested.
- Have `promote-correction` clone first, then run the rest of its draft-and-check step inside a sandbox that allows writes only to the clone and temporary folders, when the harness offers one. Tell the user when no sandbox is available so they know whether those write restrictions apply.
- Use the installed mattpocock skills in `promote-correction`: `tdd` for the fix, `code-review` with its Standards and Spec review before showing the draft, and `pr` for the pull request body. It commits only in its temporary clone before the review, and shows the commit message and pull request body with the diff, so the user approves exactly what would be published. Keep the skill's `metadata.version` at `0.1.0` and refer to those skills so their workflows do not need to be restated.
- Keep the Codex hook in `.codex/hooks.json`, because Codex reads project hooks only from `.codex/hooks.json` or `config.toml`, not from a subfolder such as `.codex/minion/`.

## 2026-12-24

- Files under docs/proposals/ are low risk: the planning assistant may push and squash merge them directly (approved by Kun on 2026-12-24).
- docs/north-star.md defines the end state that the daily proposals and the weekly review plan toward. Change it only through a PR that Kun approves.

## 2026-12-27

- Ship issues #4 and #5 as one draft pull request with one commit, `feat(minion): add the corrections flow`, closing both; Kun approves the merge. The skill depends on the template and the hook's path, so neither half works alone. This replaces the 2026-12-22 plan to push straight to main.
- Keep the hook announcing the path without creating anything (2026-12-22) and change issue #4's acceptance criteria to match. Creating the file up front would not make the agent write the entry; it would only leave empty folders.
- Give core sessions the same corrections flow as workstreams, replacing "no hook for sessions in the core folder" (2026-12-22): the core's tracked `.claude/settings.json` and `.codex/hooks.json` run the same hook, and both find the checkout the session runs in with `git rev-parse --show-toplevel` when the session starts, so no install path is written down and Claude Code and Codex work the same way. The core's `sessions/` is tracked by git like a workstream's. `minion workstream update` drops the core's entry for the hook when it merges the core's settings into a workstream's, which get their own.
- Write corrections into the checkout the session runs in, worktrees included, so they travel with that session's branch.
- When the hook cannot give the path, it still exits 0 so the session starts, says why in a `systemMessage` that names what MinionAIOS needs and how to fix it, and has the agent tell the user in its first reply. Claude Code shows `systemMessage`; `codex exec` 0.180.0 does not, so the agent's reply is what reaches Codex users.
- Check in `tests/test_rules_load.sh` that Claude Code and Codex run the hook and get the path, in workstreams and in the core, instead of a manual check. Codex runs with `--dangerously-bypass-hook-trust` there, because the test vets the hook and cannot click through `/hooks`.
- Have `promote-correction` fix a recurring correction in the user's workstream first, and propose it to the core only when every MinionAIOS user would hit it, so each user benefits at once and the core gets only shared fixes. Its first step lists the `open` entries of every session in the folder, not just the current one. The hook tells the agent to offer the skill once an entry will happen again, so users find it without knowing its name.
- Keep the picture guide one self-contained page and move it to `docs/index.html`, so the site root no longer returns 404 and the page still makes no network requests. Workstreams get their own nav entry and chapter on that page, and the page adds a corrections section and an install section. `docs/README.html` redirects to it, keeping the anchor, so old links keep working. Kun chose one page over splitting into a home page and a workstreams page.
- Help Google and agent search find MinionAIOS: the page has its own title, description, canonical link, Open Graph tags and JSON-LD; `docs/sitemap.xml` lists it; `docs/llms.txt` summarizes the project for agents. robots.txt and a root llms.txt would have to live at kunsu.github.io itself, which this repo does not serve.

## 2026-12-28

- Record what `tests/test_rules_load.sh` (#7) now checks for Codex, in a git folder and in a plain one, with Codex 0.180.0: before the folder is trusted, Codex reads the core rules through `AGENTS.override.md` but ignores `.codex/config.toml` and starts no workstream MCP server; once trusted, it reads `.codex/config.toml` and has the workstream MCP server. Still not tested: whether Codex asks on its own to trust a folder that is not a git repo. The test writes the trust record directly instead of answering a prompt. The 2026-12-20 note "This has not been tested yet" stays as written; this entry says which part is now tested.
- Keep the core's `sessions/` out of git: `.gitignore` lists `sessions/`. Corrections can hold work or personal details, and the repo is public, so one `git add -A` and a push would put them in its history for good. Core sessions still write corrections into their checkout; the file just stays local. This replaces "The core's `sessions/` is tracked by git like a workstream's" (2026-12-27). Workstreams are unchanged.
- Run `tests/test_rules_load.sh` against the newest Claude Code and Codex once a week, in `.github/workflows/agents-latest.yml`, on Fridays at 9 PM Pacific (cron is UTC, so 10 PM during daylight saving time). CI keeps pinned versions for pull requests; this run catches a release that stops loading the core rules, and opens or updates an issue when it fails. Friday night leaves the weekend for the human to fix it. The test needs no login: it checks which rule files each tool loads, not whether the model follows them.

## 2026-12-29

- CI skips changes that touch only `docs/` (the site and the proposal records): `.github/workflows/ci.yml` lists `docs/**` under `paths-ignore` for pushes to main and for pull requests, on Linux and macOS alike. Between 2026-12-24 and 2026-12-29, 23 of 51 macOS jobs were cancelled after 15 minutes without a runner (GitHub reports a shortage of macOS arm64 runners), and most of those runs changed only proposal text. A change that touches any file outside `docs/` still runs the full CI. Trade-off: a docs-only change gets no gitleaks scan until the next full run, which scans the whole history.
