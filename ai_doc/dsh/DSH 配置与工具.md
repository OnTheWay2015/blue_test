# DSH 配置与工具速查

> 记录时间：2026-11-23 · 基于 `@deepseek-ai/dsh` **v0.2.2-rc.5**（npm 安装版）
> 采集方式：`dsh --dump-config`、运行中的 Inspect（`Config.listConfigs` / `Tool.listTools`）、随包文档
> 结论仅对当前这台机器、当前 `web` profile 成立；换 profile 或换 preset 后需重新核对。

---

## 1. 环境概览

| 项 | 值 |
|---|---|
| DSH 版本 | `0.2.2-rc.5` |
| 安装位置 | `C:\Users\user002\AppData\Roaming\npm\node_modules\@deepseek-ai\dsh` |
| Node 运行时 | `C:\nodejs\node.exe` |
| 当前 profile | `web` |
| DSH 主目录 | `C:\Users\user002\.dsh` |
| profile 目录 | `C:\Users\user002\.dsh\profiles\web` |
| Web GUI | http://127.0.0.1:3080 |
| 会话工作目录 | `D:\work_ai` |

---

## 2. 配置体系

### 2.1 三层结构

DSH 的配置不是单一文件，而是**按层叠加**后组合成一棵树：

```
随包发布的 bundle 默认值
        ↓
profile 里声明的 bundle 顺序（package.json → dsh.profile.bundles）
        ↓
你自己的覆盖层（cordis.patch.yml）
        ↓
命令行 --patch 临时 overlay（可选）
```

最终结果是 **207 个条目**，来源共 8 层：

1. `@deepseek-ai/dsh-base`
2. `@deepseek-ai/dsh-web-app`
3. `@deepseek-ai/dsh-experimental-plugin-market-bundle`
4. `dsh-free-search`
5. `@siliconflow-official/dsh-llm-siliconflow`
6. `dsh-mcp-bridge`
7. 用户 patch（`cordis.patch.yml`）
8. 若干 bundle 对其他 bundle 条目的二次 patch

### 2.2 文件清单

| 文件 / 目录 | 作用 | 是否该手改 |
|---|---|---|
| `profiles/web/cordis.patch.yml` | **你的覆盖层**：按 id 定向覆盖 config、disable、insert | ✅ 唯一应该手改的文件 |
| `profiles/web/package.json` | 已安装依赖 + `dsh.profile.bundles` 顺序 | ✅ 装插件时改 |
| `profiles/web/cordis.yml` | profile 根，内容为 `[]` | ❌ 注释明确写「Edit cordis.patch.yml, not this file」 |
| `profiles/web/pnpm-lock.yaml`、`pnpm-workspace.yaml` | 依赖锁与工作区 | ❌ 由工具维护 |
| `.dsh/.credentials.yaml` | API 密钥等凭据记录 | ⚠️ 走 GUI / 凭据服务，不建议手改 |
| `.dsh/sessions/` | 会话记录 | ❌ |
| `.dsh/storages/` | 各插件的持久化存储域 | ❌ |
| `.dsh/logs/` | 运行日志 | ❌ |
| `.dsh/free-search-cooldowns.json` | 搜索引擎冷却状态（运行时状态，非配置） | ❌ |
| `.dsh/channel-pack/`、`openai-gateway/`、`our-free-model/` | 各插件的私有数据目录 | ❌ |

### 2.3 当前覆盖层里到底配了什么

`cordis.patch.yml` 只有 8 个条目：

| 条目 id | 插件 | 关键内容 |
|---|---|---|
| `ui-settings-general` | `dsh-client-ui-settings-general` | `welcomeNoticeVersion` |
| `web-search-free` | `dsh-free-search` | provider=`bing`、`safeSearch: off`、`bingMarket: zh-CN`、`keylessFirst: false`、完整 fallback 链、`fetchProviderTakeover: true`、`fetchPrefer: exa`、`cacheTtl: 5` |
| `web` | `@deepseek-ai/dsh-web` | `searchProvider: ddg`、`fetchProvider: fs-quality-fetch` |
| `llm-deepseek` | `dsh-llm-deepseek-api-key` | `deepseek-flash`（1M 上下文、text+image）、`deepseek-v4-pro`（text） |
| `llm-pi-ai` | `dsh-llm-pi-ai` | `providers: {}`（空） |
| `llm-siliconflow` | `@siliconflow-official/dsh-llm-siliconflow` | API key 从 `SILICONFLOW_API_KEY` / 凭据读取，含模型目录与重试策略 |
| `agent-default-model` | `dsh-agent-default-model` | `provider: deepseek-account` / `model: deepseek-flash` |
| `agent-preset-registry` | `dsh-agent-preset-registry` | `default: standard`、`selectedDefault: cordis` |

### 2.4 查看方式

**① GUI（最直观）**

打开 http://127.0.0.1:3080 →「设置」。分页由这些客户端插件提供：通用（`ui-settings-general`）、模型（`ui-settings-models`）、插件（`ui-settings-plugins`）、Web 搜索（`ui-settings-web-search`）、Shell（`ui-settings-shell`）、Agent 循环（`ui-settings-agent-loop`）、子代理（`ui-settings-subagent`）、会话日志（`ui-settings-session-log`）、账户（`ui-settings-account`）、插件清单（`ui-settings-plugin-inventory`）。

「设置 → 插件」里进入单个插件详情页，可直接编辑它的 Config 表单。GUI 保存的值最终写回 `cordis.patch.yml`（配置编辑器通过 Cordis patch 持久化），不会散落到别处。

**② CLI（看合并后的真实结果）**

```powershell
dsh --profile web --dump-config           # 合并后的完整配置树（本机 1508 行）
dsh --profile web --dump-default-config   # 去掉用户 patch 与 overlay 的默认树
dsh --profile web --dump-config-schema    # 配置项的 JSON Schema
```

**③ 文件（看原始来源）**

直接读 `cordis.patch.yml` 和 `package.json`，见 2.2 表格。

**④ 运行时 Inspect（Agent / 开发者视角）**

- `Config.listConfigs`：列出实时挂载的条目及 schema 状态。本机 **210 条**，状态分四类：
  - `schema`：已挂载且有 Config schema
  - `inactive`：已声明但当前未激活
  - `absent`：已声明但包未加载
  - `tree`：子树（`cordis:include`）

**⑤ 完整「可配置项」目录（想知道某个插件能配什么字段）**

随包文档 `docs/config-catalog.zh.md`（5311 行）按包列出每个 `Config` 声明的接口、字段 JSDoc、`inject` 依赖与源文件位置。

---

## 3. 工具清单

### 3.1 当前会话实际可调用：74 个

= **52 个 DSH 原生工具** + **22 个 MCP 示例服务工具**（`mcp__everything__*`）。

#### 文件与文本（6）
`read`、`write`、`edit`、`glob`、`grep`、`read_image`

#### 命令执行（1）
`pwsh` —— Windows 上 `tool-bash` 条目被 `process.platform === 'win32'` 条件禁用，`tool-pwsh` 接管

#### 后台任务（3）
`job_output`、`job_list`、`job_kill`

#### Web 与信息获取（11）
- 核心 `dsh-web`：`web_search`、`web_fetch`
- 社区包 `dsh-free-search`：`free_search_test`、`advanced_search`、`multi_search`、`research`、`cache_search`、`domain_search`、`platform_search`、`video_search`、`weather`

> 这 9 个**不是 DSH 自带**，来自本 profile 额外安装的 `dsh-free-search`。

#### MCP 资源（3）
`list_mcp_resources`、`list_mcp_resource_templates`、`read_mcp_resource`

#### 子代理与编排（7）
`subagent`、`subagent_fork`、`list_subagent_models`、`list_agents`、`send_message`、`wait_agent`、`workflow`

#### Team 任务板（4）
`team_task_create`、`team_task_list`、`team_task_get`、`team_task_update`

#### 目标 / 计划 / 待办（5）
`create_goal`、`get_goal`、`update_goal`、`todo_write`、`exit_plan_mode`

#### 定时任务（4）
`schedule_create`、`schedule_list`、`schedule_view`、`schedule_edit`

#### DSH 自省与插件管理（4）
`cordis_inspect_list`、`cordis_inspect_query`、`plugin_manager`、`plugin_market`

#### 技能 / 交付 / 其他（4）
`skill`、`present`、`working_directory`、`ask_user_question`

### 3.2 「默认工具」取决于 preset

工具不是全局固定集合，而是由 **agent preset** 装配。当前 profile 的 `agent-preset-registry` 配置为 `default: standard`、`selectedDefault: cordis`，所以当前会话跑的是 **`cordis`（创造模式）**。

| preset | 定位 | 工具差异 |
|---|---|---|
| `standard` | 日常编码（模板默认，order 1） | 含 `tool-office` → `office_convert` / `office_recalculate` / `office_render`；**无** `cordis_inspect_*` |
| `cordis`（**当前**） | 定制 DSH 本身 | standard 基础 + `tool-cordis`（`cordis_inspect_*`）+ `skill` + `present`；**不装** office 工具 |
| `ptc` | 单入口 | 只向模型暴露 `run_code`，其他能力经程序内 SDK 调用 |
| `minimal` | 最小集 | 仅保留基础读写等最小能力 |

### 3.3 两个容易踩的点

- **没有 `apply_patch`**：`tool-fs` 在 `standard` 和 `cordis` 两个 preset 里都写了 `applyPatch: false`，改文件只能用 `write` / `edit`。
- **没有 `bash`**：Windows 平台被条件禁用，只有 `pwsh`；且每次调用都是新进程，不是持久 PTY。

### 3.4 查看方式

- **运行时真实清单**：Inspect `Tool.listTools` —— 唯一能确认「此刻我真的能调什么」的入口（含 scoped 与动态注册的工具）。
- **完整 Schema 文档**：`docs/tool-catalog.zh.md`（2869 行），逐工具给出 `name` / `description` / JSON Schema，以及它依赖的 Service 与副作用事件。
- **装配关系**：`dsh --profile web --dump-config` 中 `preset-standard` / `preset-ptc` / `preset-minimal` / `preset-cordis` 段落，能看到每个模式挂了哪些 tool 包、哪些被 `disabled`。
- **GUI**：会话中的工具调用按插件分组展示；插件详情页可看到该插件注册的工具。

---

## 4. 复现本文结论

```powershell
# 1) 环境
$env:DSH_PROFILE; $env:DSH_INSTALL_DIR; $env:DSH_PROFILE_DIR

# 2) 版本
Get-Content "$env:DSH_INSTALL_DIR\package.json" -TotalCount 6

# 3) 合并后的配置树（含 preset 装配关系）
dsh --profile web --dump-config

# 4) 默认树 / schema
dsh --profile web --dump-default-config
dsh --profile web --dump-config-schema
```

Agent 侧对应 `cordis_inspect_query`：

- `platform: host`, `provider: Config`, `method: listConfigs`（可加 `name` / `entry` / `offset` / `limit`）
- `platform: host`, `provider: Tool`, `method: listTools`

---

## 5. 附：52 个原生工具全名

```text
read            write           edit            glob            grep
read_image      pwsh            job_output      job_list        job_kill
web_search      web_fetch       free_search_test                advanced_search
multi_search    research        cache_search    domain_search   platform_search
video_search    weather         list_mcp_resources
list_mcp_resource_templates     read_mcp_resource
subagent        subagent_fork   list_subagent_models
list_agents     send_message    wait_agent      workflow
team_task_create                team_task_list  team_task_get   team_task_update
create_goal     get_goal        update_goal     todo_write      exit_plan_mode
schedule_create schedule_list   schedule_view   schedule_edit
cordis_inspect_list             cordis_inspect_query
plugin_manager  plugin_market   skill           present
working_directory               ask_user_question
```

MCP 示例服务 22 个（`mcp__everything__*`）：`echo`、`get-annotated-message`、`get-env`、`get-header-params`、`get-resource-links`、`get-resource-reference`、`get-structured-content`、`get-sum`、`get-tiny-image`、`gzip-file-as-resource`、`trigger-list-changed`、`trigger-log-messages`、`trigger-long-running-operation`、`trigger-resource-update`、`get-roots-list`、`trigger-elicitation-request`、`trigger-multi-step-elicitation`、`trigger-url-elicitation`、`trigger-sampling-request`、`simulate-research-query`、`trigger-sampling-request-async`、`trigger-elicitation-request-async`。

---

## 6. 参考来源

- 随包文档 `docs/config-catalog.zh.md` —— 每个包的 Config 声明
- 随包文档 `docs/tool-catalog.zh.md` —— 每个工具的 schema
- 随包文档 `docs/subsystems/settings.zh.md` —— 设置表单与 patch 持久化机制
- 随包文档 `docs/user/guide/index.zh.md` —— Web UI 使用与模型配置
- `dsh --help` —— profile 启动与配置检查参数
