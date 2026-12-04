# dsh-env-redeploy

> 换一台电脑，把 DSH（DeepSeek Harness）NEXT 桌面版的插件环境重建回来——**导出的是清单，不是一坨文件**。

本机 `DSH_HOME` 实测 4.5 GB，其中约 82% 是可再生的（attachments / 会话 / 运行时 / 日志）。真正必须搬的配置只有 **176.8 KB**。所以这套工具的核心不是打包，而是：**记下这台机器的事实，在新机上逐条核对**。

---

## 为什么需要它

DSH 的插件环境不是「装几个 npm 包」，重装时最容易死在这几件事上：

| 坑 | 现象 | 根因 |
|---|---|---|
| `link:` 依赖 | `pnpm install` 直接失败，或装完插件不出现 | 19 个本地插件是 `link:` 目录依赖，盘符一变整串断 |
| 非 npm 的 junction | 插件列表里少一个 | `@local/ggbh-mod-forge` 不在 `dependencies`，是手工建的 Junction |
| pnpm store 路径 | `ERR_PNPM_UNEXPECTED_STORE` | `storeDir` 必须写**基础路径**，带 `/v11` 会拼成 `v11/v11` |
| 配置文件里的绝对路径 | 插件「装了但不出现」，宿主**不报错** | `cordis.patch.yml` 里 10 处绝对路径指向旧盘 |
| 宿主内置 bundle | 以为漏装了 | 13 条 bundle 打包在 `resources/app.asar` 里，`node_modules` 下查不到是正常的 |
| 装好但不生效 | 设置页没有、面板消失 | 装载行 `name` 解析不了，用 `guard_audit` 查 |

---

## 包里有什么

```
dsh-env-redeploy/
├─ SKILL.md                       # 给 agent 读的操作手册（清单 / 九步 / 验收 / 排错）
├─ scripts/
│  ├─ dsh-migrate.ps1             # 主入口：export / verify / import（清单式，推荐）
│  └─ deploy.ps1                  # 老入口：check / install / verify（保留兼容）
├─ *.mjs                          # dsh-migrate 的模块（paths / snapshot / deps / restore / verify / archive / workspace）
├─ templates/                     # 脱敏样例：package.json / pnpm-workspace.yaml / cordis.patch.yml
├─ README.md · CHANGELOG.md · LICENSE
```

`templates/` 与代码注释里的路径全部是 `%AIPGRM_ROOT%` / `%USERPROFILE%` / `%DSH_INSTALL_DIR%` / `%NODE_EXE%` 占位符——**格式参考，不是你的真身**。真身从旧机器导出（见下）。

---

## 两条路径

### A. 清单式（推荐）：`dsh-migrate.ps1`

```powershell
# 旧机：导出清单 + 5 个配置快照（约 176 KB）
& .\scripts\dsh-migrate.ps1 -Mode export                  # 默认落 %USERPROFILE%\dsh-migrate\<时间戳>
& .\scripts\dsh-migrate.ps1 -Mode export -OutDir D:\backup\dsh

# 新机：按清单落盘（换盘必须传 -AipgrmRoot）
& .\scripts\dsh-migrate.ps1 -Mode import -From D:\backup\dsh -AipgrmRoot "E:\my-plugins"

# 复核（有问题 exit=2）
& .\scripts\dsh-migrate.ps1 -Mode verify -From D:\backup\dsh
```

它记什么：

| 项 | 记法 |
|---|---|
| npm 包 | 包名 + 版本（新机从 registry 拉） |
| `link:` 包 | 逐个探测 `.git` 与 `remote get-url origin` → 能 clone 的给 URL，不能的标 `needsManualCopy: true` |
| 绝对路径 | 文件 + 行号（换盘后逐条改，不靠记忆） |
| 技能 / 预设 | 按名字核对 |
| `.credentials.yaml` | **只记存在与大小**，不读内容、不拷贝 |

### B. 证据式（兼容）：`deploy.ps1`

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\deploy.ps1 -Mode check   -AipgrmRoot "D:\my-plugins"
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\deploy.ps1 -Mode install -AipgrmRoot "D:\my-plugins" -StoreDir "D:\pnpm\store"
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\deploy.ps1 -Mode verify
```

`deploy.ps1` 假设你已经把 19 个 `link:` 目录手工放好；`dsh-migrate.ps1` 把「哪些要手搬、哪些能 clone」写进清单，并能在新机上反过来核对。**新机建议用 migrate。**

---

## 清单长什么样

四类，缺一类都不完整（数字是样例机器实测，脚本不假设数量）：

| 类 | 数量 | 迁移方式 |
|---|---|---|
| A. npm 包 | 16 | 靠 `package.json` + `pnpm-lock.yaml` 还原 |
| B. 本地目录 `link:` | 19 | 9 个能 `git clone`，10 个必须整目录拷 |
| C. 宿主内置 bundle | 13 | **不用装**，打包在 `resources/app.asar` 里 |
| D. 手工 junction | 1 | `node_modules/@local/*` 下，`New-Item -ItemType Junction` |
| E. profile 外 | 18 技能 / 5 预设 / 技能外部根 / MCP 运行时 / 凭据 | 逐个拷，见 `SKILL.md` §1-D |

`dsh.profile.bundles` 40 条 = 26 条依赖 + 13 条内置 + 1 个 junction。**差的那 13 条不是漏写，是宿主自带。**

---

## 排错速查

| 报错 / 现象 | 处理 |
|---|---|
| `ERR_PNPM_UNEXPECTED_STORE` | `storeDir` 写成 `.../store/v11` 了，改成 `.../store` |
| 脚本报 `running scripts is disabled` | 加 `-ExecutionPolicy Bypass` |
| 脚本报 `Unexpected token` / 中文乱码 | 脚本存成 **UTF-8 with BOM**，PS 5.1 会按 ANSI 读无 BOM 的中文 |
| `pnpm install` 后插件列表没变 | `link:` 目标不存在也会「装成功」；用 `-Mode verify` 看哪些目录缺 |
| 插件装了但设置页没有 | 装载行 `name` 解析不了：用 DSH 的 `guard_audit` 工具查 |
| MCP 工具全用不了 | `cordis.patch.yml` 里 node / launcher 路径指向旧盘 |
| REA 起不来 | launcher 还有第二个参数（版本 pin），漏了会报参数错 |
| 默认模型报 provider 不存在 | 那个 provider 指向本地网关，网关是**外部程序**，不在本包范围 |

---

## 不能自动的部分

- **凭据**：`.credentials.yaml` 落在 `DSH_HOME` 根。整文件拷贝，不进 git，不贴给模型。
- **`cordis.patch.yml` 的宿主路径**：10 处，脚本只**列举**不**改**——改错会把 MCP 配置写坏。
- **`app.asar` 被改过的宿主**：某些红队/逆向模式插件会 patch 安装体，换机器请装原版宿主再装插件。
- **本地网关**：本地模型代理是独立程序，得单独装。

---

## 已知边界

- 面向 **Windows + PowerShell 5.1/7**。Linux/macOS 的 DSH 布局不同，脚本不适用。
- `import` 会覆盖 profile 配置（先打 `.bak-migrate-<时间戳>`）；请先 `verify` 再 `import`。
- 只覆盖 profile 层。宿主本身的安装（安装包 / 内置 bundle）不在范围内。
- 清单里的数量是某台机器某时刻的实测值；你的会不一样。

---

## License

MIT。见 [LICENSE](LICENSE)。
