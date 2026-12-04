# DSH 会话配置与上下文限制详解

> 记录时间：2026-11-24 · 基于 `@deepseek-ai/dsh` **v0.2.2-rc.5**（npm 安装版）
> 采集环境：profile `web`，DSH 主目录 `C:\Users\user002\.dsh`，本会话工作区 `F:\work\blue_test\ai_doc`
> 依据：随包 README / 源码（`src/profile-boot.ts`、`lib/`）、`cordis.patch.yml` 各层、运行中的 Inspect（`Config.listConfigs`）
> 本文合并三次问答：① 一次会话有哪些配置、哪些一直生效、从哪加载；② 以「在 `d:/work_ai/test.lua` 中添加 `helloWorld()`」为例的逐步走查；③ 模型请求中哪些字段/内容受上下文大小限制。
> 相关文档：[DSH 配置与工具.md](DSH%20配置与工具.md)、[DSH 大模型完整交互流程.md](DSH%20大模型完整交互流程.md)。

---

## 目录

- [第一部分 一次会话里的配置：有哪些、哪些一直生效、从哪加载](#第一部分-一次会话里的配置有哪些哪些一直生效从哪加载)
- [第二部分 示例走查：在 d:/work_ai/test.lua 中添加 helloWorld()](#第二部分-示例走查在-dwork_aitestlua-中添加-helloworld)
- [第三部分 上下文大小到底限制哪些字段](#第三部分-上下文大小到底限制哪些字段)
- [附录 A 本机关键路径与阈值速查](#附录-a-本机关键路径与阈值速查)
- [附录 B 事件名速查](#附录-b-事件名速查)

---

# 第一部分 一次会话里的配置：有哪些、哪些一直生效、从哪加载

## 1.1 一句话结论

DSH 与模型之间，一次会话里不存在单一的「会话配置对象」，而是三类东西叠加：

1. **profile 插件树配置**（文件层）——跨会话、重启后一直生效；
2. **会话日志里的选择**（事件层）——只对这一会话生效，但持久保存；
3. **每一步重新推导的请求配置**（请求层）——用完即弃，不落盘。

判断「是否一直生效」，关键看它存在哪一层。

## 1.2 四类配置清单

| 类别 | 具体项（本机实际值/来源） | 载体 |
|---|---|---|
| 组合（哪些插件在跑） | 插件 bundle 列表 + 用户 patch + agent preset 的 `plugins` 行 | profile 文件 + preset 行 |
| 模型与请求 | provider / model / reasoningEffort / maxTokens / contextWindow / systemPromptUpdate / toolUpdate / 重试与流空闲超时 | 插件 Config + 会话 `model/selection` |
| 提示词 | 固定身份、persona、`AGENTS.md`/`CLAUDE.md` 链、时间上下文、plan-mode 段落、技能目录、工具 schema 与顺序 | 每步 `assemble()` 重算 |
| 权限与沙箱 | sandbox mode、workspaceRoot、approval policy、permission preset | Config 默认 + 会话事件 |
| 工具执行策略 | pwsh/bash 执行器、fs 观察策略、后台 job、输出 spill、压缩阈值 | 插件 Config |
| 会话状态 | preset id、工作目录、plan mode、goal、todo、压缩摘要 | 会话日志 |
| 机密 | API key / token | 凭据文件（不属于 Config） |

## 1.3 加载顺序（层栈）

`profile-boot` 把各层**叠成同一棵插件树**，顺序固定：

```
① 安装包默认值（每个插件 Config schema 的内置默认）
        ↓
② bundle 层，按 dsh.profile.bundles 顺序
        ↓
③ profile 自己的用户层 cordis.patch.yml
        ↓
④ home 层 $DSH_HOME/cordis.patch.yml（机器级偏好，优先级高于 profile 层）
        ↓
⑤ 命令行 --patch 覆盖文件
        ↓
⑥ 遥测开关
```

本机 profile 的 bundle 顺序（[package.json](C:/Users/user002/.dsh/profiles/web/package.json)）：

1. `@deepseek-ai/dsh-base`
2. `@deepseek-ai/dsh-web-app`
3. `@deepseek-ai/dsh-experimental-plugin-market-bundle`
4. `dsh-free-search`
5. `@siliconflow-official/dsh-llm-siliconflow`

> 注：同一目录下的 `dsh-mcp-bridge`、`dsh-our-free-model` 只出现在 `dependencies`，**不在** `dsh.profile.bundles` 中，因此不构成 patch 层。这一点与 [DSH 配置与工具.md](DSH%20配置与工具.md) 里记录的「8 层」略有出入，按当前 `package.json` 以 5 层为准。

顺序的依据在 [profile-boot.ts](C:/Users/user002/AppData/Roaming/npm/node_modules/@deepseek-ai/dsh/src/profile-boot.ts) 的 `composeProfile` 注释（第 211–218 行）与 `runProfile`（第 326–341 行）。

**重要**：profile 根文件 `cordis.yml` 每次启动都会被重写成 `[]`，它**不是**配置入口；手改它无效（`prepareProfile`，第 194–200 行）。

## 1.4 不经过 patch 文件的配置来源

| 来源 | 例子 | 读取时机 |
|---|---|---|
| 环境变量 | `DSH_PERMISSION_MODE`（缺省 `workspace-write`）、`DSH_HOME`、`DSH_TELEMETRY_DISABLED`、各 provider 的 `*_API_KEY` | 启动时固定 |
| 启动目录 | sandbox `workspaceRoot = process.cwd()`、`SessionHeader.cwd` | 会话创建时固定 |
| agent preset | `agent-preset-registry.default`（部署默认 `standard`）、`selectedDefault`（用户默认，本机 `cordis`） | 会话创建时 |
| 工作区指令文件 | `$DSH_HOME/AGENTS.md`、`~/.agents/AGENTS.md`、项目根到工作目录的 `AGENTS.md`/`CLAUDE.md` 链 | 首次请求 + 随后刷新 |
| 凭据 | `$DSH_HOME/.credentials.yaml`；优先级：凭据文件 → 启动环境 → 项目 `.env` → home `.env` | 每次请求解析 |
| 会话日志 | `$DSH_HOME/sessions/<项目>/<会话id>/session.vN.jsonl[.zstd]` | 恢复/分叉时回放 |

preset 本体是插件行，例如 [web-app 的 cordis.patch.yml](C:/Users/user002/AppData/Roaming/npm/node_modules/@deepseek-ai/dsh/node_modules/@deepseek-ai/dsh-web-app/presets/cordis.patch.yml)：persona、`tool-fs`（`applyPatch: false`）、`tool-pwsh`、plan-mode 段、subagent 的 provider/model 都在这里定义。

## 1.5 哪些「一直生效」

| 生效范围 | 例子 | 存哪 | 何时被读 |
|---|---|---|---|
| **跨会话、重启后仍在** | 插件树、模型目录与默认模型、permission preset 表、搜索引擎、工具配置、UI 设置 | bundle + profile patch + home patch | 每次启动装载；`.volatile()` 字段热更新，普通字段变更会重启该插件 |
| **仅本会话、但持久** | 模型与推理强度（`model/selection`）、权限 preset → 沙箱模式 + 审批策略（`permission/preset`）、plan mode、工作目录、preset id、goal/todo | 该会话日志 | 恢复或分叉后仍在，**不影响其它会话** |
| **每一步重算** | system prompt 组装、工具 schema、token 计量与压缩、请求头里的 model/effort、重试 | 不落盘 | 每次 `assemble()` / 调用前 |
| **仅本次进程** | 后台 job、终端、subagent 存活句柄 | 内存 | 进程关闭即失效 |
| **仅本次启动** | `DSH_PERMISSION_MODE`、`--patch` 覆盖 | 环境/命令行 | 启动时固定 |

三条推论：

- **改 profile 默认值，只影响新建会话**；已存在的会话保留日志里记录的 model / permission / preset。
- resume 用**当前的 preset 定义**重新装配，preset id 不存在则拒绝恢复。
- GUI Settings / Models 页保存的值，最终写回的仍是 profile 的 patch（例如本机 `llm-pi-ai` 那条 `providers: {}`），与手改文件同源。

## 1.6 自己核对的方法

```bash
dsh --profile web --dump-config           # 合成后的完整插件树（含用户层与 --patch）
dsh --profile web --dump-default-config   # 不含用户层，对比「默认是什么」
dsh --profile web --dump-config-schema    # 每个条目的 patch/Config JSON Schema
```

会话内也可以用 Inspect 的 `Config.listConfigs` 直接列出存活条目（本 profile 共 **209** 个条目）。

---

# 第二部分 示例走查：在 d:/work_ai/test.lua 中添加 helloWorld()

## 2.1 场景前提

| 前提 | 值 | 为什么重要 |
|---|---|---|
| 会话工作区 | `F:\work\blue_test\ai_doc`（`SessionHeader.cwd`，不可变） | `D:\work_ai` 跨盘、在工作区外 |
| 沙箱模式 | `workspace-write` | 只允许写工作区根、`additionalWritableRoots`、平台临时目录 |
| 审批策略 | `ask`（answerer 为 Web GUI） | 可申请一次性升级 |
| 模型 | `deepseek-flash` / `deepseek-account` | 来自 profile 的默认模型 |
| preset | `cordis` | 决定工具目录（`applyPatch: false`，即没有 `apply_patch`） |
| read-before-edit | **未强制** | base 里 `fs-observation-policy` 行 `disabled: true` |

> 注：工作区取决于**启动 dsh 时的当前目录**，不是固定值。[DSH 配置与工具.md](DSH%20配置与工具.md) 记录的是在 `D:\work_ai` 启动时的会话，本文记录的是在 `F:\work\blue_test\ai_doc` 启动的会话——这也说明同一台机器上两个会话的沙箱边界可以完全不同。

## 2.2 会话创建那一刻落定的配置

| 项 | 本会话实际值 | 来源层 | 落点 |
|---|---|---|---|
| preset id | `cordis` | `agent-preset-registry.selectedDefault`（[profile patch](C:/Users/user002/.dsh/profiles/web/cordis.patch.yml) 第 209–213 行） | 会话日志 |
| 模型/推理强度 | `deepseek-account` / `deepseek-flash` | 同文件 `agent-default-model`（覆盖 base 的 `deepseek-official`） | `model/selection` 事件 |
| 权限预设 | `workspace-write` + `ask` | base 的 permission 表 + `DSH_PERMISSION_MODE` 缺省 | `permission/preset` 事件 |
| 沙箱/审批 | 两个独立值，由 preset 一起设置 | `dsh-sandbox-policy`、`dsh-user-approval` | `sandbox/mode`、`approval/policy` 事件 |
| 工作区 | `F:\work\blue_test\ai_doc` | 启动目录 `process.cwd()` | 会话头，**不可变** |
| 工具目录/提示词行 | `read`、`write`、`edit`、`pwsh`… | preset 的 `plugins` 行 | 装配时读当前定义 |

base 层的相关默认值（[dsh-base/cordis.patch.yml](C:/Users/user002/AppData/Roaming/npm/node_modules/@deepseek-ai/dsh/node_modules/@deepseek-ai/dsh-base/cordis.patch.yml)）：

```yaml
- id: sandbox-policy
  config:
    mode: !!js process.env.DSH_PERMISSION_MODE ?? 'workspace-write'
    workspaceRoot: !!js process.cwd()

- id: approval
  config:
    policy: !!js "(process.env.DSH_PERMISSION_MODE ?? 'workspace-write') === 'danger-full-access' ? 'never' : 'ask'"

- id: permission
  config:
    presets:
      read-only:          { sandbox: read-only,          approval: ask }
      workspace-write:    { sandbox: workspace-write,    approval: ask }
      danger-full-access: { sandbox: danger-full-access, approval: never }
```

## 2.3 送入模型前的装配（每步重算，不持久）

本会话开头那几条 `system-reminder` 就是这一层的产物：

1. **固定身份**：`system-prompt.includeHarnessIdentity` → “You are an AI agent powered by DeepSeek Harness.”（`dsh-system-prompt` 默认开启）
2. **persona**：preset 的 `persona.prefix`，`{{model}}` 替换成 `deepseek-flash` → “You are a coding agent powered by the deepseek-flash model. You help the user customize DeepSeek Harness itself.”
3. **工作区指令链**：`$DSH_HOME/AGENTS.md` → `~/.agents/AGENTS.md` → 项目链，各 65536 字节预算（preset 的 `agent-instructions.maxBytes`）
4. **运行时上下文快照**：工作目录、`sandbox:policy`（模式 + 工作区）、`approval:policy`（ask 的 fail-closed 语义）、时间
5. **技能目录与工具 schema**：preset 的 `tool-skill`、`tool-fs` 等；`applyPatch: false` 故无 `apply_patch`
6. **请求头**：provider/model/contextWindow、`systemPromptUpdate: in-history`、`toolUpdate: addition-only`

这一层**没有任何一项作为「配置」被保存**：装配结果进请求，消息和事件进日志。

## 2.4 模型怎么改文件

「添加一个方法」意味着文件已存在，典型路径：

```text
read  d:/work_ai/test.lua          → 成功（读不受沙箱限制）
edit  d:/work_ai/test.lua
      old_string = "..."           → 失败：FS_SANDBOX_DENIED
```

三个容易误解的点：

- **读能过、写不能过**：`dsh-fs-sandbox` 只限制 `writeText`/`editText`/`patchText`/`deleteFile`/`moveFile`，“reads stay unconfined”。
- **本 profile 没开 read-before-edit 强制**：`fs-observation-policy` 行是 `disabled: true`，`edit` 不读也能改；但 `old_string` 要唯一匹配，工具描述也要求先读。
- **切工作目录不能放开写**：`working_directory` 只改相对路径解析，tool-fs 明确 “a directory change … without changing sandbox permission roots”。

## 2.5 写到 D 盘：拒绝与一次性升级

### 2.5.1 拒绝现场

`edit` 返回结构化错误，模型看到：

```text
[sandbox: file access denied under workspace-write mode]   （同一轮升级提示）
```

### 2.5.2 升级调用

`write`/`edit` 在受限后端下额外暴露两个参数，模型用**同一轮**重试：

```json
{
  "file_path": "d:/work_ai/test.lua",
  "old_string": "……",
  "new_string": "……",
  "sandbox_permissions": "danger-full-access",
  "justification": "目标文件在会话工作区之外，需要一次性写入 D 盘"
}
```

规则：

- 模式必须**严格更宽**（`workspace-write` → `danger-full-access`），`justification` 不能为空；
- 触发审批：日志写 `approval/asked`，Web GUI 弹卡片，决定写 `approval/decided`；
- 批准后**只对这一次调用**生效，**不改**会话的 `sandbox/mode`；
- 拒绝或无可用 answerer → `unavailable`，fail closed；
- 省略 `sandbox_permissions` 或与当前模式相同 → 不请求审批。

### 2.5.3 事件流水

```text
turn/start
├─ user/message                         用户这句话
├─ step/start
│  ├─ （装配 system prompt + 工具 + runtime context）
│  ├─ assistant/message   tool_call: read
│  ├─ tool/result                       文件内容
│  ├─ assistant/message   tool_call: edit（首次被拒）
│  ├─ tool/result                       sandbox 拒绝 marker
│  ├─ assistant/message   tool_call: edit + sandbox_permissions
│  ├─ approval/asked → （UI） → approval/decided
│  ├─ tool/result                       Updated file
│  └─ assistant/message                 最终回复
└─ turn/end
```

## 2.6 三种「让 D 盘可写」方式的持久性

| 做法 | 生效范围 | 是否持久 |
|---|---|---|
| 单次 `sandbox_permissions` 升级 | 仅这一次调用 | **不持久**，日志只有审批记录 |
| 会话内切权限：`/permission danger-full-access` | 仅此会话 | 写 `sandbox/mode` + `approval/policy`，**重启/恢复后仍在**，其他会话不受影响 |
| 改 `sandbox-policy.additionalWritableRoots`（写进 profile patch），或启动时 `DSH_PERMISSION_MODE=danger-full-access` | 该 profile 的所有会话 | **跨会话持久**（env 仅本次启动） |

补充：`additionalWritableRoots` 在 Windows 上只有文件工具（`write`/`edit`）认，子进程沙箱不认。

## 2.7 复盘：本例谁一直生效

| 配置/状态 | 生效范围 | 存储 |
|---|---|---|
| preset 定义、工具行、模型目录、权限表 | 跨会话，重启后仍在 | bundle + profile patch |
| 默认模型、默认权限 preset | 只对**新建**会话生效 | profile patch |
| 本会话的模型、沙箱模式、审批策略、preset id | 仅此会话，恢复/分叉后仍在 | 会话日志事件 |
| 一次性升级授权 | 仅单次调用 | 不保存 |
| system prompt、工具 schema、runtime context | 每一步重算 | 不保存 |
| 审批挂起、后台 job、附件暂存 | 进程内 | 不保存 |

一句话：**同一对话换个新会话再问，文件仍会被拒**，因为挡住它的是 profile 层的 `workspace-write`；本会话批准过一次，**下一条消息再写 D 盘还会再问一次**，除非切了会话权限或改了 profile。

---

# 第三部分 上下文大小到底限制哪些字段

## 3.1 结论

上下文窗口限制的是**整个请求**：`system + tools + messages + 本次输出预留` 全部计入，**没有任何字段免疫**。区别在于：

- **有字段级硬上限**（发送前就截断/落盘）：主要是工具结果，即 `messages` 里的 tool result；
- **只受总窗口约束**（满了才压缩或报错）：`system`、`tools`、普通 user/assistant 消息；
- **压缩也削不掉**：`system` 与 `tools`——`dsh-compaction-basic` 明确不能减少 system prompt、tools、session prefix，它们是每轮的「底价」。

## 3.2 示例请求逐字段分析

以题给请求为例：

```json
{
  "system": "你是代码Agent，可以操作本地文件……路径限制 d:/work_ai/...",
  "messages": [{"role": "user", "content": "在 d:/work_ai/test.lua 中添加一个打印 helloworld 的 helloWorld 方法"}],
  "tools": [
    {"name": "file_read",  "description": "读取本地文本文件", "input_schema": {…}},
    {"name": "file_edit",  "description": "修改文件，支持 search/replace 或者 append", "input_schema": {…}}
  ]
}
```

| 字段 | 是否计入 | DSH 里的字段级上限 | 本例估算 |
|---|---|---|---|
| `system` | 计入（每次请求都发） | 自身无字节上限；注入的 `AGENTS.md` 链各有 65536 字节预算 | 约 80 汉字 ≈ **80–160 tokens** |
| `messages` | 计入 | 单条 tool result 受 spill（`maxInlineTokens: 12500`）、pruner（>8192 字符裁成头 4096 + 尾 1024）；`read` 结果另有 51200 字节 / 2000 行 / 每行 2000 字符上限 | 用户消息 ≈ **30 tokens**，后续随工具结果增长 |
| `tools` | 计入，**每轮重复发送** | 无 DSH 级长度上限；`description`、`enum`、`input_schema` 全算 token | 2 个 schema ≈ **300–500 tokens** |
| 输出（不在请求里但占窗口） | 预留 | `maxTokens`：DeepSeek 适配器默认 **256,000**，模型条目可覆盖 | 不会用满 |
| stop sequences / reasoningEffort 等 | 计入（小） | — | 可忽略 |

**本例总量 < 1k tokens**，而 `deepseek-flash` 的 `contextWindow` 是 **1,048,576**，离上限极远。真正吃掉上下文的是后续**文件内容往返**。

## 3.3 本例真正受限制的内容

### 3.3.1 `file_read` 返回的正文

按 [dsh-tool-fs](C:/Users/user002/AppData/Roaming/npm/node_modules/@deepseek-ai/dsh/node_modules/@deepseek-ai/dsh-tool-fs/README.md)：

- 单次最多 **2000 行**、**51200 字节**、每行 **2000 字符**，超出关闭窗口并加截断脚注。

`test.lua` 通常几十行，**本例碰不到**。但几千行的 Lua 文件会只拿到前 51200 字节，模型以为读全了，之后 `search` 块匹配失败——这才是大文件任务的主要失败模式。

### 3.3.2 `file_edit` 的 `search` / `replace` 参数

最隐蔽的消耗：**模型必须把原文件那段文本复述进 tool_call 的 JSON 参数里**，同样计入上下文。后果：

- 块越长越容易匹配失败，进入「失败 → 重读 → 再试」循环；
- 每轮失败追加一条 assistant 消息 + 一条 tool result，历史单调增长；
- `write` 整文件的调用是**不可分割单元**，压缩拆不开。

### 3.3.3 工具 schema 的固定成本

`tools` 每轮重发一次。本例只有 2 个工具；真实 DSH 会话里 preset 会挂上几十个工具，schema 描述是几百到几千 tokens 的**每轮固定开销**。且 `toolUpdate: addition-only`：中途加工具只能以 `tool_addition` 块追加，不能重写历史前缀。

## 3.4 四道限制（按发生时序）

| 阶段 | 机制 | 本机实际值 |
|---|---|---|
| 工具产出时 | 工具自身截断 | `read`：2000 行 / 51200 字节 / 每行 2000 字符；`grep`/`glob` 另有条数与字节上限 |
| 进入历史前 | **spill**：超预算结果换成「头 + 尾 + 完整结果文件路径」 | `spill-policy.maxInlineTokens: 12500`（[base patch](C:/Users/user002/AppData/Roaming/npm/node_modules/@deepseek-ai/dsh/node_modules/@deepseek-ai/dsh-base/cordis.patch.yml)） |
| 会话中滚动裁剪 | **tool-result-pruner** 裁掉老的超大工具结果 | preset `cordis`：>8192 字符 → 头 4096 + 尾 1024 |
| 接近窗口时 | **compaction** 把最老历史换摘要 | 见下方计算 |
| 兜底 | 上下文溢出错误 → 压缩后重试 1 次；仍失败则报错 | `maxOverflowRetries: 1` |
| 换模型时 | 用**目标模型**的窗口重新度量，必要时先压缩再发 | `MODEL_SWITCH_COMPACTION_FAILED` |

### 压缩触发线的本机数值

公式（`dsh-compaction-basic`）：`floor(min(W × 0.8, W − O − B))`，其中 `B = 65,536`，`retainRatio = 0.16`。

```
W = 1,048,576      （deepseek-flash 的 contextWindow）
O =   256,000      （DeepSeek 适配器默认 maxTokens）
B =    65,536      （headroomTokens）
W×0.8            =   838,860
W − O − B        =   727,040   ← 较小者，即触发线
保留原文 ≈ 0.16 × (W − O) ≈ 126,812 tokens
```

即：历史 token 压力超过 **727,040** 时自动压缩，最近约 **12.7 万** tokens 原样保留，更早的换成摘要。

## 3.5 哪些内容不受上下文限制

- **会话日志**：磁盘上保留完整原文；被裁/落盘的只是「发给模型的那一份」。
- **profile 配置、工具实现、审批记录**：不进模型上下文。
- **图片原始字节**：以附件引用/降采样进入，有 `imagePixelBudget`、`imageMaxBytes`。
- **被 spill 的完整结果**：模型只看到引用路径，需要时再 `read` 二次取用。

## 3.6 调优建议

- 文件大时先 `grep` 定位，再 `read` 带 `offset/limit`，避免被静默截断。
- `search` 块尽量**短且唯一**（几行上下文即可），省 token 也降匹配失败率。
- 文件不存在就直接 `write`；整写调用压缩拆不开，属明确的单次大块。
- 会话变长时别指望 system/tools 变小——能压缩的只有 `messages` 里的历史。

一句话对比：**`system` 与 `tools` 决定每轮的底价，`messages`（尤其文件正文与编辑块）决定还能跑多少轮。**

---

# 附录 A 本机关键路径与阈值速查

| 项 | 值 |
|---|---|
| DSH 版本 | `0.2.2-rc.5` |
| 安装目录 | `C:\Users\user002\AppData\Roaming\npm\node_modules\@deepseek-ai\dsh` |
| profile 目录 | `C:\Users\user002\.dsh\profiles\web` |
| 用户 patch | `C:\Users\user002\.dsh\profiles\web\cordis.patch.yml` |
| home patch | `C:\Users\user002\.dsh\cordis.patch.yml`（若存在） |
| 会话日志 | `C:\Users\user002\.dsh\sessions\` |
| 凭据 | `C:\Users\user002\.dsh\.credentials.yaml` |
| 共享 agent 配置根 | `C:\Users\user002\.agents` |
| contextWindow（deepseek-flash） | 1,048,576 |
| maxTokens（适配器默认） | 256,000 |
| 压缩触发线 | 727,040 tokens |
| spill 内联预算 | 12,500 tokens |
| 工具结果裁剪 | >8,192 字符 → 头 4,096 + 尾 1,024 |
| read 单次上限 | 2,000 行 / 51,200 字节 / 每行 2,000 字符 |
| AGENTS.md 单链预算 | 65,536 字节 |

# 附录 B 事件名速查

| 事件 | 含义 | 是否持久 |
|---|---|---|
| `turn/start`、`turn/end` | 一轮对话边界 | 是 |
| `step/start` | 一次模型请求的开始 | 是 |
| `user/message`、`assistant/message` | 对话消息 | 是 |
| `tool/call`、`tool/result` | 工具调用与结果 | 是 |
| `request/header` | 本次请求的模型/工具/参数 | 是 |
| `model/selection` | 会话内的模型选择 | 是（会话内持久） |
| `sandbox/mode` | 会话沙箱模式切换 | 是（会话内持久） |
| `approval/policy` | 会话审批策略切换 | 是（会话内持久） |
| `permission/preset` | 权限预设选择 | 是（会话内持久） |
| `approval/asked`、`approval/decided` | 单次审批请求与结果 | 是（仅审计，不改变配置） |
| `step/end` | 单步结束 | 是 |
