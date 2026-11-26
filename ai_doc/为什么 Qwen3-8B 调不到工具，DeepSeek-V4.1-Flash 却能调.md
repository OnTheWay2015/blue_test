# 为什么 Qwen3-8B 调不到工具，DeepSeek-V4.1-Flash 却能调

> 记录时间：2026-11-24 · 基于 `@deepseek-ai/dsh` **v0.2.2-rc.5**（npm 安装版）+ `@siliconflow-official/dsh-llm-siliconflow` **v0.2.0-rc.3**
> 采集方式：随包源码（`dsh-llm`、`dsh-agent-loop`）+ 适配器 README + 运行时 Inspect + 厂商文档
> 结论针对当前这台机器的 `web` profile；换 provider、换模型、换服务端部署后需重新核对。
> 文中标注「未实测」的条目，是沙箱内 TLS 出网被拦（`schannel: SEC_E_NO_CREDENTIALS`）导致无法直连验证的推断。

---

## 1. 结论

**工具不是按模型开关的。**

DSH 对每个模型都发送同一份工具 schema，而且**从不发送 `tool_choice`** —— harness 没有“逼模型调用工具”的能力。所以差别不在 DSH，而在 **模型 / 服务端到底有没有返回 `tool_calls`**：

| 模型 | 路由 | 返回 | 表现 |
|---|---|---|---|
| DeepSeek-V4.1-Flash | `deepseek-account`（DeepSeek 官方 API） | `tool_calls` | 工具被真正执行 |
| Qwen/Qwen3-8B | `siliconflow`（硅基流动，OpenAI 兼容） | 纯文本 | 只回答，不调工具 |

一句话：**不是 Qwen 被拿走了工具，是它没有把工具用起来；而“用不用”只能由模型/服务端决定。**

---

## 2. 现场环境

| 项 | 值 |
|---|---|
| DSH 版本 | `0.2.2-rc.5` |
| profile | `web` |
| 默认模型 | `deepseek-account` / `deepseek-flash`（`agent-default-model`） |
| 已装 LLM 适配器 | `@deepseek-ai/dsh-llm-deepseek-api-key`、`@deepseek-ai/dsh-llm-pi-ai`（`providers: {}` 空）、`@siliconflow-official/dsh-llm-siliconflow` |
| `Qwen/Qwen3-8B` 的 id 写法 | 与硅基流动一致（OpenRouter 为小写 `qwen/qwen3-8b`，DashScope 为 `qwen3-8b`），故判定走 `siliconflow` 路由 |
| 会话工具规模 | 30+ 个（含 MCP、free-search 系列），schema 文本量不小 |

---

## 3. DSH 侧：工具一直都在，且无法强制

| 事实 | 依据 |
|---|---|
| 每个 step 的请求都带完整工具数组 | `GenerateOptions.tools`：`/** Tool schemas (adapters map to the provider's tools field). */` — `dsh-llm/src/types.ts:583` |
| 模型目录里**没有**“是否支持工具”这种能力位 | `LlmModelInfo` 只有 `id`/`name`/`inputModalities`/`badge` 等字段；能力校验只覆盖 context window、输出上限、reasoning effort、输入模态、`systemPromptUpdate` 模式 |
| sampling 只有 `temperature` / `maxTokens` / `stop`，**没有 `tool_choice`** | `dsh-llm/README.md` Known limitations：“`GenerateOptions` sampling is `temperature`/`maxTokens`/`stop` only — no `tool_choice`, `top_p`, or penalty fields” |
| 硅基流动适配器同样“未映射 `tool_choice`” | `dsh-llm-siliconflow/README.md` 第 187 行（同 pi-ai、DeepSeek 双胞胎） |
| 硅基流动适配器**从不发** `thinking` / `thinking_budget` / `reasoning_effort` | 同上第 143 行；“线上格式说明”明确只发 OpenAI 兼容字段 |
| 适配器把 `options.tools` 原样映射为 `tools[]` | `lib/types-*.js` 的 `serializeRequest()`：`type:'function', function:{name, description, parameters}`，有工具才带字段 |

### 3.1 顺带排除一个误会：`toolUpdate`

profile 里给 `deepseek-flash` 配了：

```yaml
- id: deepseek-flash
  name: DeepSeek-V4.1-Flash
  systemPromptUpdate: in-history
  toolUpdate: addition-only
```

这两个字段**不是**“给它开工具”的开关，只决定会话中途工具集变化时如何投影进历史（与 prompt 缓存复用有关）。Qwen 那边不配这两个字段，工具一样会发出去。

### 3.2 因此 harness 的行为边界

- 能做：声明工具、把模型返回的 `tool_calls` 交给守卫后的工具管道执行、把结果写回历史。
- 不能做：指定 `tool_choice`、强制某个工具、替模型“决定调用”。
- 所以模型不选工具时，DSH 只能拿到一段普通文本 —— 表现就是“只做回答”，**而且不会报错**。

---

## 4. 为什么 Qwen/Qwen3-8B 只回答

按可能性排序：

### 4.1 服务端没有给这个模型开 tool-call 解析（**已被实测推翻**）

> ⚠ **2026-11-24 实测更正**：用 §10 的探针脚本对 `Qwen/Qwen3-8B` 实跑，两轮都返回了合法的 `tool_calls`
> （`get_weather({"city":"北京"})`），说明硅基流动**确实**为该模型启用了工具调用，本节原先的推断不成立。
> 真实原因见 §11：**能返回 tool_calls ≠ 在多工具会话里会主动调用**。
> 下列内容仅保留为“当时依据文档做出的推断”的记录。

硅基流动官方 [Function Calling 文档](https://docs.siliconflow.com/cn/userguide/guides/function-calling) 的“支持模型列表”里：

- DeepSeek 系列：`DeepSeek-R1`、`DeepSeek-V3`、若干 `R1-Distill-*`
- Qwen 系列：只列到 `Qwen2.5-72B/32B/14B/7B-Instruct`
- GLM 系列：`GLM-Z1-32B`、`GLM-4-32B`、`GLM-4-9B`

**没有 Qwen3-8B（也没有任何 Qwen3）**。文档注明“支持的模型列表在不断调整中”，所以这只能算强提示，最终要实测确认（见 §5）。

机制上：OpenAI 兼容层会照单全收 `tools` 字段，但推理引擎未启用 Hermes 解析器时，`tools` 被静默忽略 —— 请求成功、不报错、只出一段文本。这一机制真实存在，只是**不适用于本机这个模型**。

### 4.2 Qwen3 是混合思考模型，而 DSH 关不掉思考

- 硅基流动把 [Qwen/Qwen3-8B 归类为「推理模型」](https://docs.siliconflow.com/cn/userguide/capabilities/reasoning)，默认产出 `reasoning_content` + `content`。
- Qwen 官方 [函数调用指南](https://qwen.readthedocs.io/zh-cn/latest/framework/function_call.html) 里，自托管要显式开解析器，且示例在**非思考模式**下用工具：

  ```bash
  vllm serve Qwen/Qwen3-8B --enable-auto-tool-choice --tool-call-parser hermes --reasoning-parser deepseek_r1
  ```

  ```python
  extra_body={"chat_template_kwargs": {"enable_thinking": False}}  # 默认是 True
  ```

- 而 DSH 的硅基流动适配器从不发 `enable_thinking`，等于把思考模式完全交给服务端默认值。

> 注：阿里云文档只说明「思考模式下 `tool_choice` 不支持 `required`/object」，并未说思考模式完全不能工具调用；所以这一条是**劣化因素**，不是唯一原因。

### 4.3 8B 模型 + 超长工具清单，本身就容易“直接答”

本会话工具 30+ 个，schema 加 agent 系统提示是数千 token 的约束。小模型的工具选择率随工具数量与 schema 复杂度明显下降；DeepSeek-V4.1-Flash 是专门为 agentic 工具调用训练的，同样清单下选择更稳定。

---

## 5. 怎么确认到底是哪一层

### 5.1 裸调一次，看有没有 `tool_calls`（最快）

以下为 bash / Git Bash / WSL 形态（`-d` 里的 JSON 用单引号包住，可直接粘）：

```bash
curl -s https://api.siliconflow.cn/v1/chat/completions \
  -H "Authorization: Bearer $SILICONFLOW_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "Qwen/Qwen3-8B",
    "messages": [{"role":"user","content":"北京天气怎么样？"}],
    "tools": [{
      "type": "function",
      "function": {
        "name": "get_weather",
        "description": "查询指定城市天气",
        "parameters": {"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}
      }
    }],
    "stream": false
  }'
```

> ⚠ **Windows PowerShell 5.1 不能直接粘这条。** 它把传给原生 `curl.exe` 的参数重新拼装时会剥掉内层双引号，
> 上面的 JSON 会变成 `{model:Qwen/..., messages:[...]}` 这种非法体。正确写法见 §9.2 / §9.3（payload 落文件 + `--data-binary @file`）。

- `choices[0].message.tool_calls` **为空** → 服务端/模型没有发起，与 DSH 无关（对应 §4.1 / §4.2）。
- 有 `tool_calls` 但格式异常 → 再看 §5.3。
- 把 `model` 换成 `deepseek-ai/DeepSeek-V4.1-Flash` 做对照，能直接看出是“模型差异”还是“接口差异”。
- 要一次看全 `auto` / `required` 两轮判定，直接用 `test_deepseek_tools.ps1`（§9.4）。

### 5.2 看 DSH 会话日志

`~/.dsh/sessions/<workspace>/<session-id>/session.v4.jsonl`：

- `request/header` 事件里有当次请求的 tools 快照（证明工具确实发出去了）。
- 模型响应块里有没有 `tool-call` 块，就是 DSH 收到的全部真相。

### 5.3 用错误形态反推

- 模型**真返回了** `tool_calls` 但参数不合法 → DSH 会报参数校验 / 工具执行错误。
- 你**没见到**任何这类错误 → 说明它压根没发 `tool_calls`，不是“发了被 DSH 拒了”。

---

## 6. 想让它真正调工具

1. **换支持 function calling 的模型做 agent 任务**：DeepSeek-V4.1-Flash，或硅基流动列表里的 `Qwen2.5-*-Instruct` / GLM 系列。
2. **必须用 Qwen3-8B 时**：
   - 换一个开了 tool parser 的服务端部署（vLLM 的 `--enable-auto-tool-choice --tool-call-parser hermes`）；
   - 或在请求侧关掉 thinking（`enable_thinking: false`）—— 但在 DSH 里做不到，需要改适配器或走自建网关；
   - 同时在 DSH 里**精简工具**：禁用 MCP、`dsh-free-search` 里用不到的平台/命令，小模型对工具数量极其敏感。
3. **不要去找“给某个模型打开工具”的开关** —— 没有这个开关，也不需要；工具从一开始就在请求里。

---

## 7. 证据与出处

| 类型 | 位置 |
|---|---|
| 工具字段定义 | `dsh-llm/src/types.ts:583`（`tools?: ToolSchema[]`） |
| 模型能力位（无工具位） | `dsh-llm/src/types.ts:369`（`LlmModelInfo`） |
| 无 `tool_choice` 的官方说明 | `dsh-llm/README.md:180`（Known Limitations and Deferred Work） |
| 适配器 `serializeRequest` 只发 tools/temperature/max_tokens/stop | `dsh-llm-siliconflow/lib/types-*.js` |
| 适配器不发 thinking、未映射 tool_choice | `dsh-llm-siliconflow/README.md` 第 143、187 行 |
| `toolUpdate` 语义（缓存投影，非工具开关） | `dsh-llm-deepseek/src/*.ts`、`dsh-agent-loop/src/agent.ts` |
| 硅基流动 Function Calling 支持模型列表 | <https://docs.siliconflow.com/cn/userguide/guides/function-calling> |
| 硅基流动把 Qwen3-8B 归为推理模型 | <https://docs.siliconflow.com/cn/userguide/capabilities/reasoning> |
| Qwen3 自托管工具调用参数 | <https://qwen.readthedocs.io/zh-cn/latest/framework/function_call.html> |

---

## 8. 未验证项

- ~~**硅基流动当前是否已给 Qwen3-8B 开 function calling**~~ → **2026-11-24 已实测解决**：探针返回了合法 `tool_calls`，说明服务端支持；§4.1 的“未开放”推断不成立，真实原因是模型在真实会话里不主动调用（见 §11）。
- **Qwen/Qwen3-8B 在硅基流动默认是否处于思考模式**：文档归类为推理模型，但请求默认值未实测。
- 若 `Qwen/Qwen3-8B` 实际不是走 `siliconflow` 路由（例如自建网关或第三方聚合），本文 §4.1 的厂商结论需替换为该网关的说明，§3、§5 的判定方法仍然成立。

---

## 9. 附：curl 复现与 PowerShell 探针

### 9.1 测试用 payload

把下面的内容存成 `tool_probe_payload.json`（工作区里已有一份同内容的文件可直接用）：

```json
{
  "model": "Qwen/Qwen3-8B",
  "messages": [
    { "role": "user", "content": "北京现在天气怎么样？请调用工具查询后再回答。" }
  ],
  "tools": [
    {
      "type": "function",
      "function": {
        "name": "get_weather",
        "description": "查询指定城市的实时天气。凡是涉及天气的问题，都必须先调用它再回答。",
        "parameters": {
          "type": "object",
          "properties": {
            "city": { "type": "string", "description": "城市名，例如：北京" }
          },
          "required": ["city"]
        }
      }
    }
  ],
  "tool_choice": "auto",
  "stream": false
}
```

设计要点：

- 问的是**天气**——模型只凭记忆答不准，最容易被逼出工具调用；
- `tool_choice` 单独一轮测 `auto`，一轮测 `required`，用来区分“不支持”和“不主动”（见 §9.4）；
- 文件用 **UTF-8 无 BOM** 存：curl 按字节发送，BOM 会让 JSON 开头多出 `EF BB BF` 而可能被服务端判为非法。

### 9.2 PowerShell 5.1 的引号坑（已实测）

Windows PowerShell 5.1 在把参数交给原生 `curl.exe` 时会重拼命令行、**剥掉内层双引号**，内联 JSON 会被悄悄改坏。实测（5.1.19041，用本地回显服务抓取实际发出的 body）：

| 写法 | 实际到达服务端的 body | 结果 |
|---|---|---|
| `-d '{"model":"m"}'` | `{model:m}` | ❌ 引号被剥，JSON 非法 |
| `-d '{\"model\":\"m\"}'` | `{"model":"m"}` | ✅ 靠 `\"` 转义救回 |
| `--data-raw '{"model":"m"}'` | `{model:m}` | ❌ 同上 |
| `--data-raw '{\"model\":\"m\"}'` | `{"model":"m"}` | ✅ |
| `--json '{"model":"m"}'` | `{model:m}` | ❌ 同上 |
| `--data-binary "@payload.json"` | 与文件逐字节一致（620/620） | ✅ **推荐** |

结论：**在 Windows PowerShell 5.1 上一律用 payload 文件 + `--data-binary "@file"`**，别内联 JSON；bash / Git Bash / WSL 没有这个问题（pwsh 7.3+ 据官方说明已改为标准参数传递，本机只有 5.1，未实测）。

另外，5.1 处理 UTF-8 的响应体/文件要显式指定编码，否则中文会被按 GBK 解码成乱码（甚至让 `ConvertFrom-Json` 报错）。稳妥做法是先落文件再按 UTF-8 读：

```powershell
curl.exe -s -X POST "https://api.siliconflow.cn/v1/chat/completions" `
  -H "Content-Type: application/json; charset=utf-8" `
  -H "Authorization: Bearer $env:SILICONFLOW_API_KEY" `
  --data-binary "@F:\work\blue_test\ai_doc\tool_probe_payload.json" `
  -o F:\work\blue_test\ai_doc\_resp.json

$r = [System.IO.File]::ReadAllText('F:\work\blue_test\ai_doc\_resp.json', [System.Text.Encoding]::UTF8) | ConvertFrom-Json

$r.choices[0].finish_reason
$r.choices[0].message.tool_calls          # 空 = 没调工具；非空 = 调了
$r.choices[0].message.content             # 没调工具时看它回了什么
$r.choices[0].message.reasoning_content   # 推理模型才有
```

若坚持直接管道 `| ConvertFrom-Json`，先设好 `[Console]::OutputEncoding = [System.Text.Encoding]::UTF8`。

### 9.3 三种 shell 的 curl 命令

bash / Git Bash / WSL：

```bash
curl -s https://api.siliconflow.cn/v1/chat/completions \
  -H "Content-Type: application/json; charset=utf-8" \
  -H "Authorization: Bearer $SILICONFLOW_API_KEY" \
  --data-binary @tool_probe_payload.json
```

Windows PowerShell 5.1（注意续行是反引号 `` ` ``，不是 `\`）：

```powershell
curl.exe -s -X POST "https://api.siliconflow.cn/v1/chat/completions" `
  -H "Content-Type: application/json; charset=utf-8" `
  -H "Authorization: Bearer $env:SILICONFLOW_API_KEY" `
  --data-binary "@F:\work\blue_test\ai_doc\tool_probe_payload.json"
```

cmd.exe（续行是 `^`，环境变量用 `%VAR%`）：

```bat
curl.exe -s -X POST "https://api.siliconflow.cn/v1/chat/completions" ^
  -H "Content-Type: application/json; charset=utf-8" ^
  -H "Authorization: Bearer %SILICONFLOW_API_KEY%" ^
  --data-binary "@tool_probe_payload.json"
```

### 9.4 PowerShell 探针脚本 `test_deepseek_tools.ps1`

curl 只能看一轮。要一次判定「支不支持 / 主不主动」，用工作区里的脚本，它对每个模型连发两轮（`auto` → `required`）并按返回自动下结论（**脚本全文见 §10**）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\test_deepseek_tools.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\test_deepseek_tools.ps1 -Models "Qwen/Qwen3-8B","deepseek-ai/DeepSeek-V4.1-Flash"
```

| 参数 | 默认 | 作用 |
|---|---|---|
| `-Models` | `Qwen/Qwen3-8B` | 可传多个，做模型对照 |
| `-BaseUrl` | `https://api.siliconflow.cn/v1` | 换成任意 OpenAI 兼容端点（含本地 mock） |
| `-ApiKey` | `$env:SILICONFLOW_API_KEY` | 空则回退到脚本内明文 key（建议改成环境变量） |
| `-SkipRequired` | 关 | 只跑 `auto` 一轮 |
| `-ShowRaw` | 关 | 额外打印原始请求/响应 |

判定矩阵（脚本输出与本文结论一一对应）：

| 现象 | 结论 | 对应章节 |
|---|---|---|
| `auto` 就返回 `tool_calls` | ✅ 支持，且模型主动调用 | 正常 |
| 只有 `required` 返回 `tool_calls` | ⚠ 支持工具，但模型不主动 | §4.3 |
| `required` 返回 400，`auto` 无调用 | ⚠ 服务端拒绝 required，大概率未开放工具调用 | §4.1 / §4.2 |
| `auto`、`required` 都只回文本 | ❌ 服务端疑似静默忽略 tools，或模型不会用工具 | §4.1 |
| 全部请求失败 | ⚠ 网络 / key / endpoint 问题 | — |

脚本的关键实现：

- 请求体按 **UTF-8 字节**发送并声明 `charset=utf-8`，避免 5.1 下中文变问号；
- 从 `choices[0].message.tool_calls` 取调用，校验 `function.arguments` 是否是合法 JSON；
- 失败时打印 `finish_reason` 与 `content` / `reasoning_content` 预览；
- 脚本存为 **UTF-8 with BOM**，否则 Windows PowerShell 5.1 会按 GBK 解析中文并报语法错；
- 执行策略受限时用 `-ExecutionPolicy Bypass` 启动。

### 9.5 本次自测记录

| 场景 | 观测 | 说明 |
|---|---|---|
| 本地 mock（返回 `tool_calls`） | `HTTP 200 · finish_reason=tool_calls`；`get_weather({"city":"北京"}) [参数是合法 JSON]` | ✅ 分支正常 |
| 本地 mock（只回文本） | 两轮均无 `tool_calls`，打印 content 预览 | ❌ 分支正常 |
| 真实 `api.siliconflow.cn` | `schannel: SEC_E_NO_CREDENTIALS` / 连接被关闭 | 沙箱 TLS 出网被拦，只能跑“请求失败”分支；换成正常网络即可实调 |
| 5.1 内联 JSON（5 种写法） | 见 §9.2 表 | 内联基本都被剥引号，文件形态稳定 |

离线自测脚本 `mock_siliconflow.ps1`（本地 TcpListener 假端点，`-Mode tool|text`）可以复现上面两条成功路径，不消耗 API 额度。

### 9.6 测试结果怎么回填本文

- 若实测 ❌ → 印证 §4.1：服务端没给该模型开 tool-call 解析，`tools` 被忽略，全文结论成立；
- 若实测 ⚠（仅 `required` 有）→ 服务端支持、模型不主动，重点转向 §4.3：精简工具、换模型或加强提示；
- 若实测 ✅ → 前面的推断不成立，问题在 DSH 侧的调用配置或上下文，回到 §3 / §5.2 查会话日志里的 `request/header`。

---

## 10. 附录：`test_deepseek_tools.ps1` 全文

保存为 **UTF-8 with BOM**（Windows PowerShell 5.1 读无 BOM 的 UTF-8 会按 GBK 解析中文并报语法错），然后：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\test_deepseek_tools.ps1
```

### 10.1 运行时报「未对文件进行数字签名」

直接 `.\test_deepseek_tools.ps1` 报这个错，说明当前 shell 的执行策略是 `AllSigned`（脚本必须带数字签名才能加载），和脚本本意无关。三种处理：

```powershell
# 1) 单次绕过：只对这次子进程生效，不改系统设置（推荐）
powershell -NoProfile -ExecutionPolicy Bypass -File .\test_deepseek_tools.ps1

# 2) 当前窗口临时放行：只影响这个 PowerShell 窗口
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\test_deepseek_tools.ps1

# 3) 脚本是从网上/聊天里另存下来的：先解除"来自 Internet"标记
Unblock-File .\test_deepseek_tools.ps1
```

先确认是哪一层策略在拦：

```powershell
Get-ExecutionPolicy -List
```

- 只有 `CurrentUser` / `LocalMachine` 是 `AllSigned` → 上面的 1、2 都能用；想长期省事可 `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`（不需要管理员）。
- `MachinePolicy` 或 `UserPolicy` 显示 `AllSigned` → 组策略下发，`-ExecutionPolicy` 参数会被忽略，只能找管理员改，应急可用下面的方式绕过"文件加载"本身（会跳过策略检查，仅在自己确认过内容的脚本上用）：

  ```powershell
  powershell -NoProfile -Command "& { Get-Content .\test_deepseek_tools.ps1 -Raw | Invoke-Expression }"
  ```

脚本结构：

| 部分 | 作用 |
|---|---|
| `param` | `-Models` / `-BaseUrl` / `-ApiKey` / `-SkipRequired` / `-ShowRaw` |
| 编码设置 | `chcp 65001` + `[Console]::OutputEncoding`，保证中文输出不乱码 |
| `$tools` | 声明 `get_weather(city)`，提示词问天气以逼出工具调用 |
| `Get-ToolProbe` | 发一轮请求，返回 `Ok/Status/FinishReason/Calls/Content/Reasoning/Error` |
| `Show-ToolProbe` | 打印 `tool_calls`（含参数 JSON 校验）或文本预览 |
| 主循环 | 每个模型跑 `auto` + `required` 两轮，按结果落结论并汇总 |

```powershell
# test_deepseek_tools.ps1
# 原 test_deepseek.ps1 的升级版：不再只验证「能不能答」，而是验证「能不能调用 tools」。
#
# 用法：
#   .\test_deepseek_tools.ps1
#   .\test_deepseek_tools.ps1 -Models "Qwen/Qwen3-8B","deepseek-ai/DeepSeek-V4.1-Flash"
#   .\test_deepseek_tools.ps1 -ApiKey "sk-..."      # 或先设置环境变量 $env:SILICONFLOW_API_KEY
#   .\test_deepseek_tools.ps1 -SkipRequired         # 只跑 tool_choice=auto
#   .\test_deepseek_tools.ps1 -ShowRaw              # 额外打印原始请求/响应
#
# 判定逻辑：
#   auto 就返回 tool_calls        -> 完全支持，模型主动用工具
#   仅 required 返回 tool_calls   -> 支持工具，但模型不主动选，需要提示/强制
#   required 报 400               -> 服务端拒绝 tool_choice=required（可能只是限制 required，未必完全不支持 tools）
#   两种都只返回文本              -> 服务端疑似静默忽略 tools，或模型完全不用工具
#
# ⚠ 下面第 36 行回退的明文 key 是原脚本里留的：建议改用环境变量，并尽快到控制台轮换该 key。

[CmdletBinding()]
param(
    [string[]] $Models       = @('Qwen/Qwen3-8B'),
    [string]   $BaseUrl      = 'https://api.siliconflow.cn/v1',
    [string]   $ApiKey       = $env:SILICONFLOW_API_KEY,
    [switch]   $SkipRequired,
    [switch]   $ShowRaw
)

# 强制控制台输出 UTF-8
chcp 65001 | Out-Null
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

# 没有显式传入、环境变量也为空时，回退到原脚本里的 key
if ([string]::IsNullOrWhiteSpace($ApiKey)) {
    $ApiKey = 'sk-wqbrhkcpzfpkddnsxvylxbrifwpfqshmwxpnmwqoaiobaxfe'
}

$headers = @{
    'Content-Type'  = 'application/json; charset=utf-8'
    'Authorization' = "Bearer $ApiKey"
}
$uri = "$BaseUrl/chat/completions"

# 测试用工具：天气是模型「只凭记忆答不准」的信息，最能逼出工具调用
$tools = @(
    @{
        type     = 'function'
        function = @{
            name        = 'get_weather'
            description = '查询指定城市的实时天气。凡是涉及天气的问题，都必须先调用它再回答。'
            parameters  = @{
                type       = 'object'
                properties = @{
                    city = @{ type = 'string'; description = '城市名，例如：北京' }
                }
                required   = @('city')
            }
        }
    }
)

$userPrompt = '北京现在天气怎么样？请调用工具查询后再回答。'

function Get-ToolProbe {
    param(
        [Parameter(Mandatory)][string] $Model,
        [Parameter(Mandatory)][string] $Choice
    )

    $payload = @{
        model       = $Model
        messages    = @( @{ role = 'user'; content = $userPrompt } )
        tools       = $tools
        tool_choice = $Choice
        stream      = $false
    }

    $probe = [pscustomobject]@{
        Model        = $Model
        Choice       = $Choice
        Ok           = $false
        Status       = $null
        FinishReason = $null
        Calls        = @()
        Content      = $null
        Reasoning    = $null
        Error        = $null
        ErrorDetail  = $null
    }

    $body  = $payload | ConvertTo-Json -Depth 12
    # 用 UTF-8 字节发送，避免中文在 5.1 的默认编码下变成问号
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($body)

    if ($ShowRaw) {
        Write-Host "`n----- REQUEST ($Model / tool_choice=$Choice) -----" -ForegroundColor DarkGray
        Write-Host $body -ForegroundColor DarkGray
    }

    try {
        $resp = Invoke-RestMethod -Uri $uri -Method Post -Headers $headers -Body $bytes -TimeoutSec 120

        if ($ShowRaw) {
            Write-Host "----- RESPONSE -----" -ForegroundColor DarkGray
            $resp | ConvertTo-Json -Depth 12 | Write-Host -ForegroundColor DarkGray
        }

        $probe.Ok     = $true
        $probe.Status = 200

        $choice0            = @($resp.choices)[0]
        $msg                = $choice0.message
        $probe.FinishReason = [string]$choice0.finish_reason
        $probe.Calls        = @($msg.tool_calls | Where-Object { $null -ne $_ })
        $probe.Content      = [string]$msg.content
        $probe.Reasoning    = [string]$msg.reasoning_content
    }
    catch {
        $probe.Error = $_.Exception.Message
        if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
            $probe.Status = [int]$_.Exception.Response.StatusCode
        }
        $raw = $_.ErrorDetails.Message
        if ($raw) {
            try   { $probe.ErrorDetail = $raw | ConvertFrom-Json | ConvertTo-Json -Depth 10 }
            catch { $probe.ErrorDetail = $raw }
        } elseif ([string]::IsNullOrWhiteSpace($probe.Error)) {
            $probe.Error = $_.Exception.Message
        }
    }

    return $probe
}

function Show-ToolProbe {
    param([Parameter(Mandatory)] $Probe)

    Write-Host "`n=== $($Probe.Model)  ·  tool_choice=$($Probe.Choice) ===" -ForegroundColor Cyan

    if (-not $Probe.Ok) {
        if ($Probe.Status) {
            Write-Host "❌ 请求失败（HTTP $($Probe.Status)）" -ForegroundColor Red
        } else {
            Write-Host "❌ 请求失败：传输层错误（未拿到 HTTP 响应）" -ForegroundColor Red
        }
        if ($Probe.ErrorDetail) { Write-Host $Probe.ErrorDetail -ForegroundColor DarkYellow }
        elseif ($Probe.Error)   { Write-Host $Probe.Error -ForegroundColor DarkYellow }
        return
    }

    Write-Host "HTTP 200  ·  finish_reason=$($Probe.FinishReason)" -ForegroundColor Green

    if ($Probe.Calls.Count -gt 0) {
        Write-Host "✅ 返回了 $($Probe.Calls.Count) 个 tool_call：" -ForegroundColor Green
        foreach ($call in $Probe.Calls) {
            $name = [string]$call.function.name
            $args = [string]$call.function.arguments
            $note = '参数是合法 JSON'
            try   { $null = $args | ConvertFrom-Json }
            catch { $note = '⚠ 参数不是合法 JSON' }
            Write-Host "   └ $name($args)  [$note]"
        }
    } else {
        Write-Host "⚠ 没有 tool_calls（模型只回了文本）" -ForegroundColor Yellow

        if (-not [string]::IsNullOrWhiteSpace($Probe.Content)) {
            $c = $Probe.Content -replace '\s+', ' '
            if ($c.Length -gt 200) { $c = $c.Substring(0, 200) + '…' }
            Write-Host "   content  : $c"
        }
        if (-not [string]::IsNullOrWhiteSpace($Probe.Reasoning)) {
            $r = $Probe.Reasoning -replace '\s+', ' '
            if ($r.Length -gt 120) { $r = $r.Substring(0, 120) + '…' }
            Write-Host "   reasoning: $r" -ForegroundColor DarkGray
        }
    }
}

Write-Host "Endpoint : $uri"
Write-Host "Models   : $($Models -join ', ')"
Write-Host "Prompt   : $userPrompt"

$verdicts = @()

foreach ($model in $Models) {
    $auto = Get-ToolProbe -Model $model -Choice 'auto'
    Show-ToolProbe -Probe $auto

    $req = $null
    if (-not $SkipRequired) {
        $req = Get-ToolProbe -Model $model -Choice 'required'
        Show-ToolProbe -Probe $req
    }

    $verdict = '⚠ 结论不明确：仅凭 auto 探针无法判定（可去掉 -SkipRequired 再跑）'
    if ($auto.Calls.Count -gt 0) {
        $verdict = '✅ 支持工具调用，且模型会主动调用'
    }
    elseif ($req -and $req.Calls.Count -gt 0) {
        $verdict = '⚠ 支持工具调用，但模型不主动调用（需要提示或强制 tool_choice=required）'
    }
    elseif ($req -and -not $req.Ok -and $req.Status -eq 400) {
        $verdict = '⚠ 服务端拒绝 tool_choice=required，且 auto 没有调用 —— 大概率未开放工具调用（也可能是思考模式限制 required），需查该模型文档'
    }
    elseif ($auto.Ok -and $req -and $req.Ok) {
        $verdict = '❌ auto 与 required 都只返回文本 —— 服务端疑似静默忽略 tools，或该模型不会用工具'
    }
    elseif (-not $auto.Ok -and (-not $req -or -not $req.Ok)) {
        $verdict = '⚠ 探针请求全部失败，无法判定 —— 检查网络、API key、endpoint 与代理设置'
    }

    Write-Host "`n>>> 结论：$verdict" -ForegroundColor Magenta
    $verdicts += [pscustomobject]@{ Model = $model; Verdict = $verdict }
}

Write-Host "`n===== 汇总 =====" -ForegroundColor Cyan
$verdicts | Format-Table -AutoSize
```

### 10.2 输出样例

```text
Endpoint : https://api.siliconflow.cn/v1/chat/completions
Models   : Qwen/Qwen3-8B
Prompt   : 北京现在天气怎么样？请调用工具查询后再回答。

=== Qwen/Qwen3-8B  ·  tool_choice=auto ===
HTTP 200  ·  finish_reason=stop
⚠ 没有 tool_calls（模型只回了文本）
   content  : 北京今天晴，约 8 度。

=== Qwen/Qwen3-8B  ·  tool_choice=required ===
HTTP 200  ·  finish_reason=stop
⚠ 没有 tool_calls（模型只回了文本）
   content  : 北京今天晴，约 8 度。

>>> 结论：❌ auto 与 required 都只返回文本 —— 服务端疑似静默忽略 tools，或该模型不会用工具

===== 汇总 =====

Model         Verdict
-----         -------
Qwen/Qwen3-8B ❌ auto 与 required 都只返回文本 —— 服务端疑似静默忽略 tools，或该模型不会用工具
```

工具调用成功时对应的一轮是这样：

```text
=== Qwen/Qwen3-8B  ·  tool_choice=auto ===
HTTP 200  ·  finish_reason=tool_calls
✅ 返回了 1 个 tool_call：
   └ get_weather({"city":"北京"})  [参数是合法 JSON]
```

> 说明：以上两段是本地 mock 端点（`mock_siliconflow.ps1 -Mode text|tool`）产生的真实输出，
> 不是真实 SiliconFlow 的返回；真实端点需在有正常外网的机器上跑。

---

## 11. 实测补充（2026-11-24）：能返回 `tool_calls` ≠ 会主动调用

### 11.1 现象

| 场景 | 结果 |
|---|---|
| 跑 §10 探针（1 个工具 + 明确要求调用） | ✅ 返回合法 `tool_calls`，参数 `{"city":"北京"}` 通过 JSON 校验 |
| 在 DSH 里问「断电重启后浏览器打不开网页，但 ping 通、QQ 能上，是什么原因」 | ❌ 只给文字解答，不调用任何工具 |

同一模型、同一家服务商，两次表现相反。结论先说：**探针证明的是“能力”，不是“意愿”。**

### 11.2 探针与真实会话的变量对比

| 维度 | 探针 | 真实 DSH 会话 |
|---|---|---|
| 工具数量 | **1 个** | **40+ 个**（含 MCP、schedule、workflow、subagent、free-search 全家桶），工具定义约 5 万字符 ≈ 1.2–1.5 万 token（估算） |
| 提示强度 | “请调用工具查询后再回答”，函数描述写“必须调用” | 普通提问“你查看一下”，无强制 |
| 任务形状 | **单跳**：问天气 → 唯一函数 | **多跳排障**：要先规划 `ipconfig /all` → `nslookup` → `netsh winhttp show proxy` → hosts → 浏览器代理，再据输出判断 |
| `tool_choice` | 第一轮 `auto`、第二轮 `required` | **从不发送**（DSH 未映射，见 §3） |
| 上下文 | 几百 token | 系统提示 + 工具 schema + 历史，数千到上万 token |
| 选错代价 | 无 | 小模型“直接答”看起来更省事 |

### 11.3 真实会话里它为什么不调

1. **工具选择的预算被 40+ 个工具耗尽**：8B 模型在多工具、长 schema 下的选择准确率显著下降，这是最主要原因（对应 §4.3）。
2. **提示不够强**：“是什么原因”是知识型提问，模型很容易理解为“解释一下”，而不是“你去测一遍”。
3. **多跳规划弱**：它不会自发形成“先采集证据、再下结论”的命令序列，而是直接背出常见原因（DNS、代理、hosts、Winsock）。
4. **没有 `tool_choice` 兜底**：DSH 只声明工具，不强制；模型不想调就可以不调，且**不会报错**。
5. **长上下文遵循度下降**：系统提示 + 工具 + 历史一起进模型，越靠后的约束越容易被忽略。
6. **思考模式下容易“想完就答”**：Qwen3 先产 `reasoning_content` 再给 `content`；`finish_reason=stop` 且原因已在文中给出时，就结束了这一轮。

### 11.4 怎么快速验证是哪一个

| 做法 | 若结果变化，说明 |
|---|---|
| 在同样工具集下再跑一次探针（把 40+ 个 schema 塞进 curl） | 从 ✅ 变 ❌ → 主因是**工具数量** |
| 把提问改成“先用 pwsh 运行 `ipconfig /all` 和 `nslookup www.baidu.com`，再根据输出判断” | 开始调用 → 主因是**提示强度/规划**，不是能力 |
| 换 `deepseek-flash` 问同一句 | 会调用 → 主因是**模型能力**，不是 DSH |
| 查会话日志 `request/header` 的 tools 快照 + 响应的 `tool-call` 块 | 确认工具确实发出去、模型确实没发调用 |

### 11.5 想让它真的动手

1. **精简工具**（最有效）：禁用 MCP 桥、free-search 里用不到的平台、team/schedule/workflow/subagent 等，把工具压到 5–10 个。
2. **改提问方式**：给出第一步命令（“先跑 `ipconfig /all`”），模型只需要“接一步”，不需要“想十步”。
3. **换模型**：排障这类多跳任务用 DeepSeek-V4.1-Flash 这类 agentic 模型，差别很大。
4. **加规则**：在 agent preset / 系统提示里写死“系统与网络类问题必须先采集证据再回答”，比每次口头要求更稳。

### 11.6 本文结论修正

- §4.1「服务端没给 Qwen3-8B 开 tool-call 解析」：**已被实测推翻**，服务端支持。
- 正确结论：**能力具备、意愿不足**；主因回到 §4.3（8B + 超长工具清单 + 无 `tool_choice` 强制）。
- 这也说明：**用“工具能不能调通”来判断一个模型是否适合 agent 是片面的**——还要看它在真实工具规模下会不会用。



