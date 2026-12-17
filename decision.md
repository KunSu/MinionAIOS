# decision.md

已经问过、有了结论的问题。问之前先查这里。

## 2026-12-17

- corrections.md 放哪：`sessions/<date>-<claude|codex>-<session-id>/corrections.md`，session id 从 SessionStart hook 拿。
- humanizer 从哪装：`blader/humanizer`。
- 覆盖提醒：workstream 在 AGENTS.md 里写明覆盖了核心的第几条，minion 启动时打印出来。不自动比对标题。
- Codex 的 `config.toml`：第一版不合并，workstream 里有就直接用，没有就留空。
- 第一批核心检查：gitleaks、`CLAUDE.md` 的内容是 `@AGENTS.md`、shellcheck。shellcheck 没装时提示 `brew install shellcheck`。
- LICENSE 版权人：`MinionAIOS contributors`。
- decision.md 放在项目根目录；问之前先查，前提变了可以再问，要说明为什么。
