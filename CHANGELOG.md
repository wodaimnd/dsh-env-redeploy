# Changelog

## 2.0.0 — 2026-12-04

主入口换成**清单式迁移**：导出的是事实，不是文件。

### 新增

- `scripts/dsh-migrate.ps1` —— `export` / `verify` / `import` 三模式。导出 `manifest.json` + 5 个配置快照，约 176 KB（本机 `DSH_HOME` 4.5 GB，其中 82% 可再生）。
  - `export`：逐个探测 `link:` 包的 `.git` 与 `remote get-url origin`；抓 `cordis.patch.yml` 全部绝对路径（带文件与行号）；核对技能 / 预设清单。
  - `verify`：新机上逐条 `Test-Path`，缺哪报哪全路径；有问题 `exit=2`。
  - `import`：落快照（先打 `.bak-migrate-<时间戳>`）、按 `-AipgrmRoot` 重写 `link:` 与 YAML 路径、补 junction、可选 `pnpm install`。
  - 不读、不拷贝 `.credentials.yaml`（只记存在与大小）。
- 模块：`paths.mjs` / `snapshot.mjs` / `deps.mjs` / `restore.mjs` / `verify.mjs` / `archive.mjs` / `workspace.mjs`。
- `deploy.ps1` 保留为兼容入口（`check` / `install` / `verify`）。

### 数据更新（2026-12-04 实测）

| 项 | 旧 | 新 |
|---|---|---|
| `dsh.profile.bundles` | 41 | **40**（26 依赖 + 13 宿主内置 + 1 junction） |
| `dependencies` | 33（16 npm + 17 link） | **35**（16 npm + **19** link） |
| 新增 `link:` 包 | — | `@local/rea-vault`、`@local/disk-detective` |
| 技能 | 16 | **18**（新增 `dsh-model-route-repair`、`guigubahuang-mod-order`） |
| Agent 预设 | 4 | **5**（新增 `mod-forge`） |
| `cordis.patch.yml` 绝对路径 | 8 | **10** |

### 修正

- README / SKILL.md 里过时的计数（41 bundles、17 link、16 技能、4 预设）全部按实测重写。
- 文档与代码注释里的示例路径统一换成 `%AIPGRM_ROOT%` / `%USERPROFILE%` / `%DSH_INSTALL_DIR%` / `%NODE_EXE%` 占位符（扫描 `leaks=0`）。

### 未验证

- `import` 在真实 profile 上的端到端未跑（会覆盖配置）；`export` / `verify` 已实测全绿。

## 1.0.0 — 2026-11-30

首个公开版本。来自一次真实的「换电脑重建 DSH NEXT 插件环境」全过程。

### 内容

- `SKILL.md`：迁移手册。三类 bundle 来源的判别、九步流程、验收六条、11 行排错表、不能自动的部分。
- `scripts/deploy.ps1`：三档脚本（`check` / `install` / `verify`），参数化盘符，不写死本机路径。
- `templates/`：`package.json`、`pnpm-workspace.yaml`、`cordis.patch.yml` 的脱敏样例，路径占位符化。

### 实测数据（样例机器）

| 指标 | 值 |
|---|---|
| `dsh.profile.bundles` | 41 条（28 profile 提供 + 13 宿主内置） |
| `dependencies` | 33 条（16 npm + 17 `link:`） |
| 额外 Junction | 1 个 |
| `cordis.patch.yml` 绝对路径 | 8 处以上 |
| profile 外 | 16 技能 / 4 预设 / 1 技能外部根 / 2 MCP 运行时 |

### 修过的坑

- PowerShell 5.1 按 ANSI 读无 BOM 脚本 → `ParserError`。脚本统一 UTF-8 with BOM + `[IO.File]` 显式编码读写。
- `storeDir` 追加而非替换，导致旧 store 行残留并触发 `ERR_PNPM_UNEXPECTED_STORE`。改为正则单行替换。
- `$env:DSH_INSTALL_DIR` 的值可能是 `...\resources\app.asar`，直接拼 `resources\...` 会变成 `app.asar\resources`。加裁根逻辑。
- `verify` 早期把 13 条 asar 内置 bundle 误报为缺失。判定改为：在 `dependencies` 里必须解析 / `@local/*` 不在 `dependencies` 查 junction / 其余算内置跳过。
- `install` 在没给 `-StoreDir` 时会把 `storeDir` 写成空值。改为回落到 `%LOCALAPPDATA%\pnpm\store`。

### 未验证

- `install` 只在临时 `DSH_HOME` 里用 `-SkipInstall` 跑过；**没有**在真实 profile 上执行（会覆盖用户配置）。先用 `check`，再决定。
