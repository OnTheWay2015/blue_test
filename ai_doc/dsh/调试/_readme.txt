
# 源码仓库根目录
corepack enable   需要管理员权限运行 cmd 执行
pnpm install
pnpm run typecheck			执行 package.json 定义的脚本
pnpm run build  / pnpm build 


pnpm run start:web      运行前,后端












上下文注入
AGENTS.md, CLAUDE.md
上下文注入
runtime-context
上下文注入
skill-catalog
上下文注入
time-context


1. **AGENTS.md/ CLAUDE.md（agent-instructions 插件）**
自动在工作区查找、就近嵌套加载项目 / 目录级 Agent 规则；CLAUDE.md 是兼容别名。内容是项目约定、编码规范、Agent 行为偏好，作为持久指令注入到会话，新开会话、切换目录时会更新；文件变更也会增量感知。不是 system prompt，一般以带标记的 user 类提醒消息进入历史。
2. **runtime-context**
运行时环境快照：当前工作目录、环境变量、会话状态、工具可用情况、沙箱策略、权限、当前任务状态等。每轮请求可以刷新，让模型知道 “现在身在哪个环境”。
3. **skill-catalog**
技能目录注入：把当前范围内可用 skill 的名称 + 简介注入上下文，告诉模型它可以调用哪些能力；一般只放目录摘要，完整 skill 正文往往是触发后才加载，避免 token 爆炸。
4. **time-context**
时间上下文插件：注入当前时区时间、相对时间差、会话已运行时长；给模型时间基准，用来理解 “刚才、明天、多久之前” 这类相对时间描述，可以按间隔刷新，不必每一步都塞。




D:\dsh_src>pnpm build
[WARN] Unsupported engine: wanted: {"node":"^24.22.3 || >=26.13.1"} (current: {"node":"v24.15.0","pnpm":"11.28.5"})
$ tsx scripts/build.ts
run-gates: build running 10 gate(s) with 8 worker(s) from 8 local default worker(s) of 8 CPU(s).
run-gates: start native addon
run-gates: start Host Typert
run-gates: PASS native addon (1.25s)
run-gates: PASS Host Typert (24.79s)
run-gates: start host compiler
run-gates: PASS host compiler (3.24s)
run-gates: start Host bundle
run-gates: start host aggregate check
run-gates: PASS Host bundle (73.35s)
run-gates: start Desktop bundle
run-gates: PASS host aggregate check (76.74s)
run-gates: PASS Desktop bundle (9.35s)
run-gates: start client compiler
run-gates: PASS client compiler (4.13s)
run-gates: start Client bundle
run-gates: start client aggregate check
run-gates: PASS client aggregate check (25.07s)
run-gates: PASS Client bundle (45.84s)
run-gates: start Web build
run-gates: PASS Web build (7.46s)

run-gates: 10 passed, 0 failed, 0 skipped in 168.18s.
build: recorded 408 client artifact(s) with 3 public value(s)