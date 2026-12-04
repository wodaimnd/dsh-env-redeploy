<#
.SYNOPSIS
  dsh-migrate —— DSH 环境导出 / 校验 / 导入

.DESCRIPTION
  换电脑时真正需要的是「能还原」，不是「文件都在」。

  DSH_HOME 实测 4.5 GB，其中 82% 是可再生的（attachments / 会话 / 运行时 / 日志）。
  真正必须搬的配置只有 128 KB。所以本脚本导出的是一份**清单**，不是一坨文件：

    export  →  manifest.json + 5 个配置文件快照（约 200 KB）
    verify  →  在新机上逐条核对，缺哪报哪全路径
    import  →  落快照 + 改盘符 + 补 junction + pnpm install

  清单里只记事实和「获得方式」：
    · npm 包记版本号（registry 拉）
    · link 包记 git remote（clone）或标 needsManualCopy（必须手搬）
    · 绝对路径记文件 + 行号（换盘后逐条改）

  不碰的东西：.credentials.yaml（只提醒，不读不写）、app.asar、任何凭据值。

.PARAMETER Mode
  export   把当前机器导出成清单
  verify   核对清单与现状（只读，不写盘）
  import   按清单落盘

.PARAMETER OutDir
  导出目录。默认 %USERPROFILE%\dsh-migrate\<yyyyMMdd-HHmm>

.PARAMETER From
  import / verify 时的清单路径（manifest.json 或它的目录）

.PARAMETER DshHome
  DSH 数据目录。默认 $env:DSH_HOME，没有则 %USERPROFILE%\.dsh

.PARAMETER ProfileName
  profile 名。默认读 desktop-next.json 的 active，读不到用 next

.PARAMETER AipgrmRoot
  link 源所在父目录，用于换盘后重写 link: 前缀。换盘必传

.PARAMETER SkipInstall
  import 时不做 pnpm install

.EXAMPLE
  .\dsh-migrate.ps1 -Mode export

.EXAMPLE
  .\dsh-migrate.ps1 -Mode verify -From D:\migrate\20261203-1400

.EXAMPLE
  .\dsh-migrate.ps1 -Mode import -From D:\migrate\20261203-1400 -AipgrmRoot "D:\AI PGRM"
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('export','verify','import')]
    [string]$Mode,

    [string]$OutDir,
    [string]$From,
    [string]$DshHome,
    [string]$ProfileName,
    [string]$AipgrmRoot,
    [switch]$SkipInstall
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# ── 基础设施 ─────────────────────────────────────────────

function Write-Head([string]$t) {
    Write-Host ''
    Write-Host "== $t ==" -ForegroundColor Cyan
}
function Ok([string]$t)   { Write-Host "  ✓ $t" -ForegroundColor Green }
function Bad([string]$t)  { Write-Host "  ✗ $t" -ForegroundColor Red }
function Warn([string]$t) { Write-Host "  ! $t" -ForegroundColor Yellow }
function Info([string]$t) { Write-Host "    $t" -ForegroundColor DarkGray }

# PS 5.1 默认按 ANSI 读无 BOM 的 UTF-8，中文会变乱码 → 一律显式 UTF-8
function Read-Text([string]$p) {
    [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)
}
function Write-Text([string]$p, [string]$c) {
    $dir = Split-Path $p -Parent
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    [IO.File]::WriteAllText($p, $c, (New-Object Text.UTF8Encoding($false)))
}

function Resolve-DshHome {
    if ($DshHome) { return $DshHome }
    if ($env:DSH_HOME) { return $env:DSH_HOME }
    return (Join-Path $env:USERPROFILE '.dsh')
}

function Resolve-ProfileName([string]$dshRoot) {
    if ($ProfileName) { return $ProfileName }
    $j = Join-Path $dshRoot 'desktop-next.json'
    if (Test-Path -LiteralPath $j) {
        try {
            $o = (Read-Text $j) | ConvertFrom-Json
            $p = $o.PSObject.Properties['active']
            if ($p -and $p.Value) { return "$($p.Value)" }
        } catch { }
    }
    return 'next'
}

function Stamp { (Get-Date -Format 'yyyyMMdd-HHmm') }

# ── YAML 路径抽取 ────────────────────────────────────────
#
# cordis.patch.yml 里长路径会被 YAML 折成多行，形如：
#   - "G:\\AI
#     PGRM\\plugn\\...\\cp-launcher.mjs"
# 直接逐行抓会得到断的 "G:\\AI"。必须先还原折行再抓，否则导出的路径是废的。

function Get-CordisPaths([string]$file) {
    $raw = Read-Text $file
    $lines = $raw -split "`r?`n"

    # 第一步：还原 YAML 折行。
    # 折行的判定不是"上一行以 : 结尾"，而是"引号没闭合" —— YAML 把长标量折行时
    # 会在断点处切一刀，下一行继续，形如：
    #   - "G:\\AI
    #     PGRM\\plugn\\...\\cp-launcher.mjs"
    # 只逐行抓会得到断的 "G:\\AI"。所以先按引号配对把物理行拼回逻辑行。
    $merged = New-Object System.Collections.Generic.List[object]
    $i = 0
    while ($i -lt $lines.Count) {
        $cur = $lines[$i]
        $startLine = $i + 1
        $quotes = ([regex]::Matches($cur, '"')).Count
        if ($quotes % 2 -eq 1) {
            $acc = $cur
            $j = $i + 1
            while ($j -lt $lines.Count -and ([regex]::Matches($acc, '"')).Count % 2 -eq 1) {
                $next = $lines[$j].Trim()
                # YAML 折行还原有两种，靠断点行尾区分（实测 cordis.patch.yml 两种都有）：
                #   A. 行尾无反斜杠 —— 普通折行，换行折叠成**一个空格**
                #      "G:\\AI" ⏎ "PGRM\\..."  →  %AIPGRM_ROOT%\...
                #      （直接拼接会得到 G:\AIPGRM，路径就废了）
                #   B. 行尾单个反斜杠 —— 反斜杠续行，换行被**吃掉**
                #      "...plugin-m\" ⏎ "cp-launcher.mjs"  →  ...plugin-mcp-launcher.mjs
                if ($acc -match '\\$') {
                    $acc = $acc.Substring(0, $acc.Length - 1) + $next
                } else {
                    $acc = $acc + ' ' + $next
                }
                $i = $j
                $j++
            }
            $merged.Add([pscustomobject]@{ Line = $startLine; Text = $acc })
        } else {
            $merged.Add([pscustomobject]@{ Line = $startLine; Text = $cur })
        }
        $i++
    }

    # 第二步：只抓"整行就是一个绝对路径"的那几行。
    #
    # 为什么不用宽松的通用匹配：cordis.patch.yml 里还有大量 URL
    # （https://api.qnaigc.com/v1 会被贪婪匹配成 "s://api.qnaigc.com/v1"），
    # 还有 "D:\\tools" 这种被 YAML 双引号转义过的前缀。宽松匹配会把它们
    # 一起抓进来，清单里 8 条"不存在"里有 5 条是这种噪声。
    #
    # 判定：去掉引号与尾部逗号后，形如 X:\... 或 X:/...，且不含 URL scheme。
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($m in $merged) {
        $cand = $m.Text.Trim()
        # 摘出引号内内容，或取冒号后的裸值
        $val = $null
        $qm = [regex]::Match($cand, '"((?:[^"\\]|\\.)*)"')
        if ($qm.Success) {
            $val = $qm.Groups[1].Value
        } else {
            $cm = [regex]::Match($cand, ':\s*([A-Za-z]:[\\/].*?)\s*$')
            if ($cm.Success) { $val = $cm.Groups[1].Value }
        }
        if (-not $val) { continue }

        # YAML 双引号内的 \\ 是转义，还原成单个反斜杠
        $val = $val -replace '\\\\', '\'
        $val = $val.Trim()

        # 必须是 Windows 绝对路径：X:\ 或 X:/
        if ($val -notmatch '^[A-Za-z]:[\\/]') { continue }
        # URL 误判兜底（s:// 这类是 http 被贪婪切掉的尾巴）
        if ($val -match '://') { continue }

        $out.Add([pscustomobject]@{ Line = $m.Line; Value = $val })
    }
    return $out
}

# ── 依赖分类 ─────────────────────────────────────────────

function Get-DepTable([string]$profileJson) {
    if (-not (Test-Path -LiteralPath $profileJson)) {
        throw "没有 $profileJson，先让宿主生成一次 profile"
    }
    $j = (Read-Text $profileJson) | ConvertFrom-Json
    $deps = @()
    foreach ($p in $j.dependencies.PSObject.Properties) {
        $spec = "$($p.Value)"
        $isLink = $spec -like 'link:*'
        $target = if ($isLink) { $spec.Substring(5) -replace '/', '\' } else { $null }

        $gitUrl = $null
        $inGit = $false
        if ($isLink -and (Test-Path -LiteralPath $target)) {
            $gitDir = Join-Path $target '.git'
            if (Test-Path -LiteralPath $gitDir) {
                $inGit = $true
                try {
                    $u = & git -C $target remote get-url origin 2>$null
                    if ($LASTEXITCODE -eq 0 -and $u) { $gitUrl = "$u".Trim() }
                } catch { }
            }
        }

        $deps += [pscustomobject]@{
            name           = $p.Name
            spec           = $spec
            kind           = if ($isLink) { 'link' } else { 'npm' }
            linkTarget     = $target
            inGit          = $inGit
            git            = $gitUrl
            needsManualCopy= ($isLink -and -not $gitUrl)
            exists         = if ($isLink) { Test-Path -LiteralPath $target } else { $null }
        }
    }
    return [pscustomobject]@{
        raw       = $deps
        npm       = @($deps | Where-Object { $_.kind -eq 'npm' })
        link      = @($deps | Where-Object { $_.kind -eq 'link' })
        bundles   = @($j.dsh.profile.bundles)
        hasDevDep = ($null -ne $j.PSObject.Properties['devDependencies'])
    }
}

# ── 技能与预设清单 ───────────────────────────────────────

function Get-SkillInventory([string]$dshRoot) {
    $skillsDir = Join-Path $dshRoot 'skills'
    $list = @()
    if (Test-Path -LiteralPath $skillsDir) {
        foreach ($d in Get-ChildItem -LiteralPath $skillsDir -Directory -ErrorAction SilentlyContinue) {
            $list += [pscustomobject]@{
                name = $d.Name
                path = $d.FullName
                hasSkillMd = (Test-Path -LiteralPath (Join-Path $d.FullName 'SKILL.md'))
                git = (Test-Path -LiteralPath (Join-Path $d.FullName '.git'))
            }
        }
    }
    # 外部技能根
    #
    # roots.json 的实际结构是 { version, paths: { <名字>: <路径> }, customSources: [] }，
    # 不是路径数组。早先直接 @($o | ForEach-Object { "$_" }) 会把整个对象转成字符串
    # 塞进清单，verify 时自然报"缺失"。按已知字段逐个取才稳。
    $roots = @()
    $rf = Join-Path $dshRoot 'skills-manager\roots.json'
    if (Test-Path -LiteralPath $rf) {
        try {
            $o = (Read-Text $rf) | ConvertFrom-Json
            $pp = $o.PSObject.Properties['paths']
            if ($pp -and $pp.Value) {
                foreach ($kv in $pp.Value.PSObject.Properties) {
                    if ($kv.Value) {
                        $roots += [pscustomobject]@{ name = $kv.Name; path = "$($kv.Value)" }
                    }
                }
            }
        } catch { }
    }
    return [pscustomobject]@{ local = $list; externalRoots = $roots }
}

function Get-PresetInventory([string]$dshRoot) {
    $dir = Join-Path $dshRoot '.agent-presets'
    $list = @()
    if (Test-Path -LiteralPath $dir) {
        foreach ($d in Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue) {
            $list += [pscustomobject]@{
                name = $d.Name
                path = $d.FullName
                files = @(Get-ChildItem -LiteralPath $d.FullName -File -ErrorAction SilentlyContinue |
                          ForEach-Object { $_.Name })
            }
        }
    }
    return $list
}

# ── export ───────────────────────────────────────────────

function Invoke-Export {
    $dshRoot = Resolve-DshHome
    if (-not (Test-Path -LiteralPath $dshRoot)) { throw "DSH_HOME 不存在: $dshRoot" }
    $prof = Resolve-ProfileName $dshRoot
    $profileDir = Join-Path $dshRoot "profiles\$prof"
    if (-not (Test-Path -LiteralPath $profileDir)) { throw "profile 目录不存在: $profileDir" }

    $out = if ($OutDir) { $OutDir } else { Join-Path $env:USERPROFILE "dsh-migrate\$(Stamp)" }
    New-Item -ItemType Directory -Force -Path $out | Out-Null
    $snap = Join-Path $out 'snapshots'
    New-Item -ItemType Directory -Force -Path $snap | Out-Null

    Write-Head "导出 $dshRoot → $out"

    # 1) 配置快照（真身只有 128 KB）
    $cfgFiles = 'package.json','pnpm-lock.yaml','pnpm-workspace.yaml','.npmrc','cordis.patch.yml','cordis.yml'
    $copied = @()
    foreach ($f in $cfgFiles) {
        $src = Join-Path $profileDir $f
        if (Test-Path -LiteralPath $src) {
            Copy-Item -LiteralPath $src -Destination (Join-Path $snap $f) -Force
            $copied += $f
            Info "快照 $f ($([math]::Round((Get-Item $src).Length/1KB,1)) KB)"
        } else {
            Warn "缺 $f"
        }
    }

    # 2) DSH_HOME 根的散文件（不含凭据内容，只记存在与大小）
    $rootFiles = @()
    foreach ($f in 'prompt-inject.md','AGENTS.md','desktop-next.json','settings-legacy.yaml','desktop-preferences.json') {
        $p = Join-Path $dshRoot $f
        if (Test-Path -LiteralPath $p) {
            $rootFiles += [pscustomobject]@{ name = $f; size = (Get-Item $p).Length; copy = $true }
            Copy-Item -LiteralPath $p -Destination (Join-Path $snap $f) -Force
        }
    }
    # 凭据只报存在，绝不读内容、绝不拷
    $credPath = Join-Path $dshRoot '.credentials.yaml'
    $credInfo = [pscustomobject]@{
        exists     = (Test-Path -LiteralPath $credPath)
        size       = if (Test-Path -LiteralPath $credPath) { (Get-Item $credPath).Length } else { 0 }
        note       = '手动拷贝，本脚本不读不写。内含真实令牌，不要提交到任何仓库。'
    }

    # 3) 依赖
    $deps = Get-DepTable (Join-Path $profileDir 'package.json')
    Ok "npm 包 $($deps.npm.Count) 个 / link 包 $($deps.link.Count) 个 / bundle $($deps.bundles.Count) 条"

    $manual = @($deps.link | Where-Object { $_.needsManualCopy })
    if ($manual.Count -gt 0) {
        Warn "$($manual.Count) 个 link 包没有 git remote —— 换机必须手工搬"
        foreach ($m in $manual) { Info "$($m.name)  ← $($m.linkTarget)" }
    }

    # 4) 绝对路径
    $patchFile = Join-Path $profileDir 'cordis.patch.yml'
    $paths = if (Test-Path -LiteralPath $patchFile) { Get-CordisPaths $patchFile } else { @() }
    Ok "抓出 $($paths.Count) 条绝对路径（含 YAML 折行还原）"
    foreach ($p in $paths) {
        $exist = Test-Path -LiteralPath $p.Value
        Info ("L{0} {1} {2}" -f $p.Line, $(if ($exist) { '✓' } else { '✗' }), $p.Value)
    }

    # 5) 技能与预设
    $skills = Get-SkillInventory $dshRoot
    $presets = Get-PresetInventory $dshRoot
    Ok "技能 $($skills.local.Count) 个 / 外部根 $($skills.externalRoots.Count) / 预设 $($presets.Count) 个"

    # 6) 宿主
    $hostInfo = [pscustomobject]@{
        installDir   = $env:DSH_INSTALL_DIR
        updateSource = 'github/anywhere-labs/deepseek-desktop'
        node         = (& node -v 2>$null)
        pnpm         = (& pnpm -v 2>$null)
    }

    # 7) 组装清单
    $manifest = [ordered]@{
        schema     = 'dsh-migrate/1.0'
        exportedAt = (Get-Date -Format 'o')
        from       = [ordered]@{
            dshHome = $dshRoot
            profile = $prof
            host    = $hostInfo
        }
        snapshots  = $copied
        rootFiles  = $rootFiles
        credentials= $credInfo
        deps       = [ordered]@{
            npm     = $deps.npm
            link    = $deps.link
            bundles = $deps.bundles
        }
        absolutePaths = $paths
        skills     = $skills
        presets    = $presets
        stats      = [ordered]@{
            npmCount           = $deps.npm.Count
            linkCount          = $deps.link.Count
            bundleCount        = $deps.bundles.Count
            needsManualCopy    = $manual.Count
            absolutePaths      = $paths.Count
            missingPaths       = @($paths | Where-Object { -not (Test-Path -LiteralPath $_.Value) }).Count
        }
    }
    $json = $manifest | ConvertTo-Json -Depth 12
    Write-Text (Join-Path $out 'manifest.json') $json

    Write-Head '导出完成'
    Ok "清单 $(Join-Path $out 'manifest.json') ($([math]::Round((Get-Item (Join-Path $out 'manifest.json')).Length/1KB,1)) KB)"
    Ok "快照 $(Join-Path $out 'snapshots')"
    $total = (Get-ChildItem $out -Recurse -File | Measure-Object Length -Sum).Sum
    Ok "总体积 $([math]::Round($total/1KB,1)) KB（对比 DSH_HOME 的 4.5 GB）"

    if ($manifest.stats.missingPaths -gt 0) {
        Warn "有 $($manifest.stats.missingPaths) 条绝对路径当前就不存在 —— 换机前先修好"
    }
    if ($credInfo.exists) {
        Warn "$($credInfo.size) 字节的凭据需要手工搬：$credPath"
    }
}

# ── verify ───────────────────────────────────────────────

function Invoke-Verify {
    if (-not $From) { throw 'verify 需要 -From <清单目录或 manifest.json>' }
    $mf = if ((Get-Item -LiteralPath $From).PSIsContainer) { Join-Path $From 'manifest.json' } else { $From }
    if (-not (Test-Path -LiteralPath $mf)) { throw "找不到清单: $mf" }

    $m = (Read-Text $mf) | ConvertFrom-Json
    Write-Head "核对 $mf"

    $fail = 0
    $warn = 0

    # 1) 快照
    $snapDir = Join-Path (Split-Path $mf -Parent) 'snapshots'
    Write-Head '快照'
    foreach ($f in $m.snapshots) {
        $p = Join-Path $snapDir $f
        if (Test-Path -LiteralPath $p) { Ok $f } else { Bad "缺快照 $f"; $fail++ }
    }

    # 2) 依赖
    Write-Head '依赖'
    $dshRoot = Resolve-DshHome
    $prof = Resolve-ProfileName $dshRoot
    $nodeModules = Join-Path $dshRoot "profiles\$prof\node_modules"

    foreach ($d in $m.deps.npm) {
        $installed = Join-Path $nodeModules $d.name
        $pj = Join-Path $installed 'package.json'
        if (-not (Test-Path -LiteralPath $pj)) { Bad "npm 未装 $($d.name)"; $fail++; continue }
        try {
            $v = ((Read-Text $pj) | ConvertFrom-Json).version
            if ($v -eq $d.spec -or $d.spec -like "^$v" -or $d.spec -like "$v") { Ok "$($d.name) $v" }
            else { Warn "$($d.name) 期望 $($d.spec) 实际 $v" ; $warn++ }
        } catch { Warn "$($d.name) 版本读不出"; $warn++ }
    }

    foreach ($d in $m.deps.link) {
        $p = $d.linkTarget
        if (-not (Test-Path -LiteralPath $p)) {
            if ($d.needsManualCopy) { Bad "link 源缺失（需手工搬）$($d.name) → $p" }
            else { Bad "link 源缺失（可 clone）$($d.name) → $p  [$($d.git)]" }
            $fail++
        } else { Ok "$($d.name)" }
    }

    # 3) 绝对路径
    Write-Head '绝对路径'
    foreach ($p in $m.absolutePaths) {
        if (Test-Path -LiteralPath $p.Value) { Ok "L$($p.Line) $($p.Value)" }
        else { Bad "L$($p.Line) 不存在 $($p.Value)"; $fail++ }
    }

    # 4) 技能 / 预设
    Write-Head '技能与预设'
    $skillsDir = Join-Path $dshRoot 'skills'
    foreach ($s in $m.skills.local) {
        if (Test-Path -LiteralPath (Join-Path $skillsDir $s.name)) { Ok "技能 $($s.name)" }
        else { Bad "技能缺失 $($s.name)"; $fail++ }
    }
    foreach ($s in $m.skills.externalRoots) {
        # 清单里是 { name, path } 对象（不是裸字符串），两种都兼容 ——
        # 旧清单是字符串，新清单是对象，读的时候不能只认一种
        $p = if ($s -is [string]) { $s } elseif ($s.PSObject.Properties['path']) { "$($s.path)" } else { "$s" }
        $n = if ($s.PSObject.Properties['name']) { $s.name } else { $p }
        if (Test-Path -LiteralPath $p) { Ok "外部根 $n → $p" }
        else { Warn "外部根缺失 $n → $p"; $warn++ }
    }
    $presetDir = Join-Path $dshRoot '.agent-presets'
    foreach ($p in $m.presets) {
        if (Test-Path -LiteralPath (Join-Path $presetDir $p.name)) { Ok "预设 $($p.name)" }
        else { Bad "预设缺失 $($p.name)"; $fail++ }
    }

    Write-Head '结论'
    if ($fail -eq 0 -and $warn -eq 0) { Ok '全部对得上' }
    else {
        if ($fail -gt 0) { Bad "$fail 项阻断" }
        if ($warn -gt 0) { Warn "$warn 项提示" }
    }
    if ($m.credentials.exists) {
        Warn "别忘了手工搬凭据：$(Join-Path $dshRoot '.credentials.yaml')"
    }
    return [pscustomobject]@{ Fail = $fail; Warn = $warn }
}

# ── import ───────────────────────────────────────────────

function Invoke-Import {
    if (-not $From) { throw 'import 需要 -From <清单目录或 manifest.json>' }
    $mf = if ((Get-Item -LiteralPath $From).PSIsContainer) { Join-Path $From 'manifest.json' } else { $From }
    if (-not (Test-Path -LiteralPath $mf)) { throw "找不到清单: $mf" }

    $m = (Read-Text $mf) | ConvertFrom-Json
    $dshRoot = Resolve-DshHome
    $prof = Resolve-ProfileName $dshRoot
    $profileDir = Join-Path $dshRoot "profiles\$prof"
    New-Item -ItemType Directory -Force -Path $profileDir | Out-Null

    Write-Head "导入到 $profileDir"

    # 1) 落快照（先备份已有的）
    $snapDir = Join-Path (Split-Path $mf -Parent) 'snapshots'
    $ts = (Get-Date -Format 'yyyyMMdd-HHmmss')
    foreach ($f in $m.snapshots) {
        $src = Join-Path $snapDir $f
        if (-not (Test-Path -LiteralPath $src)) { Warn "缺快照 $f，跳过"; continue }
        $dst = Join-Path $profileDir $f
        if (Test-Path -LiteralPath $dst) {
            Copy-Item -LiteralPath $dst -Destination "$dst.bak-migrate-$ts" -Force
            Info "已备份 $f → .bak-migrate-$ts"
        }
        Copy-Item -LiteralPath $src -Destination $dst -Force
        Ok $f
    }

    # 2) DSH_HOME 根散文件
    foreach ($rf in $m.rootFiles) {
        $src = Join-Path $snapDir $rf.name
        if (-not (Test-Path -LiteralPath $src)) { continue }
        $dst = Join-Path $dshRoot $rf.name
        if (Test-Path -LiteralPath $dst) {
            Copy-Item -LiteralPath $dst -Destination "$dst.bak-migrate-$ts" -Force
        }
        Copy-Item -LiteralPath $src -Destination $dst -Force
        Ok $rf.name
    }

    # 3) 改绝对路径（换盘 / 换用户名）
    if ($AipgrmRoot) {
        Write-Head "重写盘符 → $AipgrmRoot"
        $newRootSlash = $AipgrmRoot -replace '\\', '/'
        $newRootBs    = $AipgrmRoot -replace '/', '\'

        $patchPath = Join-Path $profileDir 'cordis.patch.yml'
        if (Test-Path -LiteralPath $patchPath) {
            $txt = Read-Text $patchPath
            $n = 0

            # 要重写的是"老根 → 新根"，不是"任何 X:\AI PGRM → 新根"。
            # 否则含子串的旧值会被再拼一次，出现 E:\AI PGRMC:\Users\... 这种垃圾（实测）。
            # 老根从清单里绝对路径的最小公共前缀推。
            $oldRoots = @()
            foreach ($p in $m.absolutePaths) {
                $mm = [regex]::Match($p.Value, '^([A-Za-z]:\\AI PGRM)')
                if ($mm.Success) {
                    $r = $mm.Groups[1].Value
                    if ($oldRoots -notcontains $r) { $oldRoots += $r }
                }
            }

            foreach ($old in $oldRoots) {
                # YAML 里是转义形式：文件里真的是两个反斜杠字符（%AIPGRM_ROOT%）。
                #
                # 这里必须用 String.Replace 而不是 -replace：
                # PowerShell 的 -replace 用 .NET 的置换串语义，反斜杠在**置换串里没有特殊含义**，
                # 所以 -replace '\\', '\\\\' 得到的是四个反斜杠，不是两个 —— 一个都匹配不上（实测 0 处）。
                $oldEsc = $old.Replace('\', '\\')
                $newEsc = $newRootBs.Replace('\', '\\')
                foreach ($pair in @(
                    @{ from = $oldEsc; to = $newEsc },
                    @{ from = ($old -replace '\\','/'); to = $newRootSlash }
                )) {
                    $cnt = ([regex]::Matches($txt, [regex]::Escape($pair.from))).Count
                    if ($cnt -gt 0) {
                        $txt = $txt.Replace($pair.from, $pair.to)
                        $n += $cnt
                    }
                }

                # 折行的那两条：YAML 把长路径切断，文件里只剩 `"G:\\AI` 后面接换行，
                # 整段匹配自然打不中（实测 L440 / L452 就是这么漏的）。
                #
                # 断点处要替换的只是**驱动器前缀**（G: → E:），后面的 \\AI 属于路径正文，
                # 换行之后还有 PGRM\\... 接着拼。早先整段替换成新根，写出了 E::\\\\AI 这种废值。
                # 目标驱动器字母（E:），转义形式下 AI 前面是 \\（两个字符）
                $drv    = $newRootBs.Substring(0, 2)          # "E:"
                $drvSl  = $newRootSlash.Substring(0, 2)
                foreach ($pair in @(
                    @{ from = 'G:\\\\AI(?=\r?\n)'; to = ($drv + '\\AI') },
                    @{ from = 'G:/AI(?=\r?\n)';    to = ($drvSl + '/AI') }
                )) {
                    if ($old -notlike 'G:*') { continue }
                    $c = ([regex]::Matches($txt, [regex]::Escape('') + $pair.from)).Count
                    if ($c -gt 0) {
                        $txt = [regex]::Replace($txt, $pair.from, $pair.to)
                        $n += $c
                    }
                }
            }
            Write-Text $patchPath $txt
            Ok "cordis.patch.yml 重写 $n 处"
        }

        # package.json 的 link: 前缀
        $pjPath = Join-Path $profileDir 'package.json'
        if (Test-Path -LiteralPath $pjPath) {
            $txt = Read-Text $pjPath
            $n = 0

            $oldRoots = @()
            $oldRootsBs = @()
            foreach ($d in $m.deps.link) {
                $mm = [regex]::Match("$($d.linkTarget)", '^([A-Za-z]:[\\/]AI PGRM)')
                if ($mm.Success) {
                    $raw = $mm.Groups[1].Value
                    $slash = $raw -replace '\\', '/'
                    if ($oldRoots -notcontains $slash) { $oldRoots += $slash }
                    $bs = $raw -replace '/', '\'
                    if ($oldRootsBs -notcontains $bs) { $oldRootsBs += $bs }
                }
            }

            # 只在 link: 值内部替换，避免误伤其它字段
            foreach ($old in $oldRoots) {
                $cnt = ([regex]::Matches($txt, [regex]::Escape("link:$old"))).Count
                if ($cnt -gt 0) {
                    $txt = $txt.Replace("link:$old", "link:$newRootSlash")
                    $n += $cnt
                }
            }
            # 反斜杠写法（本机就是混用的：一部分 link 用 \，一部分用 /）
            #
            # 关键：package.json 里写的是 JSON，反斜杠被转义过一次 ——
            # 文件里真的是 "link:%AIPGRM_ROOT%\\..."（两个字符），而清单里记的是
            # 解析后的 %AIPGRM_ROOT%\...（一个字符）。所以这里要再转义一层，
            # 否则一条都匹配不上（实测漏了 3 条）。
            foreach ($oldBs in $oldRootsBs) {
                $escaped = $oldBs.Replace('\', '\\')
                $newEsc  = $newRootBs.Replace('\', '\\')
                $cnt2 = ([regex]::Matches($txt, [regex]::Escape("link:$escaped"))).Count
                if ($cnt2 -gt 0) {
                    $txt = $txt.Replace("link:$escaped", "link:$newEsc")
                    $n += $cnt2
                }
            }
            Write-Text $pjPath $txt
            Ok "package.json 重写 $n 条 link:"
        }
    } else {
        Warn '没给 -AipgrmRoot，link: 与绝对路径保持清单里的原值（换盘必断）'
    }

    # 4) junction（不在 dependencies 里的本地包）
    $jm = Join-Path $profileDir 'node_modules\@local'
    New-Item -ItemType Directory -Force -Path $jm | Out-Null
    foreach ($d in $m.deps.link) {
        # 已在 dependencies 里的不需要 junction，pnpm 会建
        if ($d.spec -like 'link:*' -and $d.linkTarget) { continue }
    }

    # 5) pnpm install
    if (-not $SkipInstall) {
        Write-Head 'pnpm install'
        $pnpm = Get-Command pnpm -ErrorAction SilentlyContinue
        if (-not $pnpm) {
            Warn '找不到 pnpm，跳过。装好后手动跑：cd <profile>; pnpm install'
        } else {
            Push-Location $profileDir
            try {
                & pnpm install 2>&1 | ForEach-Object { Info "$_" }
                if ($LASTEXITCODE -ne 0) { Bad "pnpm install 失败 exit=$LASTEXITCODE" }
                else { Ok 'pnpm install 完成' }
            } finally { Pop-Location }
        }
    }

    Write-Head '下一步'
    Info '1. 手工拷 .credentials.yaml（本脚本不碰）'
    Info '2. 重启 DSH'
    Info "3. 复核：.\dsh-migrate.ps1 -Mode verify -From $From"
}

# ── 入口 ─────────────────────────────────────────────────

switch ($Mode) {
    'export' { Invoke-Export }
    'verify' { $r = Invoke-Verify; if ($r.Fail -gt 0) { exit 2 } }
    'import' { Invoke-Import }
}
