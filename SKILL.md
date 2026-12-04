---
name: dsh-env-redeploy
description: "换电脑重建这台 DSH NEXT 的插件环境：40 条 bundles（26 条由 dependencies 提供 = 16 个 npm 包 + 19 个 link 包，13 条宿主 app.asar 内置 + 1 个 junction）、逐条安装命令、cordis.patch.yml 宿主路径、MCP 运行时（rea/wechatide）、技能与预设迁移、验收与排错。用户说「换电脑怎么部署」「重装 DSH」「迁移插件」「新机复现环境」「插件清单导出」「插件下载列表」时使用。"
---

# DSH NEXT 换机重建（profile: next）

这台机器的 DSH 状态几乎全在 profile 目录里，不在宿主程序里。正确顺序：**装同版本宿主 → 落 profile 配置 → 落本地 link 插件源 → pnpm install → 补凭据与 MCP 运行时 → 重启验收**。跳步的典型症状是「装上了但不出现」「装载行被覆盖」「link 断裂导致整批 install 失败」。

自带两样东西：`snapshots/`（5 个可直接复用的配置文件）+ `scripts/deploy.ps1`（check / install / verify 三档，本机实测跑通）。

## 0. 事实基线（2026-12-03 由 `dsh-migrate -Mode export` 实测，非推测）

| 项 | 值 | 证据 |
|---|---|---|
| 宿主 | DSH NEXT 桌面版，官方 bundle `0.2.2-rc.5` | `plugin_manager list_bundles` 里 `@deepseek-ai/dsh-base` 的 version |
| 安装目录 | `%DSH_INSTALL_DIR%\AI\DSH\DSH N\DSH NEXT` | `$env:DSH_INSTALL_DIR`（注意它的值可能是 `...\resources\app.asar`，脚本会自动裁到安装根） |
| 更新源 | github `anywhere-labs/deepseek-harness-desktop` | `resources/app-update.yml` |
| profile | `next` → `%USERPROFILE%\.dsh\profiles\next` | `~/.dsh/desktop-next.json` = `{"version":1,"active":"next"}` |
| 宿主自带 pnpm | `11.28.5` | `resources/app.asar.unpacked/node_modules/pnpm/package.json` |
| 本机 pnpm / node | pnpm `12.16.1` / node `v26.13.0`（`%TOOLS_DIR%\node\node.exe`，路径含空格） | `pnpm -v`、`node -v` |
| registry | `https://registry.npmjs.org/`，lockfile 无第三方 tarball 域名 | 用户级 `.npmrc` + `pnpm-lock.yaml` |
| 规模 | `dsh.profile.bundles` **40 条** = 26 条依赖 + 13 条宿主内置 + 1 个 junction；`dependencies` **35 条** = 16 npm + 19 link | `manifest.json` 计数（`-Mode export`） |
| DSH_HOME 总量 | **4,521 MB**，其中可丢弃约 82%（attachments 1440 / purge-core 1073 / our-free-model 448 / sessions 379 / runtimes 260 / logs 107） | 目录实测 |
| 真正必须搬的 | **176.8 KB**：5 个配置快照 + 4 个根散文件 + manifest | `-Mode export` 产出 |


> ⚠️ **早期版本的本文写「16 npm + 17 link = 33」，已过时。** 之后新增了 `@local/rea-vault`、
> `@local/disk-detective`。以 `-Mode export` 产出的 `manifest.json` 为准，不要照抄本文表格。

自带三样东西：

- `snapshots/` —— 5 个可直接复用的配置文件
- `scripts/deploy.ps1` —— 老的 check / install / verify 三档
- `scripts/dsh-migrate.ps1` —— **新的 export / verify / import**，产出清单而不是打包，见 §3

## 1. 迁移清单

### A. npm 包（16 个，pin 死版本）

| 包 | 版本 | 作用 | bundle 状态 |
|---|---|---|---|
| `dsh-drawai` | 0.4.10 | 右侧栏 .drawio 画布 + diagram_apply/read | 开 |
| `billion-context` | 0.1.217 | 上下文压缩（本会话正在用） | 开 |
| `dsh-cost-meter` | 1.9.97 | 会话费用统计 | 开 |
| `dsh-plugin` | 2.4.4 | 社区插件市场 | 开 |
| `dshbase-catalog` | ^0.3.62 | dshbase 目录查询 | 开 |
| `humanizer-ru` | 3.32.2 | 俄文去 AI 味 skill | 开 |
| `@vectorize-io/hindsight-coding-agents` | 0.9.0 | Hindsight 记忆 | 开 |
| `@tt-a1i/archify-dsh` | 1.2.0 | archify 架构图 skill | 开 |
| `@linxin666/dsh-session-archive` | 0.4.21 | 会话归档管理 | 开 |
| `@wxg-prc-cpg/dsh-weknora` | 0.1.0 | WeKnora 知识库检索 | 开 |
| `dsh-compaction-fit` | ^0.1.0 | 压缩适配网关上限 | 开 |
| `dsh-wewrite` | 0.5.6 | 公众号写作流水线 | **行禁用** |
| `@openviking/dsh-memory-plugin` | 0.5.44 | OpenViking 记忆 | **行禁用** |
| `dsh-get-it-for-free` | 3.6.9 | 免费账号渠道 | **关** |
| `dsh-handoff-session` | 0.9.3 | 会话交接 | **关** |
| `@linxin666/dsh-client-ui-market` | 0.4.21 | 皮肤/宠物市场 | **关** |

devDependency：`zod@4.4.3`。

### B. 本地 link 包（19 个依赖 + 1 个 junction = 20 个目录）

由 `-Mode export` 逐个探测 `.git` 与 `remote get-url origin` 得出：**9 个能 clone，10 个没有版本控制**。
没版本控制的那 10 个换机最容易漏 —— 脚本会标 `needsManualCopy: true`，verify 时明确报出来。

| 包名 | 源目录 | 重新获取 |
|---|---|---|
| `@local/dsh-offload` | `DSH\plugins\dsh-offload` | clone（**关**） |
| `@local/dsh-plugin-forge-preset` | `.dsh\plugin-forge-preset` | clone `github.com/wodaimnd/dsh-plugin-forge-preset` |
| `@local/dsh-plugin-guard` | `DSH\plugins\plugin-guard` | clone `github.com/wodaimnd/dsh-plugin-guard` |
| `@local/market-lens` | `DSH\plugins\market-lens` | clone `codeberg.org/InfiniteOFone/market-lens` |
| `@local/market-verdict` | `DSH\plugins\market-verdict` | clone（**关**） |
| `@local/winpilot` | `DSH\winpilot\dsh-plugin` | clone `github.com/wodaimnd/winpilot` |
| `@local/wxmp` | `DSH\wxmp\dsh-plugin` | clone `github.com/wodaimnd/wxmp` |
| `Xsdsh-purge-next` | `DSH\plugins\Xsdsh-purge-next` | clone（会改 app.asar，见 §5） |
| `multi-platform-releaser` | `DSH\plugins\dsh-github-publisher` | clone（目录名≠包名） |
| `@local/disk-detective` | `DSH\plugins\disk-detective` | **整目录拷**（新增，本文件早期版本没有） |
| `@local/giff-patch` | `DSH\plugins\giff-patch` | **整目录拷**（**关**） |
| `@local/rea-vault` | `DSH\plugins\rea-vault` | **整目录拷**（新增，本文件早期版本没有） |
| `@michengai/dsh-skills-manager` | `DSH\plugins\dsh-skills-manager` | **整目录拷** |
| `dsh-cookie-guard` | `DSH\plugins\dsh-cookie-guard` | **整目录拷** |
| `dsh-our-free-model` | `DSH\plugins\dsh-our-free-model` | **整目录拷** |
| `dsh-preset-workshop` | `DSH\plugins\dsh-preset-workshop` | **整目录拷** |
| `dsh-tidy-display` | `DSH\plugins\dsh-tidy-display` | **整目录拷**（**行禁用**） |
| `eac-design-world` | `Other Tools\eac-design-world` | **整目录拷** |
| `huashu-design` | `%USERPROFILE%\Desktop\AI\plugn\huashu-design-master` | **整目录拷**（原本在桌面） |
| `@local/ggbh-mod-forge` | `games\CK3\ggbh-mod-forge` | 整目录拷；**不在 dependencies**，是 junction |

> 源目录前缀 `%AIPGRM_ROOT%\` 已省略。换到别的盘必须传 `-AipgrmRoot`，否则 link 全断。


### C. 宿主内置的 13 条（不装，随宿主版本走）

`dsh-base`、`dsh-web-app`、`experimental-plugin-market-bundle`、`experimental-forge-bundle`、`experimental-session-search`、`experimental-cot-translation-bundle`、`experimental-session-titles-bundle`、`dsh-personalized-recommendations`、`experimental-liveshare`、`experimental-auto-review`、`experimental-ralph-bundle`、`dsh-deepseek-chat-import`、`dsh-community-market`。

这 13 条打包在 `resources/app.asar` 里 —— 实测安装目录的 `app.asar.unpacked\node_modules` 下**没有**它们的目录，所以 `Test-Path` 查不到是正常的，别当缺失去 npm 装。判据：在 `dsh.profile.bundles` 里、但不在 `dependencies` 里。

### D. profile 之外要一起搬的资产

| 资产 | 位置 | 迁移方式 |
|---|---|---|
| 独立技能 **18** 个 | `%USERPROFILE%\.dsh\skills\`（dsh-env-redeploy / dsh-model-route-repair / endfield-ui / guigubahuang-mod-order / guizang-ppt-skill / gzh-download-knowledge / human-writing / leader / md2wechat / md2wechat-skill / pptx / rea-install / self-improving-agent / wechat-article-extractor / wechat-article-fetcher / wechat-article-publisher / wechat-article-writer / wxlite） | 整目录拷（含本 skill 自身） |
| 技能外部根 | `%AIPGRM_ROOT%\skills\ppt-master` + `~/.dsh/skills-manager/roots.json`（`ccswitch` 根） | 拷目录；roots.json 改盘符 |
| Agent 预设 **5** 个 | `~/.dsh/.agent-presets\{mod-forge,plugin-audit,plugin-forge,redteam,reverse}` | 整目录拷（含 `agent.cordis.yml`、`preset.yml`、`anchor-gate.mjs`） |
| 系统注入 | `~/.dsh/prompt-inject.md`（25,273 bytes，OPERATOR ANCHOR 来源） | 拷 |
| 凭据 | `~/.dsh/.credentials.yaml`（11,501 bytes） | **整文件拷，别把值抄进任何文档** |
| 会话库（可选） | `~/.dsh/sessions`、`~/.dsh/storages`、`~/.dsh/session-archive` | 按需拷 |
| REA 运行时 | `%AIPGRM_ROOT%\plugn\.dsh\rea`、`%AIPGRM_ROOT%\plugn\_rea_runtime\{ghidra,jdk,jadx,ida,tmp}` | 有 `rea-install` skill，照它重装 |
| wechatide MCP 包装器 | `%AIPGRM_ROOT%\plugn\.dsh\bin\wechatide-mcp.cmd`（内含 token，只拷文件不外传） | 拷 |
| 默认模型网关 | `127.0.0.1:8788` ← `%AIPGRM_ROOT%\Other Tools\work buddy\python\pythonw.exe` | 外部程序，单独装；不起则 `wb-proxy` 不可用 |

## 2. 换机步骤

**Step 0 — 宿主**
装同版本 DSH NEXT（github `anywhere-labs/deepseek-harness-desktop`，2.0.22-next / dsh 0.2.2-rc.5）。先启动一次让它生成 `%USERPROFILE%\.dsh`，再退出（profile 目录此时被创建，后续覆盖才不会被初始化流程冲掉）。

**Step 1 — 建 profile**
```powershell
$profileDir = "$env:DSH_HOME\profiles\next"     # 实际是 C:\Users\<你>\.dsh\profiles\next
New-Item -ItemType Directory -Force $profileDir | Out-Null
```

**Step 2 — 落配置快照**（`snapshots/` 就是这台机器的真身，共 5 个）
```powershell
$s = "<skill>\snapshots"; $d = "$env:USERPROFILE\.dsh\profiles\next"
'package.json','pnpm-lock.yaml','pnpm-workspace.yaml','.npmrc','cordis.patch.yml' |
  ForEach-Object { Copy-Item "$s\$_" $d -Force }
```
`cordis.yml` 保持 `[]`（patch 体系，别往里写行）。

**Step 3 — 落本地插件源**
按 §1.B 把 20 个目录放到原路径。盘符布局不同时，`package.json` 的 17 条 `link:` 要一起改（`dsh-migrate -Mode import -AipgrmRoot` 会自动改）。

**Step 4 — 装包**
```powershell
cd "$env:USERPROFILE\.dsh\profiles\next"
node "<宿主>\resources\app.asar.unpacked\node_modules\pnpm\bin\pnpm.cjs" install   # 用宿主自带 pnpm
# 或 pnpm install（12.x 也能装，store 位置要对）
```
`pnpm-workspace.yaml` 已钉死 `storeDir`；换用户名后必须改这一行，否则 `ERR_PNPM_UNEXPECTED_STORE`。

**Step 5 — 改绝对路径**（换机器必查）
1. `package.json` 里 17 条 `link:` 的盘符/用户名。
2. `cordis.patch.yml` 里 8 处宿主路径：wechatide 包装器、rea 的 node、rea launcher、`GHIDRA_INSTALL_DIR`、`JAVA_HOME`、`TMP`/`TEMP`、`REA_JADX_MCP_JAR`、`REA_IDA_MCP_CONFIG`。
3. `~/.dsh/skills-manager/roots.json` 的技能根。

`scripts\deploy.ps1 -Mode verify` 会把它们逐个 `Test-Path`，缺哪条报哪条全路径。

**Step 6 — junction**
```powershell
$t = "$env:USERPROFILE\.dsh\profiles\next\node_modules\@local"
New-Item -ItemType Directory -Force $t | Out-Null
New-Item -ItemType Junction -Path "$t\ggbh-mod-forge" -Target "%AIPGRM_ROOT%\games\CK3\ggbh-mod-forge"
```

**Step 7 — 凭据**
把 `.credentials.yaml` 拷回 `$env:DSH_HOME\`。`cordis.patch.yml` 里只出现变量名（`DEEPSEEK_API_KEY`、`NVIDIA_API_KEY`、`RADEON_CLOUD_API_KEY`、`MOONMATH_API_KEY`、`OPENCODE_API_KEY`、`OPENCODE_GO_API_KEY`、`QINIU_API_KEY`、`ZAI_API_KEY`、`ZAI_CODING_CN_API_KEY`、`WB_PROXY_API_KEY`、各 `*_ACCOUNT_*`），值只在这个文件里，脚本不碰它。

**Step 8 — 重启验收**：见 §4。

## 3. 一键脚本（两套）

### 3.1 `dsh-migrate.ps1` —— 清单式（推荐，2026-12-03 新增）

核心思路：**导出清单而不是打包**。本机 DSH_HOME 4.5 GB，但真正必须搬的只有 176.8 KB。

```powershell
$M = "<skill>\scripts\dsh-migrate.ps1"

# 旧机：导出清单 + 配置快照到 176 KB 的目录
& $M -Mode export                       # 默认落 %USERPROFILE%\dsh-migrate\<时间戳>
& $M -Mode export -OutDir D:\backup\dsh # 或指定

# 新机：按清单落盘（换了盘必须传 -AipgrmRoot）
& $M -Mode import -From D:\backup\dsh -AipgrmRoot "E:\AI PGRM"

# 复核
& $M -Mode verify -From D:\backup\dsh    # 有问题 exit=2
```

参数：`-DshHome`、`-ProfileName`、`-AipgrmRoot`（换盘必传）、`-SkipInstall`（只落文件不装包）。

它做了什么（都实测过）：

| 步骤 | 行为 |
|---|---|
| export | 拷 5 个配置快照 + 4 个根散文件；逐个探测 link 包的 `.git` 与 remote；抓 `cordis.patch.yml` 全部绝对路径 |
| verify | 逐条 `Test-Path`，缺哪报哪全路径；npm 包比对版本；技能 / 预设按名字核对 |
| import | 落快照（已有文件先打 `.bak-migrate-<时间戳>`）；按 `-AipgrmRoot` 重写 `link:` 与 YAML 路径；可选 `pnpm install` |

**清单里不存的东西**：`.credentials.yaml` 只记存在与大小，**不读内容、不拷贝**（它含真实令牌）。

> 实测：本机 export → verify 全绿（npm 16 / link 19 / 绝对路径 10 条全存在 / 技能 18 / 预设 5）。
> 模拟换盘 G:→E:，`link:` 17 条与 cordis 8 处全部改写干净，残留 0。

### 3.2 `deploy.ps1` —— 老的证据式（保留兼容）

```powershell
# 只体检，不写盘
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill>\scripts\deploy.ps1" -Mode check

# 落快照 + 改 storeDir/link 盘符 + 补 junction + pnpm install
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill>\scripts\deploy.ps1" -Mode install -AipgrmRoot "%AIPGRM_ROOT%"

# 装完自检
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill>\scripts\deploy.ps1" -Mode verify
```

参数：`-DshHome`、`-ProfileName`、`-AipgrmRoot`、`-StoreDir`、`-DshInstallDir`、`-HuashuDir`、`-SkipInstall`。

行为要点：
- `install` 先给现有文件打 `.bak-<时间戳>`，再覆盖；`storeDir` 是**替换**那一行而不是追加。
- 脚本用 `[IO.File]::ReadAllText(..., UTF8)` 读写，避免 PS 5.1 默认 ANSI 把中文注释读成乱码。
- 脚本文件本身存成 **UTF-8 with BOM**；否则 PS 5.1 按 ANSI 解析中文会直接 ParserError。
- 不调用 `plugin_manager`，也不碰 `.credentials.yaml`。

> 两者关系：`deploy.ps1` 假设你已经把 18/20 个目录手工放好；`dsh-migrate.ps1` 把
> "哪些要手搬、哪些能 clone" 写进清单，并能在新机上反过来核对。新机建议用 migrate。


## 4. 验收（每条都要真实跑）

1. `plugin_manager list_bundles` → 28 条 profile bundle `installed:true`（+ 13 条内置），`source` 与 §1 对得上；标「关」的 6 条 `enabled:false`。
2. `plugin_manager list_plugins` → 看有没有 `fiberPhase:active`；`failed` = 依赖没解析。
3. `guard_audit` → 查装载行 name 能否被 loader 解析（「装了但不出现」专用）。
4. 抽测工具：`diagram_read`（drawai）、`multi_platform_releaser action=state`、`wxmp operation=doctor`、`shotcraft_search` / `motion_setup status`（eac）。
5. MCP：`mcp__rea__binary_session` 返回 provider 列表；`wechatide` 能 `view`。起不来看 §5。
6. 技能：`skill` 能加载 `rea-install`、`winpilot`、`multi-platform-releaser`。

## 5. 排错表（本机真实踩过）

| 症状 | 根因 | 处置 |
|---|---|---|
| `running scripts is disabled on this system` | 默认 ExecutionPolicy | 加 `-ExecutionPolicy Bypass`（本例实测必需） |
| 脚本报一堆 `Unexpected token` / 中文乱码 | 脚本被当成 ANSI 读（无 BOM 的 UTF-8） | 存成 UTF-8 **with BOM**；`$p='...'; [IO.File]::WriteAllText($p,(Get-Content $p -Raw -Encoding utf8),(New-Object Text.UTF8Encoding($true)))` |
| `ERR_PNPM_UNEXPECTED_STORE` | `storeDir` 与 `node_modules/.modules.yaml` 记录不符；写 `store/v11` 会被追加成 `v11/v11` | 只写基础路径 `...\pnpm\store`，或删 `node_modules` 重装 |
| 整批 install 报 ENOENT / link 断 | 某个 `link:` 源目录不在盘上 | 先 `-Mode check` 找缺哪个，再补目录 |
| bundle 在 `list_bundles` 里查不到目录 | 该 bundle 打包在 `app.asar` 内（13 条内置） | 不是故障，`-Mode verify` 已按 `dependencies` 归属区分 |
| 插件「装了但不出现」 | bundle 的 `cordis.patch.yml` 装载行 name 解析不了 | `guard_audit` → `guard_heal -dryRun` → 再 `guard_apply` |
| openviking 行 `import isImageAdmissionError` 失败 | profile 内 `dsh-attachment` 与 `dsh-mcp-client` 版本不匹配（rc.6 vs rc.8） | 该行已 `disabled: true`（`cordis.patch.yml:348`）；保持禁用，升级宿主后再试 |
| tidy-display 解析不到 `@deepseek-ai/schemastery` | 从 Desktop link 加载，找不到宿主 asar 内的 peer | 已禁用（`cordis.patch.yml:350`）；要用就改成随 profile 装 |
| 默认模型报 provider 不存在 | `wb-proxy` 指向 `http://127.0.0.1:8788/v1`，是 work buddy 本地网关，不是 DSH 插件 | 先起那个 pythonw 网关；或换 provider |
| REA MCP 起不来 | launcher 版本参数 `6.10.1` 与实装 `rea-agents` 不符；或 `JAVA_HOME`/`GHIDRA_INSTALL_DIR` 不对 | 按 `rea-install` 核版本；launcher 第二个参数须精确等于已装版本 |
| wechatide MCP 报「不是内部或外部命令」 | `.cmd` 路径含空格，`cmd /c "..."` 被引号特例剥掉 | 保留 `wechatide-mcp.cmd` 包装器（内部 `call` 全路径） |
| 升宿主后 purge 失效 / app.asar 校验失败 | `Xsdsh-purge-next` 会改 `app.asar`，升级会覆盖 | 按 `xsdsh-purge-next-maintenance` skill 重放；`resources/app.asar.xsdshpurge-bak` 是回滚副本 |

## 6. 不能全自动的部分

- 10 个无 git 的本地插件目录（§1.B 标「整目录拷」）：必须手工搬，脚本只校验存在性。
- `.credentials.yaml` 与 `wechatide-mcp.cmd` 内含真实令牌：只搬文件，别写进任何 skill/笔记。
- `Xsdsh-purge-next` 对 `app.asar` 的改写属宿主级补丁，升级宿主后要重放且要能回滚。
- 默认模型的 8788 网关是外部程序，DSH 侧只声明 `baseURL`。

## 7. 反向操作（备份这台机器，装完新插件就跑）

**推荐**：直接导出完整清单 —— 它同时记录机器事实（link 的 git 状态、绝对路径行号、
技能与预设清单），这些正是手抄表格最容易写错的地方。

```powershell
& "$env:USERPROFILE\.dsh\skills\dsh-env-redeploy\scripts\dsh-migrate.ps1" -Mode export
```

只想刷新 skill 自带的 5 个配置快照时：

```powershell
$s = "$env:USERPROFILE\.dsh\skills\dsh-env-redeploy\snapshots"
'package.json','pnpm-lock.yaml','pnpm-workspace.yaml','.npmrc','cordis.patch.yml' |
  ForEach-Object { Copy-Item "$env:USERPROFILE\.dsh\profiles\next\$_" $s -Force }
```

