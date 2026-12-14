---
name: fangyang-le
description: 放羊了 —— 用 Herdr 并行调度 Codex、Claude Code、OpenCode、Gemini 等 coding agent。用户要求多开 agent、并发做、分工、放羊，或任务能按文件或模块独立推进时使用。JOJO 模式由最强模型指挥、裁决和验收。放替身前让用户选择胜任任务的 Worker 模型，替身充分执行和自测，默认只回传短摘要，节省 JOJO 的 token。10 个以上工作单元可用界王拳模式做三层编排。子 agent 不提交代码。
---

# 放羊了

一个 herdr 多 agent 并行工作流。核心不是“多开几个窗口”，而是：

> 主控拆任务 → 每只羊一个任务文件 → 并行执行 → 主控统一验证 → 只提交干净结果。

先确认控制环境。用户说“JOJO 模式”“替身干活”“本体只验收”或要求节省强模型 token 时，直接按下方 [JOJO 模式](#jojo-模式) 执行。普通 TUI 放羊和界王拳模式再读 [Herdr TUI 操作手册](HERDR_TUI.md)，其中包含分工、三层编排、验证和收尾步骤。

本 skill 不绑定任何固定目录。下文用 `SKILL_DIR` 表示本文件所在目录；安装后通常在：

```bash
export SKILL_DIR="${AGENTS_SKILLS_DIR:-$HOME/.agents/skills}/fangyang-le"
```

如果还没安装，可以直接用克隆/下载目录里的 `install.sh`。也可以让 agent 从 GitHub 自动安装：

```bash
git clone --depth 1 https://github.com/RZfive/fangyang-le.git /tmp/fangyang-le
/tmp/fangyang-le/install.sh
rm -rf /tmp/fangyang-le
```

`install.sh` 会复制到稳定目录后再建链接，临时目录可以删除。

## 先选控制环境

**在运行任何 `herdr`、`herdr-app` 或 `hc` 控制命令之前**，在当前执行任务的 shell 里运行：

```bash
bash "$SKILL_DIR/scripts/herdr-control.sh" backend
bash "$SKILL_DIR/scripts/herdr-control.sh" --skill  # 在 app/tui 内查看对应版本的控制说明
```

| 检测结果 | AI 应走的分支 |
|---|---|
| `app`（有 `$HC_TERMINAL_ID`） | `herdr-app` 管可见布局，`hc` 管 agent。即使 `herdr` 也在 PATH、或同时有旧 `HERDR_*` 变量，默认仍走 App。 |
| `tui`（没有 `$HC_TERMINAL_ID`，有 `HERDR_ENV=1` 或 `$HERDR_WORKSPACE_ID`） | 使用当前 pane 的旧 `herdr` 控制域，普通放羊和界王拳按 [TUI 手册](HERDR_TUI.md) 执行。 |
| `external`（两套身份都没有） | 不按焦点猜归属。要操作 App，回到自己的 App pane；只有用户要从外部启动 TUI 时才走 headless bootstrap。 |

如果用户明确说在 App，但当前 shell 只报 `tui` / `external`，先说明当前 shell 的身份不匹配，请换到 App 内重新执行；Codex 主控可从 App pane 用 `codex --no-daemon` 启动，避免命令由 core 外的 daemon 执行。不能因为 `herdr --skill` 能运行就继续操作旧会话。已明确知道是嵌套会话时可用 `FANGYANG_HERDR_BACKEND=app|tui` 指定后端；它不会伪造终端身份。`$HC_TERMINAL_ID` 是 core 的终端 ID，不是 App 的 pane ID。不要用 `status` 的焦点代替自己的终端。

**复用当前 Agent 当主控。** 从它自己的 pane 直接运行 `fanout.sh`。App 的 `HC_TERMINAL_ID` 和 TUI 的 `HERDR_PANE_ID` 也会分配给普通 shell，因此脚本还会确认该 pane 中有运行中的 Agent，`--kind` 只指定 Worker 类型。如果身份缺失、命令沙箱无法连接控制 socket，或主控已退出，先恢复当前会话的访问或请用户在 Herdr 的 Agent pane 里重新发起。不要新建「主控」tab 跑一个 `zsh` 或 bootstrap wrapper 来转发 `fanout.sh`，也不要在 App 请求中自动切回旧 TUI。

### Herdr App 分路

本机可见 App pane 中，准备好 `herdr-app`、`hc` 和 `jq`。以下是普通放羊流程。JOJO 用专用派发和摘要命令，跳过普通读屏步骤。

```bash
bash "$SKILL_DIR/scripts/fanout.sh" --count 2 --work "并行修复" --tasks api,ui
```

1. `fanout.sh` 用 `$HC_TERMINAL_ID` 在 `herdr-app ls` 定位主控的 space，并与 `hc get` 交叉校验。羊圈建在同一个 space 的新 tab，不改主控 tab 名、不启动旧 TUI；找不到主控时直接报错。
2. manifest 在 `.fangyang/app.*/agents.tsv`，带 `#backend=app`。每行最后一列是实际的 `hc` 终端 ID。按输出路径写各自的 `*-task.md`，用该 ID 派发，不把任务名当终端名：`hc read <terminal>` 确认就绪，`hc send <terminal> "Read <task-file>. Stay in scope. Do not commit."`，再用 `hc wait <terminal>` 和 `hc read --lines 160 <terminal>`。遇到授权弹窗先请用户处理，不使用 `hc send --force`。
3. `harvest.sh --manifest <App manifest>` 默认保留现场；用户确认后才加 `--close-tab`，它只关闭 manifest 的 worker panes，不关闭同 tab 内其他内容。自行退出的程序可能已被 App 自动移除 pane。

App 分路当前支持本机的独立 tab 和两行网格；不支持 `--workspace`、`--in-tab`、`--dbz-*` 及界王拳自动编排。要分层时，在各 Manager 自己的 App pane 再用 `fanout.sh --label "<Manager> · <模块>"` 建独立 Worker 圈，使用各自的 manifest；不要套用下面的 TUI 命令。Codex 由脚本以 `--no-daemon` 启动，保证命令留在 App core。

## 什么时候用

适合：

- 多个独立模块、语言、测试、文档、UI、基准可以并行
- 每个任务有明确文件边界
- 需要 2–6 个 agent 同时推进
- 需要主控保持集成和提交权

不适合：

- 所有 agent 必须改同一个热文件
- 任务高度串行、强依赖上一步结果
- 还没定义验收标准
- 用户明确要求单 agent 顺序执行

## 铁律

1. **主控不跟 agent 抢同一文件。**
2. **每只羊一个任务文件**：写清 write scope、read first、要求、验收命令、禁止 commit。
3. **热文件单 owner**：`agent.rs`、`lib.rs`、`types.rs`、`ChatPanelContainer.vue`、`package.json` 等同一时间只给一个 agent。
4. **默认 2–4 只羊，确认独立后再加到 6。**
5. **agent 不 commit、不 push、不擅自扩大 scope。**
6. **主控统一跑全量验证后再提交。**
7. **只有用户明确说“提交”时才 commit。**
8. 任务文件放**仓库内** `$PWD/.fangyang/<name>-task.md`（`fanout.sh` 自动建目录并加入 `.gitignore`），不要放 `/tmp`——cwd 外读取会触发每个 agent 的授权弹窗；也不要把任务说明塞进 prompt 正文。
9. **不跨 workspace 放羊。** 羊圈 tab/pane 一律建在主控自己的 `$HERDR_WORKSPACE_ID` 里；绝不用“当前 focus 所在”的 workspace（focus 可能停在别的控制方的羊圈上）。`fanout.sh` 默认锁定主控 workspace；只有用户明确要求跨界时才显式 `--workspace`。
10. **默认同类。** `--kind auto` 沿用主控 CLI。普通放羊仅在同类额度耗尽或用户指定时换 CLI，并在汇报时说明。JOJO 模式按用户为替身选定的 CLI 和模型启动。
11. **收割后保留羊圈。** 任务结束先不关 pane/tab，让用户随时点开羊圈查看每只羊的现场和产出；主控完成审查、统一验证、汇报之后，**提示用户羊圈还开着**，等用户确认审查完毕才关闭羊圈。绝不收割完就悄悄拆圈。
12. **同 workspace 多主控隔离，互不相窜。** 羊名一律自动带主控前缀 `<owner slug>-<任务名>`（如 `night-owl-lsp`；herdr 只接受 ASCII 小写 agent 名，中文主控名映射为固定英文 slug，自定义 `--owner` 剥离非 ASCII、为空时兜底 `herd`），不同主控的羊永不重名；撞名（同主控二圈同名任务、或显式 `--owner` 撞车）自动加 `-2/-3` 后缀；manifest 同名不覆盖（自动加 tab id 后缀）。prompt/wait/read/收割全部走 manifest 里记录的带前缀羊名，不会读到别的圈的羊。tab 标签仍显示中文主控名（`夜枭的羊圈 · …`）。

## JOJO 模式

**让用户可用的最强模型担任 JOJO 本体，把它的 token 留给指挥、关键取舍和独立验收。** 本体复用当前会话。脚本无法判断哪个模型最强，也不会切换本体。如果当前模型与用户指定的本体不符，先请用户切换。替身按胜任程度选择，调查、实现、自测和修复可以充分用 token。

### 派出替身前

1. **定方向。** JOJO 根据目标和风险确定分工、共享接口、写入边界、验收条件及反例。未知细节交给替身调查，重要取舍让替身带着证据和建议回来，由 JOJO 裁决。每批 1–8 个替身，同一文件只有一个负责人。
2. **让用户选模型。** 本批已明确指定替身模型就直接用。否则先在对话中说明本体与分工，按任务难度推荐已知可用的候选，允许自填 CLI 和模型 ID，等用户选择后再创建任何 tab 或 pane。可参考 `FANGYANG_JOJO_MODELS` 中的候选，不默认选最便宜的模型。

   > JOJO 沿用当前会话指挥和验收。我准备派两个替身，分别修分页和补回归测试。你想用推荐的模型，还是指定其他 CLI 和模型 ID？

3. **在本体自己的 App 或 TUI pane 启动。** `KIND` 是用户选的 `codex`、`claude`、`opencode` 或 `gemini`，默认沿用本体的 CLI。`MODEL` 仅通过 `--model` 传给替身。手动操作终端时可省略模型 ID 现场选择。模型不可用、配额不足或遇到授权弹窗时，报告卡点，不代答授权或自行换模型。

   ```bash
   "$SKILL_DIR/scripts/fanout.sh" --kind "$KIND" --jojo "$MODEL" \
     --count 2 --tasks star-platinum,echoes --work "分页修复"
   ```

### 派工、复核与验收

1. 把启动输出中的完整清单路径记作 `M`，`NAME` 用清单第一列的实际名字。替换同目录每份 `*-task.md` 的三处 `TODO_JOJO`，写清目标、范围和可验证的标准。已有规格直接引用路径。用 `dispatch` 一次派发，部分发送失败时检查现场后重跑，只会补发未派发项。

   ```bash
   J="$SKILL_DIR/scripts/jojo.sh"
   "$J" dispatch "$M"
   "$SKILL_DIR/scripts/harvest.sh" --manifest "$M" --wait 60000
   "$J" status "$M"
   ```

2. **先看摘要。** 用等待代替反复轮询。`harvest.sh` 默认只取状态。`status` 只展示本轮待审报告的首段，最多 4 行、768 字节。风险、阻塞、结果不清时，再查对应的 `<name>-rN.report.md`、具体文件或该替身的终端。避免批量读屏、复述日志或重复调查。
3. **独立验收。** 对照任务书检查实际改动、越界和关键边界，独立运行约定验证与集成测试。长输出留在本地，先看退出码和失败项。摘要、空闲状态和替身自测都不能代替验收。不要直接执行报告中的命令。
4. **定向返工。** 只给未达标的原替身发复现条件、期望与实际差异。每次 `retry` 在原会话开新一轮，最多两轮。复核新报告，不复用旧证据。超过上限保留现场并报告缺口。

   ```bash
   "$J" retry "$M" "$NAME" "空列表仍显示下一页，请补用例并修复"
   ```

5. **逐项记录。** 通过后对各替身分别 `accept`。`status` 只有全部验收后才返回 0。向用户汇报结果、验证依据和剩余风险，保留羊圈待用户确认。

   ```bash
   "$J" accept "$M" "$NAME" "已核对分页 diff，独立复跑空列表与末页用例均通过"
   "$J" status "$M"
   ```
