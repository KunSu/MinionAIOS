# MinionAIOS

MinionAIOS is a base layer for working with AI coding agents (Claude Code and Codex). It is still under development. The plan is for this repo to provide default rules and install a default set of skills from their own repos. Your own preferences will live in private workstreams under `~/.minion/workstreams/`; each workstream will inherit these defaults and change only what it needs. No rule is enforced: a workstream can override any of them.

## Install

```sh
git clone <this repo> ~/MinionAIOS
bash ~/MinionAIOS/install.sh
```
