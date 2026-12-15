if (import.meta.main) process.exitCode = await main()
是什么作用？    import.  是什么？

这是 ESM（ES Module，`import`/`export` 模块）里的写法，常见于 Node.js。

### `import`

`import` 是 ES 模块标准的导入关键字，用来加载别的模块导出的值：

```
import xxx from "./mod.js";
import { a } from "./mod.js";
```

配套是 `export`。Node 里文件后缀为 `.mjs`，或者 `package.json` 带 `"type": "module"` 时，就按 ESM 解析。

### `import.meta`

`import.meta` 是 ESM 给当前模块提供的元信息对象，**只在模块内部可用，CommonJS 没有这个**。Node.js 给它加了一个属性：

- `import.meta.main`：布尔值，`true` 代表这个文件是直接被 `node` 运行的入口文件；`false` 代表它是被别的文件 `import` 进来当依赖用的。

### 整句

```
if (import.meta.main) process.exitCode = await main()
```

含义：

> 
> 如果当前文件是直接运行的入口，就执行 `main()`，并把返回值赋给进程退出码 `process.exitCode`。

和 CommonJS 里这句是对应的：

```
if (require.main === module) main()
```

补充两点细节：

- `process.exitCode` 只是设置退出码，不会立刻退出程序；进程自然结束时就用这个码。
- `await` 说明 `main` 是 async 函数，这句要求环境支持顶层 `await`（Node ESM 默认支持）。

一句话总结：**这是 ESM 版本的 “仅当作为入口脚本执行时才跑主函数” 的惯用写法。**



先分清两个东西：

- `import`：是 ESM 的导入语法（静态导入）；
- `import.meta`：是**元属性**，给当前模块暴露模块上下文信息，只在 ES Module 里可用，CommonJS 没有；JS 规范本身不强制规定它上面有哪些字段，由宿主（Node / 浏览器）扩展实现[MDN Web Do...](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/import.meta?f_link_type=f_linkinlinenote&flow_extra=eyJpbmxpbmVfZGlzcGxheV9wb3NpdGlvbiI6MCwiZG9jX3Bvc2l0aW9uIjowLCJkb2NfaWQiOiIzYjhmOGRkYjgzNjkzOTk2LWQ0MjcxZDNlNzgxNGY1ODcifQ%3D%3D)。

你这句：

```
if (import.meta.main) process.exitCode = await main()
```

意思：**如果当前模块是程序入口文件，就运行 main 并设置进程退出码**，等价 CommonJS `require.main === module` 的习惯写法[Node.js](https://nodejs.org/api/esm.html?f_link_type=f_linkinlinenote&flow_extra=eyJpbmxpbmVfZGlzcGxheV9wb3NpdGlvbiI6MCwiZG9jX3Bvc2l0aW9uIjowLCJkb2NfaWQiOiJjYTJkOTFiYTQ2NTI2NWM3LWRhYWJhMjZkNGNjMGEwZDcifQ%3D%3D)。

## Node.js 官方 `import.meta` 成员列表

表格

| 成员 | 类型 | 作用 | 版本备注 |
| --- | --- | --- | --- |
| `import.meta.url` | `string` | 当前模块的绝对 URL；本地文件是 `file:///...`，用来配合 `new URL` 加载相对资源；浏览器也有这个标准属性 | 很早就支持 |
| `import.meta.filename` | `string` | 当前模块绝对文件路径（已解析软链接），替代 CJS `__filename`；仅 `file:` 模块存在 | v20.11.0 /v21.2.0，v22.16 /v24.0 稳定 |
| `import.meta.dirname` | `string` | 当前模块所在目录路径，替代 CJS `__dirname`；仅 `file:` 模块存在 | 同上 |
| `import.meta.main` | `boolean` | 当前模块是否是进程入口；`true` 代表直接被 node 运行，`false` 代表被别的模块 import；对应 `require.main === module` | v22.18.0 /v24.2.0，早期开发 |
| `import.meta.resolve(specifier[, parentURL])` | `function` | 模块解析函数，把模块标识符（`"lodash"`、`"./a.js"`）解析成目标 URL；类似 `require.resolve` | v12.16.2 /v13.9.0 起 |

> 
> 注意：Bun、Vite 等 runtime 还会额外加 `env`、`path` 这类非标准扩展，不属于 Node.js 标准。

## `import` 本身（不是 import.meta）

`import` 是静态导入声明：

```
import defaultExport from "mod";
import { a, b } from "mod";
import * as ns from "mod";
import "mod"; // 只执行模块
```

它是语法，不是对象，没有一堆属性；还有动态导入表达式 `import("mod")`，返回 Promise。

## 补充示例

```
import { fileURLToPath } from "node:url";
import path from "node:path";

// 老版本没有 filename/dirname 时用 url 推导
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

async function main() {
  console.log("run as entry");
  return 0;
}

if (import.meta.main) {
  process.exitCode = await main();
}
```

如果你想要，我可以给一份「ESM 迁移 CJS 变量对照