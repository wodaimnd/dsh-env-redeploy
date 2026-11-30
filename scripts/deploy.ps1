<#
  DSH NEXT profile 迁移脚本（配套 skill: dsh-env-redeploy）

  三档模式：
    check     只读体检：逐个 link 源目录、node_modules 解析、cordis.patch.yml 里的绝对路径
    install   落 snapshots/ 五个配置 → 改 storeDir 与 link 盘符 → 补 ggbh junction → pnpm install
    verify    装完自检：每个依赖能不能解析、每个绝对路径在不在、外部资产齐不齐

  用法：
    powershell -File deploy.ps1 -Mode check
    powershell -File deploy.ps1 -Mode install -AipgrmRoot "D:\my-plugins"
    powershell -File deploy.ps1 -Mode verify

  不做什么：不碰 .credentials.yaml、不调用 plugin_manager（宿主内工具）、不改 app.asar。
#>
[CmdletBinding()]
param(
  [ValidateSet('check', 'install', 'verify')]
  [string]$Mode = 'check',

  [string]$DshHome = $(if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE '.dsh' }),
  [string]$ProfileName = 'next',

  # 本地插件源的父目录（link: 依赖的根）；留空则读 $env:AIPGRM_ROOT
  [string]$AipgrmRoot = $(if ($env:AIPGRM_ROOT) { $env:AIPGRM_ROOT } else { '' }),

  # pnpm 的 store 基础路径；留空则用 $env:LOCALAPPDATA\pnpm\store
  [string]$StoreDir = '',

  # 宿主安装目录；留空则读 $env:DSH_INSTALL_DIR
  [string]$DshInstallDir = $(if ($env:DSH_INSTALL_DIR) { $env:DSH_INSTALL_DIR } else { '' }),

  # huashu-design 的源目录；留空则该 link 项只报告、不修
  [string]$HuashuDir = $(if ($env:HUASHU_DIR) { $env:HUASHU_DIR } else { '' }),

  [switch]$SkipInstall
)

$ErrorActionPreference = 'Stop'
# storeDir 留空时回落到 pnpm 默认位置（注意：写进 pnpm-workspace.yaml 的必须是「基础路径」，
# 不能带 /v11 这种版本子目录，否则 pnpm 会拼成 v11/v11 → ERR_PNPM_UNEXPECTED_STORE）
if (-not $StoreDir) { $StoreDir = Join-Path $env:LOCALAPPDATA 'pnpm\store' }
$SkillRoot   = Split-Path -Parent $PSScriptRoot
$SnapshotDir = Join-Path $SkillRoot 'snapshots'
$ProfileDir  = Join-Path (Join-Path $DshHome 'profiles') $ProfileName
$ProfileJson = Join-Path $ProfileDir 'package.json'
$PatchFile   = Join-Path $ProfileDir 'cordis.patch.yml'

if (-not $StoreDir) { $StoreDir = Join-Path $env:LOCALAPPDATA 'pnpm\store' }

# DSH_INSTALL_DIR 有时是 ...\resources\app.asar 或 ...\app.asar.unpacked，统一裁到安装根
if ($DshInstallDir) {
  $DshInstallDir = $DshInstallDir.TrimEnd('\')
  if ($DshInstallDir -like '*\resources\app.asar.unpacked') { $DshInstallDir = Split-Path (Split-Path $DshInstallDir -Parent) -Parent }
  elseif ($DshInstallDir -like '*\resources\app.asar')         { $DshInstallDir = Split-Path (Split-Path $DshInstallDir -Parent) -Parent }
  elseif ($DshInstallDir -like '*\app.asar.unpacked')          { $DshInstallDir = Split-Path $DshInstallDir -Parent }
  elseif ($DshInstallDir -like '*\app.asar')                   { $DshInstallDir = Split-Path $DshInstallDir -Parent }
}

# 包名 → 源目录（相对 $AipgrmRoot；特殊项单独处理）
$LinkMap = [ordered]@{
  '@local/dsh-plugin-guard'            = 'DSH/plugins/plugin-guard'
  'dsh-cookie-guard'                   = 'DSH/plugins/dsh-cookie-guard'
  '@local/market-lens'                 = 'DSH/plugins/market-lens'
  '@local/winpilot'                    = 'DSH/winpilot/dsh-plugin'
  '@michengai/dsh-skills-manager'      = 'DSH/plugins/dsh-skills-manager'
  '@local/wxmp'                        = 'DSH/wxmp/dsh-plugin'
  'dsh-tidy-display'                   = 'DSH/plugins/dsh-tidy-display'
  'dsh-preset-workshop'                = 'DSH/plugins/dsh-preset-workshop'
  'Xsdsh-purge-next'                   = 'DSH/plugins/Xsdsh-purge-next'
  'multi-platform-releaser'            = 'DSH/plugins/dsh-github-publisher'
  'dsh-our-free-model'                 = 'DSH/plugins/dsh-our-free-model'
  '@local/dsh-offload'                 = 'DSH/plugins/dsh-offload'
  '@local/giff-patch'                  = 'DSH/plugins/giff-patch'
  '@local/market-verdict'              = 'DSH/plugins/market-verdict'
  'eac-design-world'                   = 'Other Tools/eac-design-world'
  '@local/ggbh-mod-forge'              = 'games/CK3/ggbh-mod-forge'
}

function Resolve-LinkTarget([string]$pkg) {
  switch ($pkg) {
    '@local/dsh-plugin-forge-preset' { return (Join-Path $DshHome 'plugin-forge-preset') }
    'huashu-design'                  { return $HuashuDir }
    default {
      if ($LinkMap.Contains($pkg)) { return (Join-Path $AipgrmRoot ($LinkMap[$pkg] -replace '/', '\')) }
      return $null
    }
  }
}

function Get-BundledPnpm {
  $roots = @()
  if ($DshInstallDir) { $roots += (Join-Path $DshInstallDir 'resources\app.asar.unpacked\node_modules\pnpm\bin\pnpm.cjs') }
  if ($env:DSH_INSTALL_DIR) { $roots += (Join-Path $env:DSH_INSTALL_DIR 'node_modules\pnpm\bin\pnpm.cjs') }
  foreach ($r in $roots) { if (Test-Path $r) { return @{ node = $r } } }
  $pn = Get-Command pnpm -ErrorAction SilentlyContinue
  if ($pn) { return @{ exe = $pn.Source } }
  return $null
}

function Invoke-Pnpm([string[]]$pnpmArgs) {
  $p = Get-BundledPnpm
  if (-not $p) { throw '找不到 pnpm：既没有宿主自带的 app.asar.unpacked\node_modules\pnpm，也不在 PATH 上' }
  Push-Location $ProfileDir
  try {
    if ($p.node) {
      $node = (Get-Command node -ErrorAction SilentlyContinue).Source
      if (-not $node) { throw '找不到 node（用来跑宿主自带的 pnpm.cjs）' }
      & $node $p.node @pnpmArgs
    }
    else { & $p.exe @pnpmArgs }
    if ($LASTEXITCODE -ne 0) { throw "pnpm 退出码 $LASTEXITCODE" }
  }
  finally { Pop-Location }
}

function Write-Head([string]$t) { Write-Host ""; Write-Host "== $t ==" -ForegroundColor Cyan }

# 统一 UTF-8 读写：避免 PowerShell 5.1 默认按 ANSI 读 UTF-8 把中文注释读成乱码
function Read-Text([string]$p) { [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) }
function Write-Text([string]$p, [string]$c) { [IO.File]::WriteAllText($p, $c, (New-Object Text.UTF8Encoding($false))) }

# ── 从 cordis.patch.yml 里抽出绝对路径（含被 YAML 折行的长路径） ──────────────
function Get-CordisPaths {
  if (-not (Test-Path $PatchFile)) { return @() }
  $raw = Read-Text $PatchFile
  # YAML 双引号标量折行规则：行尾 `\` = 直接拼接；否则折成一个空格
  $unfolded = [regex]::Replace($raw, '\\\r?\n\s*', '')
  $unfolded = [regex]::Replace($unfolded, '\r?\n\s+', ' ')
  $out = @()
  foreach ($m in [regex]::Matches($unfolded, '"([A-Za-z]:[^"]{3,})"')) {
    $p = $m.Groups[1].Value -replace '\\\\', '\'
    if ($p -match '^[A-Za-z]:\\') { $out += $p }
  }
  $out = $out | Select-Object -Unique
  # 去掉 "X:\a\b\" 这种被其它条目包含的尾斜杠重复项
  $out = $out | Where-Object {
    $self = $_
    -not ($self.EndsWith('\') -and ($out | Where-Object { $_ -ne $self -and $_.StartsWith($self) }))
  }
  return $out
}

# ── 解析统计 ─────────────────────────────────────────────────────────────────
function Get-DepTable {
  if (-not (Test-Path $ProfileJson)) { throw "没有 $ProfileJson，先跑 -Mode install" }
  $j = (Read-Text $ProfileJson) | ConvertFrom-Json
  return $j
}

function Test-Resolvable([string]$name) {
  $p = Join-Path (Join-Path $ProfileDir 'node_modules') ($name -replace '/', '\')
  if ($name.StartsWith('@local/ggbh')) { return (Test-Path $p) }
  return (Test-Path (Join-Path $p 'package.json'))
}

# ── check ────────────────────────────────────────────────────────────────────
function Invoke-Check {
  Write-Head "环境"
  "DSH_HOME        : $DshHome"
  "profile         : $ProfileDir  (存在: $(Test-Path $ProfileDir))"
  "宿主安装目录    : $(if($DshInstallDir){$DshInstallDir}else{'(未设置 DSH_INSTALL_DIR)'})"
  "带 pnpm        : $(if(Get-BundledPnpm){'有'}else{'没有'})"
  "storeDir        : $StoreDir"
  "node            : $((Get-Command node -ErrorAction SilentlyContinue).Source)"

  Write-Head "link 源目录（18 个本地目录，缺一个 pnpm install 就会断）"
  $rows = @()
  foreach ($pkg in @($LinkMap.Keys) + @('@local/dsh-plugin-forge-preset', 'huashu-design')) {
    $t = Resolve-LinkTarget $pkg
    $ok = $t -and (Test-Path $t)
    $git = if ($ok -and (Test-Path (Join-Path $t '.git'))) { 'git' } elseif ($ok) { '无git' } else { '-' }
    $rows += [pscustomobject]@{ 包 = $pkg; 存在 = $ok; 来源 = $git; 路径 = $t }
  }
  $rows | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
  $miss = @($rows | Where-Object { -not $_.存在 })
  if ($miss.Count) {
    Write-Host "缺 $($miss.Count) 个目录：有 git 的重新 clone，标「无git」的只能整目录拷。" -ForegroundColor Yellow
    foreach ($m in $miss) { Write-Host "  - $($m.包) → $($m.路径)" -ForegroundColor Yellow }
  }
}

# ── install ──────────────────────────────────────────────────────────────────
function Invoke-Install {
  if (-not (Test-Path $SnapshotDir)) { throw "没有快照目录 $SnapshotDir" }
  New-Item -ItemType Directory -Force $ProfileDir | Out-Null

  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  Write-Head "落配置（现有文件先备份为 .bak-$stamp）"
  foreach ($f in @('package.json', 'pnpm-lock.yaml', 'pnpm-workspace.yaml', '.npmrc', 'cordis.patch.yml')) {
    $dst = Join-Path $ProfileDir $f
    if (Test-Path $dst) { Copy-Item $dst "$dst.bak-$stamp" -Force }
    Copy-Item (Join-Path $SnapshotDir $f) $dst -Force
    "  $f"
  }
  $cordisyml = Join-Path $ProfileDir 'cordis.yml'
  if (-not (Test-Path $cordisyml)) { Set-Content -Path $cordisyml -Value '[]' -Encoding utf8 }

  Write-Head "改 storeDir → $StoreDir"
  $ws = Join-Path $ProfileDir 'pnpm-workspace.yaml'
  $sd = $StoreDir -replace '\\', '/'
  $y = Read-Text $ws
  if ($y -match '(?m)^\s*storeDir:') {
    $y = [regex]::Replace($y, '(?m)^\s*storeDir:.*$', { param($m) "storeDir: $sd" }, 1)
  }
  else {
    $y = $y.TrimEnd("`r", "`n") + "`n" + "storeDir: $sd`n"
  }
  Write-Text $ws $y
  ($y -split "`n" | Where-Object { $_ -match '^\s*storeDir:' }) | ForEach-Object { "  $_" }

  Write-Head "改 package.json 的 link: 盘符"
  $txt = Read-Text $ProfileJson
  foreach ($pkg in @($LinkMap.Keys) + @('@local/dsh-plugin-forge-preset', 'huashu-design')) {
    $t = Resolve-LinkTarget $pkg
    if (-not $t) { continue }
    $t = $t -replace '\\', '/'
    $pat = '("' + [regex]::Escape($pkg) + '"\s*:\s*")link:[^"]*(")'
    if ($txt -match $pat) { $txt = $txt -replace $pat, ('$1link:' + $t + '$2') }
  }
  # link 值统一成正斜杠（pnpm 两种都认，统一方便 diff）
  $txt = [regex]::Replace($txt, '("link:[A-Za-z]:)([^"]*)', { param($m) $m.Groups[1].Value + ($m.Groups[2].Value -replace '\\\\', '/') })
  Write-Text $ProfileJson $txt

  Write-Head "补 @local/ggbh-mod-forge junction（不在 dependencies 里）"
  $jt = Resolve-LinkTarget '@local/ggbh-mod-forge'
  $jp = Join-Path (Join-Path $ProfileDir 'node_modules') '@local\ggbh-mod-forge'
  if ((Test-Path $jt) -and -not (Test-Path $jp)) {
    New-Item -ItemType Directory -Force (Split-Path $jp) | Out-Null
    New-Item -ItemType Junction -Path $jp -Target $jt | Out-Null
    "  junction → $jt"
  }
  else { "  跳过（源不存在或已存在）" }

  if ($SkipInstall) { Write-Host "`n-SkipInstall：未执行 pnpm install" -ForegroundColor Yellow; return }
  Write-Head "pnpm install（首次几百个包，慢是正常的）"
  Invoke-Pnpm @('install')
  Write-Head "完成"
  "接下来：拷 .credentials.yaml → 改 cordis.patch.yml 的宿主路径 → 重启 DSH → 跑 -Mode verify"
}

# ── verify ───────────────────────────────────────────────────────────────────
function Invoke-Verify {
  $j = Get-DepTable

  Write-Head "依赖解析（package.json 里的每个包）"
  $bad = @()
  foreach ($p in $j.dependencies.PSObject.Properties) {
    $ok = Test-Resolvable $p.Name
    if (-not $ok) { $bad += $p.Name }
    "{0,-45} {1}  {2}" -f $p.Name, $(if ($ok) { 'OK  ' } else { 'MISS' }), $p.Value
  }

  Write-Head "bundle 可解析性（dsh.profile.bundles）"
  # 分类：在 dependencies 里 → 必须在 node_modules 解析；不在里面 → 装进 app.asar 的宿主内置；
  #       @local/* 却不在 dependencies（目前只有 ggbh-mod-forge）→ 走 junction，也必须存在
  $depNames = @($j.dependencies.PSObject.Properties | ForEach-Object { $_.Name })
  $missBundle = @()
  $hostBuiltin = 0
  foreach ($b in $j.dsh.profile.bundles) {
    if ($depNames -contains $b) {
      if (-not (Test-Resolvable $b)) { $missBundle += $b }
    }
    elseif ($b -like '@local/*') {
      if (-not (Test-Resolvable $b)) { $missBundle += "$b (junction 没建)" }
    }
    else { $hostBuiltin++ }
  }
  if ($missBundle.Count) { $missBundle | ForEach-Object { Write-Host "  MISS $_" -ForegroundColor Yellow } }
  "  共 $($j.dsh.profile.bundles.Count) 条：profile 依赖 $($j.dsh.profile.bundles.Count - $hostBuiltin) 条（缺失 $($missBundle.Count)），宿主 app.asar 内置 $hostBuiltin 条"

  Write-Head "cordis.patch.yml 里的绝对路径（换机器最容易漏）"
  $paths = Get-CordisPaths
  $dead = @()
  foreach ($p in $paths) {
    $ok = Test-Path $p
    if (-not $ok) { $dead += $p }
    "{0}  {1}" -f $(if ($ok) { 'OK  ' } else { 'MISS' }), $p
  }
  if (-not $paths.Count) { "  （没抽到路径；若 patch 里有 MCP 行请人工核对）" }

  Write-Head "profile 外资产"
  $ext = [ordered]@{
    'prompt-inject.md'          = Join-Path $DshHome 'prompt-inject.md'
    '.credentials.yaml'         = Join-Path $DshHome '.credentials.yaml'
    'skills 目录'               = Join-Path $DshHome 'skills'
    '.agent-presets'            = Join-Path $DshHome '.agent-presets'
    'skills-manager/roots.json' = Join-Path $DshHome 'skills-manager\roots.json'
  }
  foreach ($k in $ext.Keys) {
    $ok = Test-Path $ext[$k]
    "{0}  {1,-26} {2}" -f $(if ($ok) { 'OK  ' } else { 'MISS' }), $k, $ext[$k]
  }
  $sk = Join-Path $DshHome 'skills'
  if (Test-Path $sk) { "  技能数：" + (Get-ChildItem $sk -Directory).Count + "（基线 15 + 本 skill）" }

  Write-Head "结论"
  "依赖缺失 : $($bad.Count)"
  "bundle缺 : $($missBundle.Count)"
  "路径缺失 : $($dead.Count)"
  if ($bad.Count + $missBundle.Count + $dead.Count -eq 0) {
    Write-Host "文件层通过。还需在 DSH 内跑：plugin_manager list_bundles → guard_audit → mcp__rea__binary_session" -ForegroundColor Green
  }
  else {
    Write-Host "先补上面标 MISS 的项，再重启 DSH；重启后再跑一次本模式。" -ForegroundColor Yellow
  }
}

switch ($Mode) {
  'check'   { Invoke-Check }
  'install' { Invoke-Install }
  'verify'  { Invoke-Verify }
}
