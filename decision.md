# decision.md

这里记录已经讨论并确定的事。提问前先查这里。

## 2026-12-17

- corrections.md 放哪：`sessions/<date>-<claude|codex>-<session-id>/corrections.md`，session id 从 SessionStart hook 获取。
- humanizer 从哪装：`blader/humanizer`。
- 覆盖提醒：workstream 在 AGENTS.md 里写明覆盖了哪几条核心规则，minion 启动时打印出来。不自动比对标题。
- Codex 的 `config.toml`：第一版不合并，workstream 里有就直接用，没有就留空。
- 第一批核心检查：运行 gitleaks、检查 `CLAUDE.md` 的内容是否为 `@AGENTS.md`、运行 shellcheck。shellcheck 没装时提示 `brew install shellcheck`。
- LICENSE 版权人：`MinionAIOS contributors`。
- decision.md 放在项目根目录；提问前先查，前提变了可以再问，但要说明原因。

## 2026-12-19

- install.sh 一步装完：先列出这台机器还缺什么，每项用一句话说明为什么要装。只确认一次，之后不再提示。shellcheck 和 jq、gitleaks 一起通过 Homebrew 安装，不单独提示。
- `minion` 放进 PATH：`~/.local/bin/minion` symlink 到 `bin/minion`；不在 PATH 里时打印添加方法，不改 shell 配置文件。
- `~/.local/bin/minion` 已被别的程序占用时，install.sh 在计划里说明将替换它；用户同意后，把原来的改名为 `minion.backup-<时间>` 保留。MinionAIOS 只用自己的 `bin/minion`。
- harness 的脚本用 shell，其次 TypeScript，不用 Python；要用 TypeScript 先说明原因和运行时，等批准。规则写在 AGENTS.md 第 4 条。第五个 commit 的 `minion check` 加一项：git 跟踪的文件里有 `.py` 就报错（第三方 skills 不进 git，不受影响）。
- 测试用纯 bash 的 `tests/test_*.sh`，不用 bats。
- 第三方 skills 装进 `skills/third-party/`（由 gitignore 忽略），来源和锁定的 commit 写在 `skills/third-party.lock`：
  - mattpocock/skills：engineering 和 productivity 两类全装（27 个），in-progress 和 misc 不装。接受 Matt 的 `code-review` 覆盖 Claude Code 自带的 `/code-review`。
  - anthropics/skills：不装 doc-coauthoring、skill-creator、web-artifacts-builder、claude-api（会盖住 Claude Code 自带并随版本更新的那份）、academy-guide、discernment-nudge。
  - pstack：安装 in-your-own-words、ketchup、sharpen。ketchup 会借用 bro 的语气，因此也装 bro。第一版不装 create-verification-skill：它的路径写死为 `.cursor/skills/`，还依赖 maintain-verification-skill。
  - humanizer：`blader/humanizer` 的 `skills/humanizer`。

## 2026-12-20

- workstream 就是一个目录：在哪个目录启动 session，就用那个目录的规则、skills、settings 和 MCP server。在 MinionAIOS 目录启动，只加载核心层；在 `~/.minion/workstreams/<name>/` 启动，加载核心层和这个 workstream。CLI、桌面 app 和 Remote Control 都通过选择目录来选择 workstream，不需要启动器，也不用设置环境变量。这条决策取代原先的“每个 workstream 一个配置目录，用 `CLAUDE_CONFIG_DIR` 和 `CODEX_HOME` 启动”。
- 登录和 memory 不按 workstream 分开：所有目录共用一次登录（包括登录方式相关的设置和已信任的目录列表），memory 仍按各工具原有的方式保存。不要求必须支持 Bedrock。
- 用户层（`~/.claude`、`~/.claude.json`、`~/.codex`、`~/.agents`）只放登录、memory 和只能放在用户层的设置。其他内容会在每个目录中加载，所以 `minion workstream update` 会列出发现的规则、skills、hooks、permissions、启用的插件或 MCP server。
- 命令为 `minion workstream new|update|whoami`，移除 `run` 和 `use`。update 将核心层和 workstream 的差异写进 workstream 目录：供 Codex 读取的规则 `AGENTS.override.md`（展开所有 import）、`.claude/settings.json`（合并核心层和 workstream 的 settings，以 workstream 为准）、`.mcp.json`、`.codex/config.toml`（原样保留 `codex-config.toml`，加上 `mcp.json` 中 stdio 和 HTTP 类型的 server），以及 skills 链接。修改 workstream 或更新核心层后，要运行一次 update。
- Claude Code 通过 import 读取规则：workstream 的 `CLAUDE.md` 内容为 `@AGENTS.md`，`AGENTS.md` 第一行 import 核心层。核心层在目录外，所以在每个 workstream 目录里首次通过终端启动 Claude Code 时，需要批准加载一次；批准前，桌面 app 和 `claude -p` 不会加载核心规则。不能只放 `AGENTS.md`：Claude Code 直接读取 `AGENTS.md` 时，不会为目录外的 import 弹出批准对话框，核心规则会始终无法加载。
- update 在 `.claude/settings.json` 里用 `enabledMcpjsonServers` 预先批准它写入的 MCP server，信任目录后生效。
- 覆盖提醒改为运行 update 时在终端打印，取代 2026-12-17 的“minion 启动时打印”：新方式没有单独的启动步骤。
- `minion workstream new` 和 `update` 只列出用户层中的规则、skills、subagents、commands、hooks、permissions、启用的插件和 MCP server。minion 不修改用户层，也不自动迁移。需要迁移时，按 README.md 的“Moving your existing setup”一节手动操作，或让 agent 按说明操作。自动迁移要处理 symlink、frontmatter、相对 import、`npx skills` 的目录布局，以及运行中的 session 把文件写回等情况，代码难审，出错代价高。这条取代同日早先的自动迁移方案。暂不编写引导迁移的 skill，保持系统简单可控。update 覆盖手动改过的生成文件前，会先备份到 `~/Downloads/minion-backup-<日期>-<时间>/`。
- Codex 只从已信任的目录加载 `.codex/config.toml`。如果目录不是 git repo，Codex 可能不会主动询问，这时用 `/permissions` 信任该目录；这一点尚未实测。
- 暂不保证从 workstream 内的 repo 启动 session 时能加载全部配置：Claude Code 会加载 workstream 的规则和 MCP server，但查找 skills 只到 repo 的 git 根目录为止，也不会加载 workstream 的 settings；Codex 默认只读取 repo 或 workstream 一方的配置。
- 暂不支持云端 session。
- 用户指南放在 README.md，用英文写给没有技术背景的读者。README.html 暂不放进 repo；手动迁移说明放在 README.md 的“Moving your existing setup”一节。
- workstream 默认不创建 git repo，只有运行 `minion workstream new <name> --git` 时才会创建。
- install.sh 不创建 workstream，也不修改 `~/.claude` 和 `~/.codex`；安装完成后提示用户运行 `minion workstream new`。这条决策取代原先“在 minion init 中创建第一个 workstream”的计划，后被 2026-12-21 的安装决策取代。
- session 启动后不切换 workstream。要切换，先结束当前 session，用 `/handoff`（mattpocock/skills 里的 handoff skill，由 install.sh 安装）交接，再到另一个目录启动新的 session。
- MCP server 常常含有 token，因此 workstream 里的 `mcp.json`、`codex-config.toml` 和 update 生成的配置只有用户自己能读；`mcp.json` 和 `codex-config.toml` 同时列入 `.gitignore`。
- workstream 不能叫 `core` 或 `none`，这两个名称已用作 `minion workstream whoami` 的输出。
- 用户层的 subagents（`~/.claude/agents`）和 commands（`~/.claude/commands`）也放在各自的 workstream 里：update 把 workstream 的 `agents/`、`commands/` 分别链接到 `.claude/agents/`、`.claude/commands/`。

## 2026-12-21

- `minion workstream sync` 改名为 `minion workstream update`，用用户更容易理解的词。
- 覆盖标记从“覆盖第 N 条”改成 `overrides rule N`，让代码统一用英文。
- install.sh 在同一次确认里创建第一个 workstream `personal`。新用户只需 clone、安装、进入目录、启动 agent。这条取代 2026-12-20 的“install.sh 不创建 workstream”。
- README.md 用英文写给没有技术背景的读者，先用最少的步骤让人跑起来；命令逐条给出，可以直接粘贴。
- `mcp.json` 里的 MCP server 名称如果含有英文字母、数字、`_`、`-` 以外的字符，只写给 Claude Code，不写给 Codex，并打印原因。
- `codex-config.toml` 也不进 git，因为其中的 MCP server 可能含有 token；与 `mcp.json` 一样，文件设为只有用户自己能读。
