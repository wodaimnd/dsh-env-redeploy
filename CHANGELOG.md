# Changelog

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
