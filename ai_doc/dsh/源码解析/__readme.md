 
# 文档
- apps\cli\README.zh.md
- AGENTS.md
- docs/development.zh.md
- docs/cookbook
- docs/subsystems
- docs/subsystems/web-server.zh.md
# 命令行
``` 
	pnpm run start:web 
			==> node --heapsnapshot-near-heap-limit=1 --report-on-fatalerror --import tsx/esm apps/cli/src/bin.ts web
	这是在 DSH（DeepSeek DSH）源码仓库里，用 Node 带上内存 / 崩溃诊断开关 + `tsx/esm` 加载器，
	直接跑 CLI 入口 `apps/cli/src/bin.ts`，启动 `web` 模式（Web UI 服务，通常 127.0.0.1:3080）， 方便调试内存泄漏、OOM 等问题
		
		
```
- 相关文档 apps\cli\README.zh.md
	```
	启动位于 $DSH_HOME/profiles/<name> 的指定 profile。
	$DSH_HOME 默认值为 ~/.dsh , windows下即 c:\users\name\.dsh
	当前后面的参数是 web 对应 C:\Users\user002\.dsh\profiles\web, 从这里读取第一层配置包(profile), package.json, cordis.patch.yml .. 
	其中 package.json 指定最初加载的代码例表 dsh.profile.bundles, 对应源码目录 packages\bundle  比如  "@deepseek-ai/dsh-base" ==> packages\bundle\base
	 
	
	```

# 模块
	@deepseek-ai/dsh-system-prompt    测试生成快照目录  harness\snapshots\web\fresh-round-trip    / pnpm run test:snapshot:record / test:snapshot:refresh

# 目录
- packages/bundle/web-app  
- packages/client 
- packages/client/web    //@deepseek-ai/dsh-clien-web  web客户端
- packages/host/webserver   web服务工程

# SKILL 加载目录
- 项目根/.dsh/skills; 
- 项目根/.aagents/skills; 
- custom config.customSkillDirs; 
- ~/.dsh/skills; ~/.agents/skills;  
- bundled 配置的 bundled目录
# 问题
- pnpm run build 最后一个失败，因为 esbuild 设置了临时文件大小限制1MB, 会先读取再删除,触发系统安全限制. 把 esbuild的限制改为无穷大即可. 当前 GWORK 改的 node_modules 里的js文件..