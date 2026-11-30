# dsh-env-redeploy

> 换一台电脑，用 20 分钟把 DSH（DeepSeek Harness）的插件环境重建回来——而不是靠记忆一个个重装。

一个给 **DSH NEXT 桌面版** 用的迁移技能包：把「这台机器上装了什么、怎么装的、哪些路径写死了」变成一份可复核的清单 + 一个能自己体检的脚本。

---

## 为什么需要它

DSH 的插件环境不是「装几个 npm 包」那么简单，重装时最容易死在这几件事上：

| 坑 | 现象 | 根因 |
|---|---|---|
| `link:` 依赖 | `pnpm install` 直接失败，或装完插件不出现 | 17 个本地插件是 `link:` 目录依赖，盘符变了整串断 |
| 非 npm 的 junction | 插件列表里少一个 | `@local/ggbh-mod-forge` 不在 `dependencies`，是手工建的 Junction |
| pnpm store 路径 | `ERR_PNPM_UNEXPECTED_STORE` | `storeDir` 必须写**基础路径**，带 `/v11` 会拼成 `v11/v11` |
| 配置文件里的绝对路径 | 插件「装了但不出现」，宿主**不报错** | `cordis.patch.yml` 里 8+ 处绝对路径指向旧盘 |
| 宿主内置 bundle | 以为漏装了 | 13 条 bundle 打包在 `resources/app.asar` 里，`node_modules` 下查不到是正常的 |
| 装好但不生效 | 设置页没有、面板消失 | 装载行 `name` 解析不了，用 `guard_audit` 查 |

这个包把上面这些**变成可执行的检查**，而不是一段「记得改路径」的提醒。

---

## 包里有什么

```
dsh-env-redeploy/
├─ SKILL.md                      # 技能本体（给 agent 读的操作手册，含完整清单与排错表）
├─ scripts/deploy.ps1            # 体检 / 落配置 / 自检 三档脚本
├─ templates/
│  ├─ package.json.example       # profile package.json 的形状（含 link: 依赖长什么样）
│  ├─ pnpm-workspace.yaml.example# storeDir / nodeLinker / allowBuilds 的正确写法
│  └─ cordis.patch.yml.example   # 442 行真实 patch 的脱敏版（MCP、provider、禁用行都在）
├─ README.md
├─ CHANGELOG.md
└─ LICENSE
```

`templates/` 里的路径全部脱敏成 `%AIPGRM_ROOT%` / `%USERPROFILE%` / `%DSH_INSTALL_DIR%` / `%NODE_EXE%` 占位符——它是**格式参考**，不是你的真身。真身要从旧机器的 profile 目录拷（见下）。

---

## 三分钟上手

### 1. 从旧机器带走四个文件

```
<DSH_HOME>/profiles/<profile>/package.json
<DSH_HOME>/profiles/<profile>/pnpm-lock.yaml
<DSH_HOME>/profiles/<profile>/pnpm-workspace.yaml
<DSH_HOME>/profiles/<profile>/cordis.patch.yml
```

放进 `dsh-env-redeploy/snapshots/`（目录名必须是 `snapshots`，脚本按它找）。`<DSH_HOME>` 在 Windows 下是 `%USERPROFILE%\.dsh`，profile 名看 `~/.dsh/desktop-next.json` 的 `active` 字段。

> `snapshots/` 默认被 `.gitignore` 忽略——里面是个人路径与 provider 配置。想把它纳入版本管理，先把路径脱敏，再删掉 `.gitignore` 里对应的几行。

### 2. 新机器上先只体检

```powershell
git clone https://github.com/<you>/dsh-env-redeploy.git
cd dsh-env-redeploy
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\deploy.ps1 -Mode check `
  -AipgrmRoot "D:\my-plugins"      # 你的本地插件根目录
```

`check` 只读，输出三张表：link 源目录在不在、`node_modules` 能不能解析、`cordis.patch.yml` 里的绝对路径在不在。**先看缺什么，再动手。**

### 3. 落地并装依赖

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\deploy.ps1 -Mode install `
  -AipgrmRoot "D:\my-plugins" `
  -StoreDir   "D:\pnpm\store"
```

`install` 会：备份现有配置为 `.bak-<时间戳>` → 落 4 个文件 → 改 `storeDir` → 重写 `package.json` 里每个 `link:` 的盘符 → 补 `@local/ggbh-mod-forge` 的 junction → `pnpm install`。

### 4. 自检

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\deploy.ps1 -Mode verify
```

逐条给结论：依赖 33/33 能否解析、bundle 缺失几个、8 条绝对路径在不在、profile 外资产齐不齐、技能数对不对。

---

## 脚本的三档

| 模式 | 是否改盘 | 用途 |
|---|---|---|
| `check` | 否 | 换机前/后体检，先看缺口 |
| `install` | 是（带 `.bak`） | 落配置、改路径、`pnpm install` |
| `verify` | 否 | 装完验收，输出可截图的结论表 |

参数：`-DshHome` `-ProfileName` `-AipgrmRoot` `-StoreDir` `-DshInstallDir` `-HuashuDir` `-SkipInstall`。
`-SkipInstall` 只落配置不装依赖，用来在别的机器上验证脚本本身。

---

## 清单长什么样

四类，缺一类都不完整：

| 类 | 数量（样例） | 迁移方式 |
|---|---|---|
| A. npm 包 | 16 | 靠 `package.json` + `pnpm-lock.yaml` 还原，不用记版本 |
| B. 本地目录 `link:` | 17 | 有 git remote 的 `git clone`，没有的整目录拷 |
| C. 宿主内置 bundle | 13 | **不用装**，打包在 `resources/app.asar` 里 |
| D. profile 外资产 | 技能 / 预设 / 技能外部根 / MCP 运行时 / 凭据 | 逐个拷，见 `SKILL.md` §1 |

第 C 类是最容易被误判的：`dsh.profile.bundles` 里有 41 条，`dependencies` 里只有 33 条，差的 13 条不是漏写，是宿主自带。

---

## 排错速查

| 报错 / 现象 | 处理 |
|---|---|
| `ERR_PNPM_UNEXPECTED_STORE` | `storeDir` 写成 `.../store/v11` 了，改成 `.../store` |
| 脚本报 `running scripts is disabled` | 加 `-ExecutionPolicy Bypass` |
| 脚本报 `Unexpected token` / 中文乱码 | 脚本存成 **UTF-8 with BOM**，PS 5.1 会按 ANSI 读无 BOM 的中文 |
| `pnpm install` 后插件列表没变 | `link:` 目标不存在也会「装成功」；跑 `-Mode check` 看哪些目录缺 |
| 插件装了但设置页没有 | 装载行 `name` 解析不了：用 DSH 的 `guard_audit` 工具查，别猜 |
| MCP 工具全用不了 | `cordis.patch.yml` 里 node / launcher 路径指向旧盘 |
| REA 起不来 | launcher 还有第二个参数（版本 pin），漏了会报参数错 |
| 默认模型报 provider 不存在 | 那个 provider 指向本地网关，网关是**外部程序**，不在本包范围内 |

---

## 不能自动的部分

- **凭据**：`.credentials.yaml` 落在 `DSH_HOME` 根。整文件拷贝，不要进 git，不要贴给模型。
- **`cordis.patch.yml` 里的宿主路径**：8 处以上，脚本只**检查**不**改**——改错会把 MCP 配置写坏。手工逐条替换，再 `-Mode verify`。
- **`app.asar` 被改过的宿主**：某些红队/逆向模式插件会 patch 安装体，换机器请装原版宿主再装插件。
- **本地网关**：本地模型代理是独立程序，得单独装。

---

## 已知边界

- 面向 **Windows + PowerShell 5.1/7**。Linux/macOS 的 DSH 布局不同，脚本不适用。
- 清单里的数量是**某台机器某时刻**的实测值；你的会不一样。脚本不假设数量，逐个解析 `package.json`。
- 只覆盖 profile 层。宿主本身的安装（安装包 / 内置 bundle）不在范围内。
- 集成测试在临时 `DSH_HOME` 里跑过（`-SkipInstall`），**没有**在真实 profile 上跑过 `install`——因为那会覆盖用户配置。请自己先 `check` 再 `install`。

---

## License

MIT。见 [LICENSE](LICENSE)。
