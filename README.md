# MinionAIOS

MinionAIOS gives Claude Code and Codex the same default rules (`AGENTS.md`) and skills (reusable task instructions) from one Git repo. A workstream is a folder at `~/.minion/workstreams/<name>/` with your own rules, skills, settings and MCP servers (connections to tools) on top of those defaults. Start the agent in that folder to use it.

You need a Mac or Linux computer, with Claude Code or Codex installed and signed in.

## Install

```sh
git clone https://github.com/KunSu/MinionAIOS.git ~/MinionAIOS
```

```sh
bash ~/MinionAIOS/install.sh
```

The installer asks once, may ask for your password, and creates your first workstream, `personal`. If it prints a PATH line, add it to the named file and reopen Terminal.

For users, please open the [visual guide](https://kunsu.github.io/MinionAIOS/) and [how workstreams work](https://kunsu.github.io/MinionAIOS/workstreams.html) in your browser.

## Use

```sh
cd ~/.minion/workstreams/personal
```

```sh
claude
```

Or:

```sh
codex
```

## Customize

Inside your workstream:

| File | Purpose |
| --- | --- |
| `AGENTS.md` | Your rules; ask your agent to override a default rule when you need to. |
| `claude-settings.json` | Claude Code settings |
| `mcp.json` | MCP servers: `{"mcpServers": {...}}` |
| `codex-config.toml` | Codex settings and MCP servers |
| `skills/` | Your skills |
| `agents/` and `commands/` | Claude Code assistants and saved prompts |

`mcp.json` and `codex-config.toml` stay private: only you can read them; git ignores them.

After any change:

```sh
minion workstream update
```

Claude Code and Codex read files this command builds from yours, so your change takes effect only after it runs.

## More workstreams

Create another:

```sh
minion workstream new <workstream name>
```

Check your workstream:

```sh
minion workstream whoami
```

## Moving your existing setup into a workstream

Rules, skills and settings in `~/.claude`, `~/.claude.json`, `~/.codex` and `~/.agents` load in every folder. Ask your agent to move your rules, skills and settings into a workstream.

See [AGENTS.md](AGENTS.md) and [decision.md](decision.md).
