`corepack enable` 是 Node.js 自带工具链里的一条命令，用来启用 **Corepack**。

## 它是什么

Corepack 是 Node.js 官方内置的管理器（Node 14.19+ / 16.9+ 开始自带），作用是：
自动识别项目里指定的包管理器版本（`package.json` 的 `packageManager` 字段，例如 `yarn@3.6.0`、`pnpm@8.15.0`），然后帮你调用对应版本的 `pnpm` / `yarn`，不用自己手动全局安装、切换版本。

`corepack enable` 会在系统里安装代理脚本：`pnpm`、`yarn`、`yarnpkg`。这些代理本身不是真正的包管理器，它们会交给 Corepack 去下载、运行项目声明的版本。

## 为什么要执行它

1. **保证团队统一版本**：项目写死了 `packageManager`，不管谁拉代码，跑 `pnpm install` 都自动用约定好的版本，避免 “我本地 pnpm 版本不一样，依赖装出来结果不一样”。
2. **不用提前手动全局装 pnpm /yarn**：第一次在该机器启用后，Corepack 在需要时自动下载对应版本。
3. **部分工程（很多现代前端、DSH 这类项目）脚本直接写 `pnpm` / `yarn`，不 enable 就会报命令找不到**。

## 补充对比

- `corepack enable`：开启，生成代理命令；
- `corepack disable`：关闭；
- `corepack prepare`：拉取并缓存项目指定的包管理器版本（CI 里常用）。

## 注意点

- 它**不管理 node 版本**（那是 nvm /n 做的事）；
- Windows 上如果用 PowerShell，启用后遇到执行策略报错，还要配合调整执行策略；
- 如果项目只用 npm，一般不需要 corepack。