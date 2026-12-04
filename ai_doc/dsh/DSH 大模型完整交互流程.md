# DSH ⇄ 大模型完整交互流程

> 场景：用户说「在 `d:\test.lua` 中添加一个打印 helloworld 的方法」。
> 依据：本机安装的 `@deepseek-ai/dsh` **0.2.2-rc.5**（`C:\Users\user002\AppData\Roaming\npm\node_modules\@deepseek-ai\dsh`）的文档与源码，逐条给出文件位置；标注「示意」的 JSON 为节选，字段名与结构来自源码，数值与文本为示例。

---

## 0. 一张图看清全流程

```
用户输入
  │
  ▼
┌─────────────────────────── Host (dsh 进程) ───────────────────────────┐
│ turn/start                                                           │
│  claim 输入 → agent/pre-step → step/start                            │
│  systemPrompt.assemble()  ← 段落(1300 区间的工具指引…) + 运行时上下文  │
│  ctx.tools 提供 schema → request/header 落盘（config + tools）        │
│  deriveMessages()  ← 从 Session 事件日志投影模型历史                  │
│  ctx.llm.stream(GenerateOptions) ──┐                                 │
└────────────────────────────────────┼─────────────────────────────────┘
                                     │ HTTP POST /v1/messages (SSE)
                                     ▼
                            ┌────────────────┐
                            │  DeepSeek 模型  │
                            └────────────────┘
                                     │ SSE: message_start / content_block_* / message_delta / message_stop
                                     ▼
┌──────────────────────────────────────────────────────────────────────┐
│ translate() → StreamChunk[] → BlockAssembler → AssistantMessage      │
│  assistant/message 落盘（含紧凑带时间 stream + usage）                │
│  tool/call* 落盘 → tools/pre-execute → guards → approval             │
│            → tools/execute → 工具体(read/write/edit)                 │
│            → tools/post-execute → tool/result* 落盘                   │
│  「工具欠下另一次请求」→ 下一步 step → 再次组装并请求（带上 tool_result）│
│  finish=stop 且无工具 → step/end → turn/end                           │
└──────────────────────────────────────────────────────────────────────┘
```

一句话：**模型看到的每一条输入都来自 Session 事件日志**（"模型可见即已记录"），循环只是把日志投影成请求、把模型的流式回答和工具结果再写回日志。

---

## 1. 参与者与事实来源

| 角色 | 包 / 服务 | 职责 |
|---|---|---|
| Agent Loop | `@deepseek-ai/dsh-agent-loop`（`ctx.agentLoop`） | 认领输入、组装、流式请求、分发工具、写日志 |
| Session 日志 | `@deepseek-ai/dsh-session`（`ctx.sessions`） | 唯一真源，仅追加事件；`deriveMessages()` 投影模型历史 |
| 系统提示词 | `@deepseek-ai/dsh-system-prompt`（`ctx.systemPrompt`） | 有序段落 + 运行时上下文 + 工具 schema 提供方 |
| 工具注册表 | `@deepseek-ai/dsh-tools`（`ctx.tools`） | schema 校验、执行流水线、结果归一化 |
| LLM seam | `@deepseek-ai/dsh-llm`（`ctx.llm`） | `Message` / `ContentBlock` / `StreamChunk` 词汇表 + 适配器注册 |
| DeepSeek 适配器 | `@deepseek-ai/dsh-llm-deepseek` | 消息 → 线上 JSON（Anthropic Messages 子集）、SSE → `StreamChunk` |
| 文件系统 | `@deepseek-ai/dsh-fs` + `dsh-fs-local` + `dsh-tool-fs` | `read` / `write` / `edit` / `apply_patch` 的落地实现 |

关键不变量（`docs/architecture.zh.md:134`）：**每个模型请求都必须能从日志重建**。请求头事件 `request/header` 记录 provider/model/采样参数 + 工具 schema；系统提示词不算请求头，它是派生历史里的 `system/message`（surface 第 0 号节点）。

---

## 2. 阶段一：从用户输入到"可发送的请求"

### 2.1 输入进入 inbox → `turn/start`

用户的原始文本被包装成一条持久 `UserMessage`：

```ts
// @deepseek-ai/dsh-llm/src/message.ts
interface UserMessage extends MessageBase { role: 'user'; source: { kind: 'user' } }
interface MessageBase {
  id: MessageId
  content: readonly ContentBlock[]   // 这里是 [{ type: 'text', text: '在 d:\\test.lua 中添加…' }]
  source: MessageSource
}
```

落盘为 Session 事件（`dsh-session/lib/types/types.d.ts:300`）：

```ts
'user/message': UserMessage        // 载荷就是消息本身；turn/step 由 Turn/Step 事件与 surface 投影给出
```

对比之下 `assistant/message`、`tool/call`、`tool/result` 都在载荷里带 `turn`/`step`，因为它们是"某一步的产物"；user 消息可以来自注入、引导、目标续跑等多种来源，只靠 `source` 区分。

一个**轮次(turn)** 可以包含 0..N 个**步骤(step)**；「一次模型请求 + 它调用的工具」= 一个 step（`architecture.zh.md:87`）。

### 2.2 系统提示词组装

`ctx.systemPrompt.assemble(assemblyContext)` 把注册的段落按 `order` 升序（同序按名字代码单元序）拼接。工具插件各贡献一段，例如：

```ts
// dsh-tool-fs/src/read.ts:69
text: 'Use the read tool — not shell commands like cat, sed, head, or tail — to inspect text files. '
    + 'Use offset and limit to read a line range or continue a large file.'
// dsh-tool-fs/src/edit.ts:77
text: 'Read a file before editing it unless you just created or edited it in this session.'
// dsh-tool-fs/src/write.ts:63
text: 'Read an existing file before overwriting it with write and prefer edit for targeted changes.'
// dsh-tool-fs/src/apply-patch.ts:18（TOOL_APPLY_PATCH = 1350，位于 TOOL_EDIT=1300 与 TOOL_GLOB=1400 之间）
```

渲染后的文本不放进请求字段，而是作为 `system/message` surface 事件写入日志（第 0 号节点），再由 `deriveMessages()` 投影成派生历史的第一条 `system` 消息。

### 2.3 工具 schema 与 `request/header`

工具在 `ctx.tools.register(defineTool({...}))` 时贡献参数 DSL；组装期编译成标准 JSON Schema：

```ts
// dsh-tools/src/schema.ts:450
{ type: 'object', properties: compiled.properties, required: [...] }
```

`request/header`（`docs/subsystems/session.zh.md:138`）记录：

```ts
{ config: { provider, model, reasoningEffort?, temperature?, maxTokens?, stop? },
  adapterDefaults?: {...},
  tools?: ToolSchema[] }   // 权威的返回顺序（toolOrder 配置，未配置按名称字典序）
```

### 2.4 `deriveMessages()`：日志 → 模型历史

折叠后本步骤的请求历史大致是：

```
[0] system        ← 渲染后的系统提示词（空文本则没有 system 消息）
[1] user          ← "在 d:\test.lua 中添加一个打印 helloworld 的方法"
```

---

## 3. 阶段二：请求的线上结构

`GenerateOptions`（`docs/subsystems/llm-streaming.zh.md:667`）是内部形态：

```ts
interface GenerateOptions {
  provider: string                  // 路由 key，选择适配器实例
  model: string
  reasoningEffort?: ReasoningEffortId
  messages: RequestMessage[]        // 派生历史，首条 system 承载提示词
  system?: string                   // 仅一次性调用方使用；循环请求留空
  tools?: ToolSchema[]              // { name, description, parameters }
  toolHistory?: ToolHistory
  temperature?; maxTokens?; stop?; signal?; sessionId?; purpose?
}
```

DeepSeek 适配器的 `serialize()`（`dsh-llm-deepseek/src/serialize.ts`）把它映射成 Messages 协议 JSON（`wire-types.ts`）：

```ts
type WireRequest = {
  model: string; stream: true; max_tokens: number
  system?: string
  messages: { role: 'user'|'assistant'|'system'; content: WireBlock[] }[]
  thinking: { type: 'enabled'|'disabled' }
  output_config?: { effort: 'low'|'high'|'max' }
  temperature?: number; stop_sequences?: string[]
  tools?: { name: string; description: string; input_schema: Record<string, unknown>; defer_loading?: true }[]
}
```

映射规则（`serialize.ts:90-146`）：

| 内部 `Message.role` / 块 | 线上形态 |
|---|---|
| 首条 `system`（`systemPromptUpdate` 不含 `in-history`） | 顶层 `system` 字符串 |
| 后续 `system`（`in-history` 路由） | `role: 'system'` 的 messages 条目，紧跟在 user/tool-result 之后 |
| `tool-call` 块 | `{ type:'tool_use', id, name, input }`（`arguments` 原始 JSON 串被解析成对象） |
| `reasoning` 块 | `{ type:'thinking', thinking, signature? }`（signature 来自 replayState） |
| `tool` 角色消息 | `role:'user'` + `{ type:'tool_result', tool_use_id, content:[...], is_error? }` |
| 相邻同角色消息 | 合并为一条（`previous.content.push(...content)`） |
| `tool_result` 顺序 | 校验"每个 `tool_use` 必须有结果、且结果紧邻"，并把 results 提到该 user 消息最前面 |

### 3.1 第一次请求（示意，节选）

```jsonc
POST /v1/messages           Authorization: Bearer <credential>
User-Agent: deepseek-harness/0.2.2-rc.5 (+https://github.com/deepseek-ai/deepseek-harness) dsh-profile/web

{
  "model": "deepseek-chat",
  "stream": true,
  "max_tokens": 8192,
  "thinking": { "type": "enabled" },
  "output_config": { "effort": "high" },
  "system": "You are an AI agent powered by DeepSeek Harness.\n…(段落按 order 拼接)…\nUse the read tool — not shell commands…",
  "messages": [
    { "role": "user", "content": [
      { "type": "text", "text": "在 d:\\test.lua 中添加一个打印 helloworld 的方法" } ] }
  ],
  "tools": [
    {
      "name": "read",
      "description": "Read a UTF-8 text file and return line-numbered content.",
      "input_schema": {
        "type": "object",
        "properties": {
          "file_path": { "type": "string", "description": "Path to read, resolved by the filesystem backend." },
          "offset":    { "type": "number", "description": "1-based first line to return. Defaults to 1." },
          "limit":     { "type": "number", "description": "Maximum number of lines to return. Defaults to 2000." }
        },
        "required": ["file_path"]
      }
    },
    {
      "name": "write",
      "description": "Create or fully replace a UTF-8 text file.",
      "input_schema": { "type": "object", "properties": {
        "file_path": { "type": "string", … }, "content": { "type": "string", … },
        "sandbox_permissions": { "type": "string", "enum": ["workspace-write","danger-full-access"], … },
        "justification": { "type": "string", … } },
        "required": ["file_path","content"] }
    },
    {
      "name": "edit",
      "description": "Edit an existing UTF-8 text file by replacing literal text.",
      "input_schema": { "type": "object", "properties": {
        "file_path":  { "type": "string", "description": "Path to edit… Provide `file_path` before `old_string` and `new_string` in the arguments." },
        "old_string": { "type": "string", "description": "Literal text to replace." },
        "new_string": { "type": "string", "description": "Literal replacement text. Use an empty string to delete the match." },
        "replace_all":{ "type": "boolean","description": "Replace all matches. Defaults to false; when false, old_string must appear exactly once." },
        "sandbox_permissions": { "type": "string", … }, "justification": { "type": "string", … } },
        "required": ["file_path","old_string","new_string"] }
    }
    // … read 之外的 glob/grep/pwsh/apply_patch/todo_write/… 同样入列
  ]
}
```

两个可直接观察到的细节：

* **请求里没有 `tool_choice`**：是否调用工具由模型（`stop_reason`）决定。
* `sandbox_permissions` / `justification` 只在**有约束型 sandbox**（本会话为 `workspace-write`）时才出现在 schema 里（`dsh-tool-fs/src/sandbox.ts:46,99`）；在无约束组合中这两个字段不存在，校验层直接拒绝。

---

## 4. 阶段三：流式响应

适配器按 SSE 解析（`sse.ts`），逐帧翻译（`translate.ts:110`）。典型帧序列：

```text
event: message_start
data: {"type":"message_start","message":{"id":"msg_01…","usage":{"input_tokens":18342,"cache_read_input_tokens":12000,"output_tokens":1}}}

event: content_block_start
data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}
event: content_block_delta
data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"我先读一下 "}}
event: content_block_stop
data: {"type":"content_block_stop","index":0}

event: content_block_start
data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"call_a1b2","name":"read","input":{}}}
event: content_block_delta
data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"file_path\":\"d:\\\\test.lua\"}"}}
event: content_block_stop
data: {"type":"content_block_stop","index":1}

event: message_delta
data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":96}}
event: message_stop
data: {"type":"message_stop"}
```

翻译为内部 `StreamChunk`（封闭联合，`llm-streaming.zh.md:203`）：

```
{block-start,   index:0, blockType:'text'}
{text-delta,    index:0, text:'我先读一下 '}
{block-end,     index:0, block:{type:'text', text:'我先读一下 '}}
{block-start,   index:1, blockType:'tool-call'}
{tool-call-delta,index:1, id:'call_a1b2', name:'read', argumentsDelta:''}
{tool-call-delta,index:1, id:'call_a1b2', argumentsDelta:'{"file_path":"d:\\\\test.lua"}'}
{block-end,     index:1, block:{type:'tool-call', id:'call_a1b2', name:'read', arguments:'{"file_path":"d:\\\\test.lua"}'}}
{usage,         {inputTokens, outputTokens, cacheReadTokens, …}}
{finish,        reason:{kind:'tool-calls'}, replayState:{…}}
```

`stop_reason` → `FinishReason` 的映射在 `translate.ts:96`：`end_turn`/`stop_sequence`→`stop`，`tool_use`→`tool-calls`，`max_tokens`→`max-tokens`。

`BlockAssembler` 把分片折叠成完整块，循环把**原始分片**同时记为紧凑带时间流（`AssistantStreamRecord[]`），然后落盘：

```ts
'assistant/message': {
  turn, step,
  message: AssistantMessage,      // content: [text, tool-call]
  stream: AssistantStreamRecord[],
  usage?: TokenUsage
}
```

注意一条约束：`max-tokens` 结束会**丢弃所有工具调用**（截断的调用不能安全执行，`llm-streaming.zh.md:376`）。

---

## 5. 阶段四：工具调用分发

模型侧的一个 `tool_use` 在这里变成三个东西：**日志事件、UI 卡片、执行流水线**。

1. `tool/call` 事件（`session.zh.md:109`），`arguments` 保留**模型产出的原始 JSON 字符串**：

```ts
'tool/call': { turn: 1, step: 1, callId: 'call_a1b2', name: 'read', arguments: '{"file_path":"d:\\\\test.lua"}' }
```

2. 参数校验与执行（`dsh-tool-fs/src/read.ts` 的 `execute`）：`file_path` 非空、`offset/limit` 为正整数 —— 违反则抛 `ToolArgsError`（`invalid arguments: …`，`schema.ts:462`），成为 `isError` 的工具结果，**不会**中断轮次。

3. 流水线（`docs/tool-execution-pipeline.zh.md`）：

```
tool/call
  → tools/pre-execute (waterfall: 钩子 / 权限 / 沙箱)
  → 单调守卫（拒绝或弃权；可 ctx.approval 一次性询问）
  → tools/execute (waterfall: 超时 / 重试 / 指标，环绕 dispatch)
  → 工具体 execute()
      → fs/edit-intent | fs/write-intent（仅变更类工具）
      → 工具自有事件（fs/observed …）
  → projectContent → tools/post-execute → finalizeContent
  → tools/result（冻结的权威结果）
  → tool/result 事件
```

4. `read` 的返回内容对模型长这样（`read-render.ts:152` 的 `formatReadOutput`）：

```text
<path>d:\test.lua</path>
<type>file</type>
<content>
1: local M = {}
2:
3: function M.greet(name)
4:   return "hi " .. name
5: end
6:
7: return M
8:

(End of file - total 8 lines)
</content>
```

行号前缀只是**给人/模型看的锚点**，供 `offset`/`limit` 续读；它不是后续 `edit` 的寻址单位（见第 7 节）。

5. `tool/result` 事件（`session.zh.md:123`）：

```ts
'tool/result': {
  turn: 1, step: 1,
  message: ToolResultMessage,       // { id, role:'tool', source:{kind:'tool', callId}, toolCallId, content:[…] }
  meta?: JsonValue                  // 工具私有、对核心不透明；read 放行号窗口，edit/write 放 before/after 差异
}
```

`meta` 与模型可见文本是**两条独立通道**：UI 用它重放彩色 diff 卡片，模型只看到 `render()` 产出的文本。

---

## 6. 阶段五：第二次请求（把工具结果喂回去）

### 6.1 日志累积后投影出的历史

```
[0] system     ← 提示词（未变，不重复追加）
[1] user       ← 原始需求
[2] assistant  ← [text("我先读一下 "), tool-call(id=call_a1b2, name=read, arguments=…)]
[3] tool       ← toolCallId=call_a1b2, content=[text("<path>…</content>")]
```

### 6.2 线上请求（示意，节选）

```jsonc
{
  "model": "deepseek-chat", "stream": true, "max_tokens": 8192,
  "thinking": { "type": "enabled" }, "output_config": { "effort": "high" },
  "system": "…",
  "messages": [
    { "role": "user", "content": [ { "type": "text", "text": "在 d:\\test.lua 中添加一个打印 helloworld 的方法" } ] },
    { "role": "assistant", "content": [
        { "type": "text", "text": "我先读一下 " },
        { "type": "tool_use", "id": "call_a1b2", "name": "read", "input": { "file_path": "d:\\test.lua" } } ] },
    { "role": "user", "content": [
        { "type": "tool_result", "tool_use_id": "call_a1b2", "content": [
            { "type": "text", "text": "<path>d:\\test.lua</path>\n<type>file</type>\n<content>\n1: local M = {}\n…\n(End of file - total 8 lines)\n</content>" } ] } ] }
  ],
  "tools": [ /* 与第一次相同的完整列表 */ ]
}
```

`tool` 角色在线上被投影成 `role:"user"` + `tool_result` 块，并强制排在同一个 user 内容的最前面（`serialize.ts:143`），保证与上一条 assistant 的 `tool_use` 紧邻。

### 6.3 模型第二次回答 → `edit`

```jsonc
{ "role": "assistant", "content": [
  { "type": "text", "text": "在文件末尾加一个打印函数。" },
  { "type": "tool_use", "id": "call_c3d4", "name": "edit", "input": {
      "file_path": "d:\\test.lua",
      "old_string": "return M",
      "new_string": "function M.hello()\n  print(\"helloworld\")\nend\n\nreturn M" } } ] }
```

工具返回给模型的一句话（`edit.ts:65`）：

```text
The file d:\test.lua has been updated successfully.
```

### 6.4 第三次 step：收尾

工具结果回灌后，模型只需 `stop`：

```text
stop_reason: "end_turn" → finish:{kind:'stop'} → 无新增 tool/call
→ step/end → turn/end
```

主循环的判据是"**工具是否还欠一次请求**"（`architecture.zh.md:107`）：欠就再补一个 step，不欠就关轮次。

---

## 7. 重点：`tool_use` 对内容修改的"定位机制"

DSH 里没有"行号/字节偏移"式补丁。定位发生在**文本内容层**，共三种形态：

| 工具 | 定位依据 | 粒度 | 唯一性 |
|---|---|---|---|
| `edit` | 字面量 `old_string` | 任意文本片段（可跨行） | **必须唯一命中**，否则报错 |
| `write` | 路径 | 整文件 | 不适用（全量覆盖） |
| `apply_patch` | `@@` 上下文 + 空格前缀的上下文行 | 多文件/多区域 hunk | 每个 hunk 需唯一匹配 |

### 7.1 `edit` 的完整定位链路

```ts
// 1) 参数层（dsh-tool-fs/src/edit.ts:47）
file_path 非空；old_string 非空；old_string !== new_string（否则 ToolArgsError）

// 2) 意图层：单槽 waterfall（fs-observation-policy 可占位）
const intent = await ctx.waterfall('fs/edit-intent', target, exec, () => undefined)
//   未观测 → FS_NOT_OBSERVED；观测到 present(version) → 产出 { version } 作为版本守卫

// 3) 提供方层（dsh-fs-local/src/index.ts:250 editText）
await this.withLock(target.targetKey, async () => {          // 每个目标一把锁，读-改-写原子
  const existing = await probe(...)                          // 存在性 + 版本 + 类型
  if (!existing)                       → FS_STALE_VERSION    // "file changed since it was read"
  if (existing.type !== 'file')        → FS_NOT_REGULAR_FILE
  if (expected && existing.version !== expected.version) → FS_STALE_VERSION
  const original = await readForEdit(...)                    // 读全文 + 记录原始行尾
  const edited   = applyLiteralEdit(original.content, old, new, replaceAll, displayPath)
  const content  = restoreLineEndings(edited.content, original.lineEndings)
  await writeFileAtomic(...)                                 // 整文件原子替换（临时文件 + rename）
  return { version, before: original.content, after: edited.content }  // 供 UI 生成 hunk diff
})
```

### 7.2 匹配算法（`dsh-fs-local/src/fsio.ts:848`）

```ts
const oldNorm = normalizeLineEndings(oldString)     // CRLF → LF
if (oldNorm.length === 0) throw FS_EDIT_NOT_FOUND
const newNorm = normalizeLineEndings(newString)
const replacements = countOccurrences(content, oldNorm)
if (replacements === 0) throw new FsError(`old_string was not found in "${displayPath}"`, 'FS_EDIT_NOT_FOUND')
if (!replaceAll && replacements > 1)
  throw new FsError(`old_string matched ${replacements} times in "${displayPath}"; `
    + `provide a more specific old_string or set replace_all to true`, 'FS_AMBIGUOUS_EDIT')
return { content: content.split(oldNorm).join(newNorm), replacements }
```

要点：

* **命中次数是硬约束**。0 次、>1 次都直接失败并给出可操作的错误文本，让模型自我纠正（补充上下文重试，或开 `replace_all`）。这是"定位失败即报错"，不是"猜一个最像的位置"。
* **行尾归一化**：匹配在 LF 化的内容上进行，写回时恢复原文件的行尾风格。所以同一 `old_string` 在 CRLF/LF 文件里都能命中，但也意味着**任何基于字节偏移的定位都会因归一化而失效**。
* **空串删除**：`new_string: ""` 表示删除该片段（schema 描述里明确写了）。

### 7.3 为什么不是"行号 / 列号"

1. **模型不擅长精确计数**。读 2000 行的文件后让模型报"第 137 行"，错位是常态；而"复制一段我刚刚看到的文本"是它擅长的事。
2. **可自校验**。"必须唯一命中"把定位歧义暴露成立即失败，而不是静默改错地方；行号补丁往往在文件被改动后偏移 1 行就把代码改坏。
3. **读窗口是分页的**。`read` 一次最多 2000 行并给出 `(Showing lines 41-60 of 8123. Use offset=61 to continue.)` 的页脚，模型只见过局部，行号对"未见过的区域"没有意义。
4. **并发与新鲜度**靠版本而非坐标：`fs/edit-intent` 的 `{ version }` 守卫 + 每目标锁，使"读→改→写"在锁内串行、提交前校验版本；版本不符报 `FS_STALE_VERSION`（`file changed since it was read`），要求重读而不是硬套坐标。
5. **行号仍有用，但只用于导航**：`read` 的 `offset`/`limit`、`apply_patch` 的 `@@` 文本锚点（"给每个 hunk 足够的上下文行，使其在当前文件中只匹配一处"）。

### 7.4 结果的双通道设计

| 通道 | 内容 | 去向 |
|---|---|---|
| 模型可见文本 | `The file d:\test.lua has been updated successfully.` | 下一轮 `tool_result` 的 `content` |
| `meta`（不透明） | `{ path, diffs: [{ path, oldText, newText }] }`（`edit.ts:113`） | Session 日志 → UI 重放 diff 卡片 |

好处：模型不被整文件回显污染上下文（省 token、避免"复述修改"），UI 却能精确展示改动；回放不依赖重新读文件。

### 7.5 沙箱会先于定位拦住你（本例的真实坑）

本会话的 DSH 文件策略是 `workspace-write`，会话工作区是 `F:\work\blue_test\ai_doc`，而目标是 `d:\test.lua`——在工作区之外。即使 `old_string` 完美命中，`dsh-fs-sandbox` 也会在提供方层拒绝，工具结果会是（`dsh-sandbox/src/escalation.ts:108`）：

```text
[sandbox: file access denied under workspace-write mode]
[sandbox: escalation available — retry this exact operation once with sandbox_permissions
 (the narrowest wider mode that suffices) + justification; the approval prompt asks the user]
```

模型据此可以带 `sandbox_permissions: "danger-full-access"` + `justification` 重试一次，由审批者决定是否放行（`sandbox.ts:118-143` 把这些包装成 `FS_SANDBOX_DENIED`）。**注意这里没有改动任何真实文件**：本说明只做机制梳理。

### 7.6 定位机制与"读前先改"的关系

`edit` 的系统提示词写着 "Read a file before editing it unless you just created or edited it in this session"，但**强制**来自可选插件 `dsh-fs-observation-policy`：

* 它是 waterfall 的**单槽决策者**：未见 → `FS_NOT_OBSERVED`，缺失 → `FS_NOT_FOUND`，存在 → `{ version }` 版本守卫。
* `dsh-base` 默认把它设为 `disabled: true`（`docs/subsystems/filesystem.zh.md:7`），所以发行版默认是"无条件原子编辑"，只剩提示词在约束行为；需要强制先读的部署把该行改成 `disabled: false`。

---

## 8. 消息结构总表

### 8.1 内部词汇（`packages/llm/llm/src/types.ts`）

```ts
type ContentBlock = TextBlock | ReasoningBlock | ImageBlock | FileBlock
                 | ToolCallBlock | ToolAdditionBlock | ToolRemovalBlock
// ToolCallBlock: { type:'tool-call', id: ToolCallId, name: string, arguments: string }  ← 原始 JSON 串

type Message = SystemMessage | DeveloperMessage | UserMessage | AssistantMessage | ToolResultMessage
// tool 结果不是内容块，而是一等 ToolResultMessage：
// { role:'tool', toolCallId, content: ContentBlock[], isError?: boolean, source:{kind:'tool', callId} }
```

### 8.2 线上词汇（DeepSeek Messages 子集）

```
请求块：text | image | thinking | tool_use | tool_result | tool_addition | tool_removal | system(role)
响应块：text | thinking(+signature) | tool_use（input 通过 input_json_delta 分片拼 JSON 串）
结束原因：end_turn | stop_sequence | tool_use | max_tokens | refusal
```

### 8.3 事件时间线（一次两工具调用）

| 序 | Session 事件 | 关键字段 |
|---|---|---|
| 1 | `turn/start` | `turn: 1` |
| 2 | `user/message` | 用户原文 |
| 3 | `step/start` | `step: 1` |
| 4 | `request/header` | `config{provider,model…}` + `tools[]` |
| 5 | `system/message` | 渲染后的提示词（仅首步/变化时） |
| 6 | `assistant/message` | `content:[text, tool-call]` + `stream` + `usage` |
| 7 | `tool/call` | `callId, name:'read', arguments:'{"file_path":…}'` |
| 8 | `tool/result` | `ToolResultMessage` + `meta{path,offset,lines,totalLines,lang}` |
| 9 | `step/end` → `step/start` | 工具欠下一次请求 |
| 10 | `request/header`（`change`/`series` 规则） | 只有信封变化时才写新快照 |
| 11 | `assistant/message` | `content:[text, tool-call(name:'edit')]` |
| 12 | `tool/call` / `tool/result` | `The file … has been updated successfully.` + `meta{diffs}` |
| 13 | `step/end` → `step/start` | 再一次 |
| 14 | `assistant/message` | 纯 `text`，`finish.kind='stop'` |
| 15 | `step/end` → `turn/end` | 不再欠工作 |

---

## 9. 失败与恢复路径（同样走结构，不走特例）

| 情形 | 表现 | 机制 |
|---|---|---|
| 参数不合法 | `isError` 工具结果 `invalid arguments: …` | `ToolArgsError`（schema.ts:462） |
| 定位失败 | `old_string was not found / matched N times` | `FS_EDIT_NOT_FOUND` / `FS_AMBIGUOUS_EDIT` |
| 文件已变 | `cannot edit "…": file changed since it was read` | `FS_STALE_VERSION`（版本守卫） |
| 策略拒绝 | `[sandbox: file access denied under …]` | `FS_SANDBOX_DENIED` + 升级提示 |
| 流中断/异常 | `assistant/attempt` 落盘（无 surface 消息），`agent/request-error` 决定是否重试 | `LlmFailure`，一次适配器调用 = 一次提供方尝试 |
| 空回答 | `EMPTY_RESPONSE` 可重试错误 | `translate.ts:163` |
| 截断 | `max-tokens` 丢弃全部工具调用 | `BlockAssembler` 同步裁剪 replayState |
| 取消 | 已交付的文本/推理前缀以 `interrupted: true` 落盘 | 未 dispatch 的 tool-call 不出现 |

---

## 10. 设计取舍小结

1. **日志是唯一真源**：模型看到的一切都能从事件重建，重放/分叉/压缩/遥测共用一套事实。
2. **提示词是消息而非请求字段**：因此可以按"历史内更新"路由追加新 system 消息，保留 provider 的 prompt cache 前缀。
3. **定位靠字面量 + 唯一性 + 版本守卫**：把"猜坐标"换成"可验证的匹配"，失败可读、可自纠。
4. **模型可见内容与展示元数据分离**：`render()` 给模型一句话，`meta` 给 UI 精确 diff，互不污染。
5. **一切能力可替换**：换 adapter 改线上协议，换 `ctx.fs` 提供方（远程沙箱）连 `read/edit` 的落点一起搬走，工具代码不动。

---

## 附：证据文件清单（均在 `C:\Users\user002\AppData\Roaming\npm\node_modules\@deepseek-ai\dsh\`）

| 主题 | 文件 |
|---|---|
| 架构 / 轮次流程 | `docs/architecture.zh.md`（§轮次流程 89-124） |
| 消息与流式词汇 | `docs/subsystems/llm-streaming.zh.md`、`node_modules/@deepseek-ai/dsh-llm/lib/types/{message,types}.d.ts` |
| 系统提示词 | `docs/subsystems/system-prompt.zh.md` |
| 会话事件 | `docs/subsystems/session.zh.md`（事件表 28-175） |
| 工具流水线 | `docs/tool-execution-pipeline.zh.md`、`docs/subsystems/tools.zh.md` |
| 文件系统与观测策略 | `docs/subsystems/filesystem.zh.md` |
| 线上协议（请求） | `node_modules/@deepseek-ai/dsh-llm-deepseek/src/{serialize,wire-types}.ts` |
| 线上协议（响应） | `node_modules/@deepseek-ai/dsh-llm-deepseek/src/{sse,translate}.ts` |
| read/write/edit/apply_patch | `node_modules/@deepseek-ai/dsh-tool-fs/src/{read,write,edit,apply-patch,read-render,sandbox,mutation-result}.ts` |
| 字面量匹配与原子写 | `node_modules/@deepseek-ai/dsh-fs-local/src/{index,fsio}.ts` |
| 沙箱拒绝标记 | `node_modules/@deepseek-ai/dsh-sandbox/src/escalation.ts` |
| schema 编译与校验 | `node_modules/@deepseek-ai/dsh-tools/src/schema.ts` |
