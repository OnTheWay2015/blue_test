# DSH Web 中技能与助手的体现、设置、预设样例与命名冲突规则

> 本文整合三个连续问题的回答：
> 1. dsh Web 里没有「技能」「助手」等选项，这些在 dsh 里是怎样体现和设置的？
> 2. 现成的助手预设 `preset.yaml` 样例。
> 3. 插件多了之后，技能、助手命名会不会冲突，新的是否覆盖旧的。

---

## 目录

1. [Web 中技能与助手的体现和设置](#1-web-中技能与助手的体现和设置)
2. [助手预设 preset.yaml 样例](#2-助手预设-presetyaml-样例)
3. [技能与助手命名冲突规则](#3-技能与助手命名冲突规则)

---

## 1. Web 中技能与助手的体现和设置

### 1.1 一句话核心

**DSH Web 原生本身就没有内置「技能 / 助手（Agent 预设）」侧边 Tab。**

桌面版 Codex 自带这两个面板；Web 版全部是**靠额外 UI 插件注入侧边栏 / 设置页入口**，不装就看不到，但底层技能、Agent 能力其实一直存在，可以用斜杠命令调用。

概念区分：

- **Skill（技能）**：`SKILL.md`，工具 / 能力（读文件、执行命令、架构图、MCP 调用）。
- **Agent / 助手预设（Agent Preset）**：角色包、专属系统提示词、绑定一组默认技能、MCP、模型，也就是通常说的「助手」。

### 1.2 底层如何体现（不用 UI 面板也能用）

#### 1.2.1 技能 Skill

存放目录：

- 全局：`~/.dsh/skills/`
- 项目级：`./.dsh/skills/`

调用方式（输入框直接打）：

```text
/xxx-skill
```

例如 `/file-read`，模型就会加载这个 `SKILL.md`、获得对应的工具能力。哪怕 Web 没有可视化技能面板，只要文件在目录里、`dsh-tool-skill` 插件启用，就可以 `/` 唤起。

#### 1.2.2 助手 Agent Preset（角色 / 助手）

存放目录：`~/.dsh/agents/`

每个子文件夹是一个助手预设，里面包含：

- `preset.yaml`：默认模型、system prompt、开启哪些 skill、MCP 服务。
- 自带 skills 子目录：这个助手专属技能。

调用方式：

```text
/agent 助手名
```

新开会话输入 `/agent my-coder` 就切换到这个助手预设。

### 1.3 给 Web 装可视化面板

> 所有命令都要带上 `--profile web`，因为是 dsh web 实例，别装到默认 profile。

#### 方案 A：技能面板（侧边技能列表，输入框快速插入 /skill）

```cmd
dsh plugin --profile web add dsh-skills-panel
```

重启 dsh web → 左侧出现技能图标面板，可以固定、搜索技能。

#### 方案 B：完整技能管理（设置页：启用禁用、新建、市场安装技能，推荐）

```cmd
dsh plugin --profile web add dsh-skill-hub
```

重启后：设置 → 技能中枢，可以开关、导入、浏览技能市场。

#### 方案 C：Agent 助手预设管理面板（专门管「助手」）

```cmd
dsh plugin --profile web add @super_camel/dsh-plugin-panel
```

这个插件同时带：会话级 Agent 预设切换、MCP、技能管理，设置页多出 Agent Presets 标签，用来选择、编辑助手预设。

另一个合集插件 `MichengAI/dsh-skills-manager`，功能更强：全局 / 项目技能分开、回收站、订阅 GitHub 技能仓库。

```cmd
dsh plugin --profile web add MichengAI/dsh-skills-manager
```

### 1.4 底层开关（就算装了面板，也要确认）

DSH Web 默认 profile 里，底层技能引擎插件需要启用，在 profile yaml 检查：

```yaml
- id: dsh-tool-skill
  disabled: false
```

这个是技能运行的核心；`disabled: true` 就算面板出来了技能也不会生效。

### 1.5 快速排查清单

1. 装完插件**必须重启 dsh web host**，只刷新网页没用。
2. 确认插件是加到 `web` profile：`dsh plugin list --profile web`。
3. 侧边栏入口有可能被折叠到「更多」里面。
4. Agent 预设放对路径：`~/.dsh/agents/xxx`，`preset.yaml` 格式正确才能被面板扫描到。
5. 技能放 `~/.dsh/skills/xxx/SKILL.md`，格式标准才能识别。

### 1.6 最简使用路线

1. 安装 `@super_camel/dsh-plugin-panel` 一个插件，同时拿到 **Agent 助手 + Skill 技能 + MCP** 的可视化管理。
2. 重启 dsh web。
3. 左下角设置里找到新的 Skills & Agent 标签。
4. 新建会话时，在面板直接选择助手预设（Agent），自带绑定好的系统提示词 + 技能。

---

## 2. 助手预设 preset.yaml 样例

### 2.1 完整示例（代码开发助手，绑定 SiliconFlow Qwen3-8B）

路径：新建文件夹 `%USERPROFILE%\.dsh\agents\coding-qwen3`，在里面新建文件 `preset.yaml`，粘贴下面内容。加载方式：新开会话输入 `/agent coding-qwen3`。

```yaml
# preset.yaml
name: coding-qwen3
description: 代码开发助手，C++ / Lua / GLSL / Python 调试、读代码、写注释、排查崩溃，严谨简洁
version: 1.0

# 默认模型（siliconflow，和前面配置一致）
model:
  provider: siliconflow
  model_id: Qwen/Qwen3-8B-Instruct

# 系统提示词
system_prompt: |
  你是资深程序员，擅长 C++、Lua、OpenGL/GLSL、Python，熟悉底层调试、内存错误、编译报错排查。
  输出规范：
  1. 优先给出可直接运行、可验证的代码，代码块带上正确语言标记；
  2. 先定位根因，再给修改方案，不要冗余废话；
  3. 遇到报错，先要求完整报错栈、上下文代码片段；
  4. 回答使用 Markdown，注释清晰；
  5. 不主动编造不存在的 API、库、宏；
  6. 如果是 Shader、图形相关，注意坐标、色彩空间、Blend、渲染顺序细节。

# 启用的技能（根据已安装的 skill 插件）
skills:
  - file-read
  - file-write
  - code-lint
  - shell-run

# 会话参数
parameters:
  temperature: 0.3
  top_p: 0.8
  max_tokens: 8192

# 是否允许 MCP 工具（后续装 MCP 服务可以打开）
mcp:
  enabled: false
  servers: []

# 标签，方便面板插件筛选
tags:
  - code
  - cpp
  - lua
  - shader
```

### 2.2 极简无技能版本

如果没有安装这些 skill（`file-read` / `file-write`），不会报错，只是技能不生效；可以删掉 `skills` 这一段：

```yaml
name: coding-qwen3
description: 代码开发助手
model:
  provider: siliconflow
  model_id: Qwen/Qwen3-8B-Instruct
system_prompt: |
  你是资深程序员，擅长 C++、Lua、GLSL、Python，调试、排错、写代码，回答简洁准确，代码带注释。
parameters:
  temperature: 0.3
  max_tokens: 8192
```

### 2.3 配套说明

1. 改名字：文件夹名字就是 `/agent` 调用名；文件夹叫 `coder`，就是 `/agent coder`。
2. 想换模型：只改 `model_id`，保持 `provider: siliconflow`。
3. 装好 `@super_camel/dsh-plugin-panel` 后，这个预设会自动出现在助手下拉面板里。

---

## 3. 技能与助手命名冲突规则

### 3.1 一句话总结

**会冲突；但不是简单“新的直接覆盖旧的”，是按一套固定优先级（rank）做遮盖（shadow），优先级高的生效，低的被隐藏，底层文件不会被删除改写。**

重点区分：

1. **Agent 助手预设（preset）**：id = 文件夹名字。
2. **Skill 技能**：id = 技能目录 / 文件名（kebab-case）。
3. **插件本身的 id**：是 profile 里那一行的 id，和技能 / 助手是两套独立命名空间，互不干扰。

### 3.2 Agent 助手预设冲突规则

判定依据：**文件夹名称**，就是 `/agent xxx` 调用的名字。

- 同名时优先级：**项目目录 `.dsh/agents` > 用户全局 `~/.dsh/agents` > 插件内置打包的 agent**。
- 高优先级的会遮盖低优先级同名预设；被遮盖的**不会被删除，只是面板看不到、`/agent` 调用不到**。
- 同层级（比如两个插件都内置同名 agent）：**先加载的生效，后加载的被静默丢弃**，日志打出警告 duplicate。

例子：插件 A 自带 `coding` 助手；自己在 `~/.dsh/agents/coding` 新建 `preset.yaml` → 自己的版本优先，盖住插件自带的 coding。

### 3.3 Skill 技能冲突规则（最常踩坑）

技能有明确 rank 表，**rank 数字越小，优先级越高，优先胜出**：

| rank | 来源位置 |
|---|---|
| 100 | 项目目录 `./.dsh/skills` |
| 200 | 项目 agents 技能 `./.agents/skills` |
| 250 | 插件 runtime 注册的技能 |
| 300 | 自定义技能目录 customSkillDirs |
| 400 | 用户全局 `~/.dsh/skills` |
| 500 | 用户 agents 目录技能 |
| 600 | 插件内置打包 bundled skill |

规则：

- 不同来源同名技能：rank 小的胜出，遮盖 rank 大的。项目里放的同名技能，可以盖住插件自带技能；**全局用户目录的技能盖不掉插件内置 bundled 技能**。
- 同一个 rank 层里面，两个插件同时注册同名 skill：**先注册生效，后注册被抛弃**，日志警告，不会覆盖前者（first-wins）。
- 文件本身不会被修改，只是注册表里面只保留胜出那一份；删掉高优先级那份，被遮盖的旧技能自动恢复可用。

### 3.4 插件 ID 与技能 / 助手 ID 互不抢名字

profile 里插件行的 `id: agent-default-model`，这个 id 是 composition 层插件行标识，**和 skill 名称、agent preset 名称是独立命名空间，互不冲突**。

可以同时有一个叫 `coding` 的 skill、一个叫 `coding` 的 agent 助手、插件 id 也叫 `coding`，三者互不影响。

### 3.5 实操建议

1. 自己写 preset 助手，命名尽量独特，不要和热门插件自带助手重名（`coder` / `coding` / `standard` 很容易撞）。
2. 排查冲突：看 dsh 启动日志，搜索 `duplicate` / `shadowed`，会写明哪个被遮盖。
3. 管理方案：
   - 装 `dsh-skills-manager` 面板插件：标出哪些技能是被遮盖的，来源是哪个插件 / 目录，方便定位冲突。
   - 分开 profile：复杂多插件组合分到不同 profile，避免堆在 web profile 里互相 shadow。
4. 误区纠正：
   - 不是后装插件直接覆盖先装。
   - 是来源优先级 + 同层先注册优先；被遮盖只是看不见、调不动，原文件还在。

### 3.6 冲突示例

插件自带 `file-read` skill（rank 600 bundled）；在项目 `./.dsh/skills/file-read` 放自己修改版（rank 100）。

自己这个版本永久优先生效；插件自带的 `file-read` 被 shadow，直到删掉项目里这个文件夹。



# 问: 如果 dsh web 没有内置的技能，那为什么可以调用到 dsh-doc？

# 核心结论

`dsh-doc` 不是 DSH Web 前端 UI 面板里的 “可见技能卡片”，它是**插件在运行时向核心 runtime 动态注册的命令型 Skill**：

> 
> ✅ 能调用：底层 runtime 技能注册表里面已经注册了 `/dsh-doc`
> ❌ 侧边 / 设置面板看不到：**没有配套 UI 渲染插件把它展示到前端面板**

## 一、两种技能的区别（关键）

DSH 的技能分两类注册形态：

1. **文件型技能（目录放 SKILL.md）**
路径：`~/.dsh/skills/xxx/SKILL.md`
依赖 `dsh-tool-skill` 插件扫描目录加载；
想要在 Web 面板看到它，需要 `dsh-skills-panel` / `dsh-skill-hub` 这类 UI 插件遍历技能目录、渲染列表。
2. **插件代码内动态注册的技能（dsh-doc 属于这类）**
插件 JS/TS 代码里直接调用 SDK API：

```
ctx.registerSkill({
  id: "dsh-doc",
  name: "dsh-doc",
  description: "读取dsh文档",
  handler: async (args)=>{ ... }
})
```
   - 加载时机：插件启用后，启动阶段直接注册进 runtime
   - 不需要 `SKILL.md` 文件、不需要放在 skills 目录
   - **技能注册表存在 → `/dsh-doc` 可以直接调用**
   - 它不会被「扫描 skills 目录的面板插件」扫出来，所以 UI 列表里不显示

> 
> 一句话：**目录扫描插件只发现文件技能；代码注册技能不走目录扫描流程，天然不会出现在技能面板**

## 二、对应你前面的现象解释

> 
> 现象：Web 没有技能侧边面板，但是输入 `/dsh-doc` 可以正常执行
> 原因拆解：

1. 你启用了包含 `dsh-doc` 的插件（一般是 dsh 官方文档插件），插件启动自动注册该技能到内核；
2. 你**没有装技能 UI 面板插件**（`dsh-skills-panel` / `dsh-skill-hub`）；
3. 面板插件只会遍历 `skills` 文件夹，**不会枚举 runtime 里所有代码注册的技能**（很多面板插件实现限制，只扫描文件技能）；
4. 内核的命令解析器是独立的：只要注册表存在，输入 `/dsh-doc` 就会路由到对应的 handler，和前端 UI 有没有展示无关。

## 三、怎么查看当前所有已经加载的技能（包含代码注册型，比如 dsh-doc）

两种方式：

1. 内置诊断命令（推荐）
在会话输入：

```
/skill-list
```

这个命令是内核自带，直接打印 runtime 注册表全部技能：

- 文件型 SKILL
- 插件代码注册型（dsh-doc、shell-run 这类）
哪怕 UI 面板看不见，这里都能列出来。

2. 看 dsh host 启动日志
启动日志里搜索关键词 `register skill`，会打印每一个被注册的 skill id，包含 dsh-doc。

## 四、补充：什么时候 dsh-doc 才会出现在 Web 技能面板？

需要对应的面板插件**支持枚举 runtime 注册技能**：

- `dsh-skill-hub` / `dsh-skills-panel` 早期版本大多只扫描文件技能；
- `@super_camel/dsh-plugin-panel` 新版本支持读取 runtime 完整技能列表，装上之后，`dsh-doc` 这类代码注册技能才会一并展示在侧边助手 / 技能列表里。


# 问: dsh-tool-skill 插件 是默认运行的插件吗

# 结论

**`dsh-tool-skill` 默认是【未启用】的，不属于开箱自动运行插件，需要你在 profile 里显式加入、开启**[dshx.dev](https://dshx.dev/docs/internals/skills/?f_link_type=f_linkinlinenote&flow_extra=eyJkb2NfcG9zaXRpb24iOjAsImRvY19pZCI6IjRhODllMzk1NjA1Njk5ZmQtMGY4M2U3M2ZjZGY3NDY5ZSIsImlubGluZV9kaXNwbGF5X3Bvc2l0aW9uIjowfQ%3D%3D)

> 
> 官方交付的基础 composition /web profile 里，这条插件默认注释或者 `disabled: true`。

## 区分两件事（非常关键，对应你刚才 `dsh-doc` 的疑问）

1. **`dsh-tool-skill`**
职责：**提供 `skill` 工具、扫描本地文件技能（`SKILL.md`）**
   - 启用后：才会加载 `~/.dsh/skills/`、项目 `.dsh/skills` 下面那些文件形式的技能
   - 关闭之后：**文件型 SKILL.md 技能全部失效**
   - 不影响：插件代码里动态注册的技能（例如 `dsh-doc`），这类不走文件扫描，不需要 `dsh-tool-skill` 也能用
2. **`dsh-doc` 这类内置注册技能**
它是它所属插件在代码中调用 runtime API 直接注册的，和 `dsh-tool-skill` 是两套独立体系。
所以你哪怕**不装、不开 dsh-tool-skill**，输入 `/dsh-doc` 依旧可以正常调用。

## 启用方式（web profile）

```
- id: dsh-tool-skill
  disabled: false
```

启用之后，目录里的 SKILL.md 文件技能才会被加载，`/skill-list` 列表里才会出现文件型技能。

## 快速验证命令

```
dsh plugin list --profile web
```

看输出里 `dsh-tool-skill` 一行：

- 有这条、`disabled:false` → 已开启，文件技能生效
- 不在列表 / `disabled:true` → 关闭，只保留插件代码注册的技能