---
name: dsh-env-redeploy
description: 换电脑重建 DSH NEXT 桌面版的插件环境：profile bundles 清单（npm 包 / 本地 link 目录 / 宿主内置）、逐条安装命令、cordis.patch.yml 宿主路径、MCP 运行时、技能与预设迁移、验收与排错。用户说「换电脑怎么部署」「重装 DSH」「迁移插件」「新机复现环境」「插件清单导出」「插件下载列表」时使用。
---

# DSH NEXT 插件环境迁移

换机器时把 profile 层完整重建。核心是**先测绘再动手**：`dsh.profile.bundles` 里的条目分三种来源，混在一起看必然漏装或误判缺件。

约定：`<DSH_HOME>` = Windows 下的 `%USERPROFILE%\.dsh`；`<PROFILE>` = `~/.dsh/desktop-next.json` 的 `active` 字段（`desktop` / `next`）；`<AIPGRM_ROOT>` = 你放本地插件源码的根目录。

## 0 事实基线（样例机器，2026-11 实测）

| 项 | 值 |
|---|---|
| 宿主 | DSH NEXT 桌面版，官方 bundle `0.2.2-rc.5` |
| 安装根 | `%DSH_INSTALL_DIR%`（注意：这个环境变量的值可能是 `...\resources\app.asar`，脚本会裁到安装根） |
| profile | `<DSH_HOME>\profiles\<PROFILE>` |
| Node / pnpm | Node 26.x、全局 pnpm 12.x、宿主自带 pnpm 11.28.5（在 `resources\app.asar.unpacked\node_modules\pnpm`） |
| registry | `https://registry.npmjs.org/`（私有源要在新机 `.npmrc` 补 authToken） |
| bundles | 41 条 = 28 条本 profile 提供 + 13 条宿主内置 |
| dependencies | 33 条 = 16 个 npm 包 + 17 个 `link:` 本地目录 |
| 额外链接 | 1 个 Junction（`@local/*` 下，不在 `dependencies` 里） |
| profile 外 | 16 个技能、4 个 agent 预设、1 个技能外部根、2 个 MCP 运行时、`.credentials.yaml` |

**为什么 41 ≠ 33**：差的 13 条是宿主打包在 `app.asar` 里的内置 bundle，`node_modules` 下没有对应目录，**不是缺件**。

## 1 迁移清单

### A. npm 包（16 个）

靠 `<PROFILE>\package.json` + `pnpm-lock.yaml` 还原，不需要记版本。典型：画布、成本计费、会话归档、知识库、市场、记忆、压缩、目录等。

命令：

```powershell
cd <DSH_HOME>\profiles\<PROFILE>
node "<DSH_INSTALL_DIR>\resources\app.asar.unpacked\node_modules\pnpm\bin\pnpm.cjs" install
```

用宿主自带的 pnpm，避免全局 pnpm 大版本与 lockfile 不兼容。

### B. 本地目录 `link:`（17 个）+ 1 个 junction

`link:` 的值是绝对路径，**盘符一变全断**。按能否 `git clone` 分两组：

- 有 remote：`git clone <url> <目标目录>`，然后不必改 `package.json`（脚本会按包名重写 `link:` 值）。
- 无 remote：整目录拷（含 `node_modules` 也不要紧，`pnpm install` 会重算）。

`package.json` 里看不到的那个：`node_modules\@local\<name>` 是手工 Junction，`install` 时用 `New-Item -ItemType Junction` 补。

### C. 宿主内置 bundle（13 条）

不装、不拷、不改。装完 `-Mode verify` 会显示「asar 内置，跳过」。

### D. profile 外资产

| 资产 | 位置 | 做法 |
|---|---|---|
| 技能 | `<DSH_HOME>\skills\` | 整目录拷 |
| 技能外部根 | `skills-manager\roots.json` 里的根 | 拷目录 + 改 `roots.json` 的盘符 |
| agent 预设 | `<DSH_HOME>\.agent-presets\` | 整目录拷 |
| MCP 运行时 | 见 §2 Step6 | 有专门的安装技能就照它重装 |
| 凭据 | `<DSH_HOME>\.credentials.yaml` | **整文件拷，不进 git，不贴给模型** |
| 提示词注入 | `<DSH_HOME>\prompt-inject.md` | 拷（可选） |

## 2 换机九步

0. **装宿主**：同版本号的 DSH NEXT，首次启动生成 `<DSH_HOME>`。选对 profile（`desktop-next.json`）。
1. **确认盘符**：`Test-Path` 每个 `link:` 目标。这一步决定后面所有命令的 `-AipgrmRoot`。
2. **拉源码**：§1-B 的 clone / 拷贝，全部落到 `<AIPGRM_ROOT>` 下。
3. **落配置**：`deploy.ps1 -Mode install`（或在面板里装一次插件，让它自己生成 profile 目录再覆盖）。
4. **装依赖**：宿主自带 pnpm `install`。首次几百个包，慢是正常的。
5. **改宿主路径**：`cordis.patch.yml` 里 8 处以上绝对路径（node 可执行文件、MCP launcher、运行时目录、env 变量）。**先 `-Mode check` 列出全部，再逐条改**；脚本只查不改，改错会把 MCP 写坏。
6. **MCP 运行时**：`rea` 需要在目标机装 Ghidra / JDK / JADX / IDA 并指到 `GHIDRA_INSTALL_DIR` / `JAVA_HOME` / `REA_JADX_MCP_JAR` / `REA_IDA_MCP_CONFIG`；launcher 的**第二个参数是版本 pin**，漏了会报参数错。`wechatide` 的 `.cmd` 包装器路径含空格，`command` 必须走 `cmd /d /c "包装器"`，不能直接把路径塞给 `cmd /c`。
7. **凭据**：`<DSH_HOME>\.credentials.yaml` 整文件拷。
8. **重启并验收**：`-Mode verify` + 宿主里 `guard_audit`（查装载行 `name` 能否被 loader 解析）。
9. **刷新快照**：把新的 4 个配置文件覆盖回 `snapshots/`，提交。下次迁移直接可用。

## 3 脚本三档

`scripts/deploy.ps1`，PowerShell 5.1 / 7 均可。

```powershell
# 只读体检
powershell -NoProfile -ExecutionPolicy Bypass -File deploy.ps1 -Mode check -AipgrmRoot <AIPGRM_ROOT>

# 落配置 + 改盘 + 装依赖
powershell -NoProfile -ExecutionPolicy Bypass -File deploy.ps1 -Mode install -AipgrmRoot <AIPGRM_ROOT> -StoreDir <STORE>

# 装完自检
powershell -NoProfile -ExecutionPolicy Bypass -File deploy.ps1 -Mode verify
```

| 参数 | 说明 |
|---|---|
| `-DshHome` | 默认 `$env:DSH_HOME`，没有则 `%USERPROFILE%\.dsh` |
| `-ProfileName` | 默认 `next` |
| `-AipgrmRoot` | `link:` 依赖的根目录；留空读 `$env:AIPGRM_ROOT` |
| `-StoreDir` | pnpm store **基础路径**；留空用 `%LOCALAPPDATA%\pnpm\store` |
| `-DshInstallDir` | 宿主安装根；留空读 `$env:DSH_INSTALL_DIR` 并自动裁到根 |
| `-HuashuDir` | 某个 `link:` 项的源目录；留空则该行只报告不修 |
| `-SkipInstall` | 只落配置，不跑 `pnpm install`（拿别人的机器验证脚本时用） |

脚本不做的事：不碰 `.credentials.yaml`、不改 `app.asar`、不改 `cordis.patch.yml` 的相对路径之外的语义。

## 4 验收六条

1. `-Mode verify` 结论：依赖全部可解析、bundle 缺失 0。
2. `cordis.patch.yml` 里每条绝对路径 `Test-Path` 为真。
3. 宿主启动无 MCP 报错；`rea` / 其他 MCP 工具能列出来。
4. `guard_audit` 无「装载行 name 解析不了」。
5. 插件列表与清单数量一致（内置 13 条不要求出现目录）。
6. 技能数、预设数与旧机一致。

## 5 排错表

| 报错 / 现象 | 原因 | 处理 |
|---|---|---|
| `ERR_PNPM_UNEXPECTED_STORE` | `storeDir` 写了 `.../store/v11` | 改成基础路径 `.../store` |
| `running scripts is disabled on this system` | 执行策略 | `-ExecutionPolicy Bypass` |
| `Unexpected token` / 中文乱码 | 脚本无 BOM，PS 5.1 按 ANSI 读 | 存成 UTF-8 **with BOM**；读写用 `[IO.File]::ReadAllText(...,UTF8)` |
| `storeDir` 行被并进注释 | `Get-Content`/`Set-Content` 编码不一致 + 追加而非替换 | 用正则替换单行 `^\s*storeDir:.*$` |
| `pnpm install` 成功但插件没出现 | `link:` 目标不存在也算「装成功」 | `-Mode check` 看缺哪些目录 |
| 插件装了，设置页/面板没有 | 装载行 `name` 解析不了，宿主**不报错** | `guard_audit` 查，别靠猜 |
| 插件升级时报 peer 冲突 | 宿主版本与新插件要求的 DSH 版本不一致 | 看 `engines.dsh`；跨版本别硬上 |
| MCP 工具全不可用 | `cordis.patch.yml` 的 node / launcher 指向旧盘 | 改路径后重启 |
| MCP 报参数错误 | launcher 少了版本 pin 参数 | 补第二个参数 |
| 插件与插件撞同名 tool | 两个插件都往同一工具名注册 | 只留一个；`guard_audit` 能列出重复 |
| 宿主启动即崩 | 安装体 `app.asar` 被插件 patch 过 | 重装原版宿主再装插件 |

## 6 不能自动的部分

- `.credentials.yaml`：整文件拷贝。读它时**只取键名**，不要整文件读进上下文。
- `cordis.patch.yml` 的宿主路径：逐条人工替换。数量多、格式是 YAML 折行字符串（反斜杠要双写），脚本的正则只用来**列举**。
- 本地模型网关：某些 provider 指向本机端口的代理程序，那是独立进程，不在本包范围。
- IDA / Ghidra 之类的 GUI 工具：许可与安装都要人工。

## 7 反向刷新快照

迁移完成后，把新机 `<PROFILE>` 下的 `package.json`、`pnpm-lock.yaml`、`pnpm-workspace.yaml`、`.npmrc`、`cordis.patch.yml` 覆盖回 `snapshots/`，提交。下次迁移零推导。

校验快照是否与 live profile 一致：

```powershell
foreach ($f in 'package.json','pnpm-lock.yaml','pnpm-workspace.yaml','.npmrc','cordis.patch.yml') {
  $a = (Get-FileHash "<DSH_HOME>\profiles\<PROFILE>\$f" -Algorithm SHA256).Hash
  $b = (Get-FileHash ".\snapshots\$f" -Algorithm SHA256).Hash
  "{0,-24} {1}" -f $f, ($(if ($a -eq $b) { 'OK' } else { 'DIFF' }))
}
```
