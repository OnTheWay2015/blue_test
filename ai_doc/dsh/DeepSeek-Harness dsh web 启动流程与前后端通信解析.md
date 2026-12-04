# DeepSeek\-Harness dsh web 启动流程与前后端通信解析

本文梳理 DeepSeek\-Harness（DSH）中 `dsh web` 命令的完整执行流程，重点说明 Web 服务如何在 Cordis 插件生命周期内启动，并拆解服务端与客户端之间 Remote RPC、SSE 事件流和静态资源三条通信链路，最后说明代码的语言构成。

# dsh web 执行流程

前提：`dsh web` 等价于 `dsh --profile web`；`web` 是一个内置 Profile，不是硬编码写死 HTTP 服务的独立子命令。DSH 主体基于 TypeScript，以 Cordis 插件内核组织能力，会话、LLM、工具、Web 网关、静态 UI 等均以插件或 Bundle 形式组合。

## 入口阶段（CLI）

1. 执行 `dsh web`（或 `npx @deepseek-ai/dsh web`），进入 `@deepseek-ai/dsh` 的 CLI bin 入口。

2. 解析 argv：识别 `web` 作为 profile 名称；合并 `--port`、`--host`、`--no-open` 等选项。

3. 读取 DSH 主目录（`DSH_HOME`）与当前工作目录，定位 `profiles/web/`，读取 profile 元信息、`bundles` 列表与 patch 配置。

4. 配置合成：按顺序叠加 bundle 配置 → profile 本地 patch → 全局 home patch，生成完整的 Cordis 插件树；校验配置 schema，解析依赖声明。

5. 进入 `dsh-app-boot` 引导层，准备 Cordis 上下文，开始内核启动流程。

`web` profile 一般包含两类 Bundle：底座 `dsh-base`（sessions、llm、tools、agent loop、持久化），以及 `dsh-web-app`（HTTP 网关、RPC 远程服务、前端静态资源、页面引导逻辑）。

## Cordis 内核引导（核心装配）

Cordis 不按固定列表顺序加载插件，而是依赖图驱动：插件声明 `inject` 依赖，等待所需服务就绪后才执行 `apply`。

1. 内核初始化空 `ctx`（Cordis Context，服务容器）。

2. 遍历合成后的插件树，逐个实例化插件：读取 `name`、`inject`、`Config`、`apply`；校验配置。

3. 依赖服务尚未就绪的插件进入 pending；依赖就绪后执行 `apply(ctx, config)`，插件向 ctx 注册服务、事件监听器与 effect 清理回调。

4. 底座插件先就位：`ctx.sessions`、`ctx.llm`、`ctx.tools`、`ctx.agents`、存储与事件流。

5. 随后 `dsh-web-app` 相关插件被激活，注册 Web 栈：API gateway / RPC 层、前端静态资源、会话事件分页与流接口。

## Web 服务启动流程（重点）

Web 服务并不是先单独起一个 Express，而是在 Web 插件的 `apply` 内部完成路由注册与 listen。

1. Web 服务插件拿到配置：host 默认 `127.0.0.1`，port 默认 `3080`，可被命令行参数覆盖。

2. 创建内置 HTTP server，挂载中间件：静态 assets、API 路由与远程 RPC 分发、会话事件分页/流接口、基础健康检查与错误处理、本地安全 CORS 策略。

3. `server.listen(host, port)` 绑定端口，开始接受连接；绑定成功后向终端输出 `http://127.0.0.1:3080`。

4. 条件打开浏览器：判断不是 SSH 转发场景且未传 `--no-open` 时，调用系统默认浏览器打开该地址。

5. 进程保持存活，Cordis 上下文持续在线；插件继续响应事件，接收前端任务并送入 `ctx.agents` / agent loop。

## 运行时：前端 ↔ 后端

浏览器加载 `index.html`，读取 `window.__DSH_BOOT__`，启动一个轻量的客户端 Cordis；通过网关 RPC 调用 host 侧服务：创建 workspace、session、发送 prompt、拉取 event 序列。所有任务统一走 agent loop，不会绕过会话事件日志。

## 整体时序简图

```text
dsh web
  → CLI parse argv, map to --profile web
  → load profile + bundles + patches
  → compose final cordis plugin tree
  → cordis kernel bootstrap, resolve dependency graph
  → base plugins: sessions, llm, tools, agents
  → web-app plugin apply
      → create http server
      → mount static + api gateway + remote rpc
      → server.listen(127.0.0.1:3080)
      → print url, optionally open browser
  → process stays running, handle requests / agent turns
```

## 关键要点

- `web` 是 profile，不是硬编码独立命令；同一套启动内核也可以跑 `headless`、`sdk` 等 profile。

- Web server 是 Cordis 插件生命周期的一部分：插件 `apply` 里注册服务并监听端口；插件卸载时，effect 自动关闭 server。

- API 不是简单路由转发，而是“远程化 Cordis 服务”：host 标记 `@Remote`，构建期生成 client/server 编解码，前端调用看起来像直接调用 ctx 服务。

- 默认绑定 `127.0.0.1`，不对外网暴露；端口冲突时需显式 `--port`。

# 服务端与客户端通信机制

DSH 前后端通信不是普通手写 REST，而是 Cordis Remote RPC \+ SSE 事件流的组合：函数调用走 `@Remote()` 装饰器暴露的服务端方法，前端通过生成的客户端代理直接调用，底层 POST 到 `/api`；实时推送（对话流、状态变更）走 SSE 长连接；前端打包产物由静态资源中间件直接返回。

源码路径参考（以官方 `deepseek-harness` 仓库结构为准）：CLI / profile 加载在 `packages/cli`；Cordis 内核与 Remote 运行时在 `packages/core`；Web 网关插件在 `packages/web`；前端 RPC 客户端生成在 `packages/rpc`；Web 前端在 `packages/web-app`。

## 整体通信模型

### 服务端（Node\.js / Cordis Host）

- 定义 Service，方法加 `@Remote()`。

- 构建期：RPC 编译器收集所有 Remote 方法，生成服务端路由表与前端类型化客户端。

- 运行期：`WebPlugin` 启动 HTTP 服务并挂载 `RpcHandler`；收到前端 POST 后解析包名、方法名、参数，在 Cordis 上下文里调用对应服务并返回结果。

- 单独挂载 SSE 端点 `/api/session/events`，流式返回会话增量事件。

### 客户端（浏览器）

- 导入自动生成的 `remote` 代理对象。

- `remote.xxx.yyy(...)` 看起来像本地函数，实际封装成 JSON POST 请求发给网关。

- 单独创建 `EventSource` 订阅 SSE，接收对话流式输出与状态变更。

## 服务端关键代码

### 定义可远程调用的 Service

```ts
import { Remote, Service } from '@cordisjs/core'

export class SessionService extends Service {
  // 标记这个方法可以被前端远程调用
  @Remote()
  async createSession(workspaceId: string, prompt: string) {
    // 业务逻辑：创建会话、入队 agent 任务
    return this.ctx.sessions.create({ workspaceId, prompt })
  }

  @Remote()
  async getEvents(sessionId: string, cursor?: string) {
    // 返回事件列表，供 SSE 增量消费
    return this.ctx.sessions.getEvents(sessionId, cursor)
  }
}
```

`@Remote()` 本质是给方法打上元数据标记：记录所属 service、方法名、参数类型，供构建扫描。

### Web 网关插件：启动 HTTP \+ RPC 处理器

```ts
import { Context, Service } from '@cordisjs/core'
import { RpcHandler } from '@dsh/rpc'
import express from 'express'
import { createServer } from 'node:http'
import serveStatic from 'serve-static'

export class WebServer extends Service {
  private app = express()
  private server: ReturnType<typeof createServer>
  private rpc: RpcHandler

  constructor(ctx: Context, public config: WebConfig) {
    super(ctx, 'web')
    this.rpc = new RpcHandler(ctx)

    // 解析 RPC 请求体
    this.app.use(express.json())

    // RPC 统一入口
    this.app.post('/api', async (req, res) => {
      try {
        const payload = req.body
        // 根据 payload.service / payload.method 分发到 @Remote 方法
        const result = await this.rpc.handle(payload)
        res.json({ ok: true, result })
      } catch (err) {
        res.json({ ok: false, error: err.message })
      }
    })

    // SSE 事件流端点
    this.app.get('/api/session/events', (req, res) => {
      res.setHeader('Content-Type', 'text/event-stream')
      res.setHeader('Cache-Control', 'no-cache')
      res.setHeader('Connection', 'keep-alive')

      const { sessionId, cursor } = req.query
      const unsubscribe = this.ctx.sessions.subscribe(sessionId as string, (event) => {
        res.write(`data: ${JSON.stringify(event)}\n\n`)
      })

      req.on('close', () => unsubscribe())
    })

    // 前端静态资源
    this.app.use(serveStatic(config.staticDir))

    this.server = createServer(this.app)
  }

  async start() {
    return new Promise((resolve) => {
      this.server.listen({ host: this.config.host, port: this.config.port }, () => {
        this.ctx.logger.info(`web listen on http://${this.config.host}:${this.config.port}`)
        resolve(null)
      })
    })
  }

  async stop() {
    this.server.close()
  }
}
```

### RpcHandler 核心分发逻辑

```ts
import { Context } from '@cordisjs/core'

export class RpcHandler {
  constructor(private ctx: Context) {}

  async handle(payload: RpcPayload) {
    const { service, method, args } = payload
    // 从上下文拿到对应的 Service 实例
    const svc = this.ctx[service]
    if (!svc || !svc[method]?.__remote) {
      throw new Error('method not remote')
    }
    // 调用被 @Remote 标记的方法
    return Reflect.apply(svc[method], svc, args)
  }
}
```

## 客户端关键代码

### 自动生成的远程代理（构建产物）

构建脚本扫描全部 `@Remote()`，生成类似下面的类型封装：

```ts
import { rpcClient } from './client'

export const remote = {
  sessions: {
    createSession: async (workspaceId: string, prompt: string) => {
      return rpcClient.call('sessions', 'createSession', [workspaceId, prompt])
    },
    getEvents: async (sessionId: string, cursor?: string) => {
      return rpcClient.call('sessions', 'getEvents', [sessionId, cursor])
    }
  }
}
```

### 底层 RPC 调用封装

```ts
export const rpcClient = {
  async call(service: string, method: string, args: any[]) {
    const resp = await fetch('/api', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ service, method, args })
    })
    const data = await resp.json()
    if (!data.ok) throw new Error(data.error)
    return data.result
  }
}
```

### SSE 订阅（流式对话）

```ts
export function subscribeEvents(sessionId: string, onEvent: (ev: any) => void) {
  const es = new EventSource(`/api/session/events?sessionId=${sessionId}`)
  es.onmessage = (e) => {
    const event = JSON.parse(e.data)
    onEvent(event)
  }
  return () => es.close()
}
```

## 数据流时序示例：发送一条消息

1. 前端调用 `remote.sessions.createSession("ws-1", "hello")`。

2. 代理封装为 `fetch POST /api`，payload 为 `{ service: "sessions", method: "createSession", args: ["ws-1", "hello"] }`。

3. `RpcHandler` 找到 `SessionService.createSession`，执行服务端逻辑。

4. 服务端返回 sessionId。

5. 前端拿到 sessionId，打开 `EventSource` 订阅 `/api/session/events`。

6. Agent 循环逐步产出 token 与事件，通过 SSE 持续推送给前端渲染。

## RPC 与 SSE 的边界

|链路|方向与模式|典型用途|
|---|---|---|
|Remote RPC|请求\-响应，POST `/api`|创建会话、查询配置、触发工具调用|
|SSE 事件流|服务端单向推送，长连接，不轮询|对话流式输出、状态变更|

DSH 原生方案使用 SSE，没有采用 WebSocket。

# 实现语言构成

主体运行时（dsh CLI、Cordis 内核、插件、Web 服务、前端 UI）以 TypeScript / TSX 为主，但并不是所有功能都由 TS 实现。

|分层|语言 / 形态|说明|
|---|---|---|
|核心运行链路|TypeScript / TSX|CLI 解析、profile 加载、Cordis 插件调度、RPC、SSE、Agent Loop、会话存储、Web 网关、前端组件，绝大多数为 TS/TSX，编译后跑在 Node 与浏览器。|
|构建产物|普通 JS|由 TS 编译输出，不构成独立业务逻辑。|
|仓库附带的其它语言代码|Python、C/C\+\+、Shell/Bash、Rust 等|Python 用于 SDK、配套脚本与部分工具适配器；C/C\+\+ 为少量原生绑定与平台辅助代码；Shell/Bash 用于构建、打包与环境准备；独立 SDK（如 Rust）属外部配套，不属于 dsh 主 runtime。|
|外部依赖与子进程|系统原生程序、第三方服务|Node 底层含 C\+\+；插件可调用系统 shell、第三方工具、模型服务；MCP、沙箱、工具调用也可能拉起其它语言写的服务。|

边界结论：DSH 框架本身以 TS 为主语言；当范围扩展到工具调用、沙箱、配套 SDK、构建脚本与外部调用时，就不再全部是 TS。

> （注：部分内容由豆包工作 AI 生成）
