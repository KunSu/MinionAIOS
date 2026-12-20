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
