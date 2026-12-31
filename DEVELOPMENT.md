# Developing MinionAIOS

Settings for work on the MinionAIOS repo itself. Claude Code loads this file through `CLAUDE.md`; `.codex/config.toml` points Codex to it once the human trusts the repo. A workstream imports only `AGENTS.md`, so nothing here reaches a workstream.

## Agent skills

### Issue tracker

Issues and specs live in MinionAIOS's GitHub Issues, through the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

The five default triage labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: decisions are recorded in `decision.md` at the repo root, with no `docs/adr/`; `GLOSSARY.md` is created when the first term is resolved. See `docs/agents/domain.md`.
