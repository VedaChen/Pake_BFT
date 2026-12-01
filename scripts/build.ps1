<#
  百分兔 本地打包脚本（交互式，不需要任何参数）

  在 PowerShell 里运行：
      .\scripts\build.ps1

  依赖（只需装一次）：
    - Node.js 20.9+ 与 pnpm 10
    - Rust（winget install --id Rustlang.Rustup -e）
    - Visual Studio Build Tools（"使用 C++ 的桌面开发"工作负载）

  产物：output\<版本>\ 文件夹（例如 output\1.1.2\）
  版本号：每次打包自动把最后一位 +1（记录在 output\version.txt）
#>

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot

$script:OutputDir = Join-Path $repoRoot 'output'
$script:VersionFile = Join-Path $script:OutputDir 'version.txt'
$script:VersionLedger = Join-Path $script:OutputDir 'version-ledger.json'
$script:RemoteVersion = $null
$script:SessionVersion = $null

$environments = [ordered]@{
    '1' = @{
        Key        = 'prod'
        Label      = '生产环境'
        Url        = 'https://sc.baifentu.net/web_app/#/'
        Name       = '百分兔'
        SafeDomain = 'sc.baifentu.net'
        Bundle     = $true
        PackageDir = '正式'
        Artifact   = 'prod'
    }
    '2' = @{
        Key        = 'test'
        Label      = '测试环境'
        Url        = 'https://tiku.baifentu.net/web_app/#/'
        Name       = '百分兔测试'
        SafeDomain = 'tiku.baifentu.net'
        Bundle     = $false
        PackageDir = '测试'
        Artifact   = 'test'
    }
}

$architectures = [ordered]@{
    '1' = @{ Label = 'x64（普通电脑）';       List = @('x64') }
    '2' = @{ Label = 'arm64（ARM 设备）';     List = @('arm64') }
    '3' = @{ Label = '两个都要（x64+arm64）'; List = @('x64', 'arm64') }
}

$windowModes = [ordered]@{
    '1' = @{
        Label = '普通窗口（有最小化/最大化/关闭）'
        Flags = @()
    }
    '2' = @{
        Label = '全屏（隐藏全部按钮，用网页「退出应用」退出）'
        Flags = @('--fullscreen')
    }
    '3' = @{
        Label = '无边框窗口（隐藏标题栏，不能拖动）'
        Flags = @('--hide-window-decorations')
    }
}

function Compare-PackageVersion {
    param([string]$Left, [string]$Right)

    # MSI compares numeric fields only; 1.1.10 == 1.1.1 would silently not
    # replace an installed exe, so normalise to 4 padded numbers.
    $lp = @($Left.Split('.'))
    $rp = @($Right.Split('.'))
    for ($i = 0; $i -lt 4; $i++) {
        $l = 0; $r = 0
        if ($i -lt $lp.Count) { [void][int]::TryParse($lp[$i], [ref]$l) }
        if ($i -lt $rp.Count) { [void][int]::TryParse($rp[$i], [ref]$r) }
        if ($l -ne $r) { return [math]::Sign($l - $r) }
    }
    return 0
}

function Get-RemotePublishedVersion {
    param($Environment)

    # Single source of truth shared with the desktop updater: whatever the
    # newest package on the download server is, local builds must stay above.
    # The app URL carries a `#/` hash route; anything appended after it is
    # dropped as a fragment, so strip the fragment before adding the path.
    $base = ($Environment.Url -split '#')[0].TrimEnd('/')
    $manifestUrl = $base + '/download/latest.json'
    try {
        $manifest = Invoke-RestMethod -Uri $manifestUrl -TimeoutSec 10 -Headers @{ 'Cache-Control' = 'no-cache' }
    }
    catch {
        Write-Host ('  ！拿不到线上版本清单：{0}' -f $manifestUrl) -ForegroundColor Yellow
        Write-Host '    本地版本号可能低于线上，安装时会被判定为「已是最新」。' -ForegroundColor Yellow
        return $null
    }

    $highest = $null
    foreach ($entry in $manifest.PSObject.Properties) {
        $value = $entry.Value
        if (-not $value -or -not $value.version) { continue }
        if ($value.version -isnot [string]) { continue }
        if ($null -eq $highest -or (Compare-PackageVersion $value.version $highest) -gt 0) {
            $highest = [string]$value.version
        }
    }
    if ($highest -and $highest -notmatch '^[0-9]+(\.[0-9]+){0,2}$') {
        Write-Host ('  ！线上版本号格式异常：{0}' -f $highest) -ForegroundColor Yellow
        return $null
    }
    return $highest
}

function Read-VersionLedger {
    if (-not (Test-Path -LiteralPath $script:VersionLedger)) { return @{} }
    try {
        $data = Get-Content -LiteralPath $script:VersionLedger -Raw | ConvertFrom-Json
        $table = @{}
        foreach ($property in $data.PSObject.Properties) { $table[$property.Name] = [string]$property.Value }
        return $table
    }
    catch {
        Write-Host ('  ！版本记录文件损坏，按空记录处理：{0}' -f $script:VersionLedger) -ForegroundColor Yellow
        return @{}
    }
}

function Save-VersionLedger {
    param([hashtable]$Table)

    New-Item -ItemType Directory -Force -Path $script:OutputDir | Out-Null
    ($Table | ConvertTo-Json) | Set-Content -LiteralPath $script:VersionLedger -Encoding UTF8
}

function Get-NextVersionAbove {
    param([string]$Base)

    $parts = @($Base.Split('.'))
    while ($parts.Count -lt 3) { $parts += '0' }
    $last = 0
    [void][int]::TryParse($parts[2], [ref]$last)
    $parts[2] = [string]($last + 1)
    return ($parts -join '.')
}

function Test-VersionNotBelow {
    param([string]$Candidate, [string]$Gateway, [string]$Source)

    if (-not $Gateway) { return $true }
    if ((Compare-PackageVersion $Candidate $Gateway) -gt 0) { return $true }

    Write-Host ''
    Write-Host ('  版本号冲突：本次 {0} 不高于 {1}（{2}）' -f $Candidate, $Gateway, $Source) -ForegroundColor Red
    Write-Host '  同版本或更低版本的 MSI 不会替换用户已装的程序，且线上会自动更新判定为「已是最新」。' -ForegroundColor Red
    Write-Host '  请换一个更大的版本号后重试。' -ForegroundColor Red
    return $false
}

function Get-SessionVersion {
    param([string]$MinVersion = $null, [string]$MinSource = '')

    if ($null -ne $script:SessionVersion) { return $script:SessionVersion }

    $previous = '1.1.0'
    if (Test-Path -LiteralPath $script:VersionFile) {
        $saved = Get-Content -LiteralPath $script:VersionFile -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($saved) { $saved = $saved.Trim() }
        if ($saved -match '^[0-9]+(\.[0-9]+){0,2}$') { $previous = $saved }
    }

    $next = Get-NextVersionAbove $previous

    $ledger = Read-VersionLedger
    foreach ($key in $ledger.Keys) {
        if ((Compare-PackageVersion $ledger[$key] $previous) -gt 0) { $previous = $ledger[$key] }
        if ((Compare-PackageVersion (Get-NextVersionAbove $ledger[$key]) $next) -gt 0) {
            $next = Get-NextVersionAbove $ledger[$key]
        }
    }

    if ($MinVersion -and (Compare-PackageVersion $MinVersion $previous) -gt 0) { $previous = $MinVersion }
    if ($MinVersion -and (Compare-PackageVersion (Get-NextVersionAbove $MinVersion) $next) -gt 0) {
        $next = Get-NextVersionAbove $MinVersion
    }

    $script:SessionVersion = [pscustomobject]@{
        Previous = $previous
        Next     = $next
    }
    if ($MinSource) { Write-Host ('  线上最新 {0}（{1}），本次自动改用 {2}' -f $MinVersion, $MinSource, $next) -ForegroundColor DarkGray }
    return $script:SessionVersion
}

function Save-SessionVersion {
    param([ValidateSet('prod', 'test')]$EnvironmentKey = 'prod')

    $version = Get-SessionVersion
    New-Item -ItemType Directory -Force -Path $script:OutputDir | Out-Null
    Set-Content -LiteralPath $script:VersionFile -Value $version.Next -Encoding ASCII
    $ledger = Read-VersionLedger
    $ledger[$EnvironmentKey] = $version.Next
    Save-VersionLedger -Table $ledger
}

function Remove-OldArtifacts {
    param([string]$Directory, [string]$ArtifactKey, [string]$KeepPath)

    $extension = [System.IO.Path]::GetExtension($KeepPath)
    # Only this artifact key's own packages are old builds; prod and prod_slim
    # share a folder and must not delete each other.
    $pattern = '{0}_windows*-v*{1}' -f $ArtifactKey, $extension
    Get-ChildItem -Path $Directory -Filter $pattern -File -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -ne $KeepPath } |
        ForEach-Object {
            Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
            Write-Host ('    已删除旧包：{0}' -f $_.Name) -ForegroundColor DarkGray
        }

    # 顺手清掉早期按版本建子目录留下的目录（如 output\1.1.0\）
    Get-ChildItem -Path $script:OutputDir -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^[0-9]+\.[0-9]+(\.[0-9]+)?$' } |
        ForEach-Object {
            Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host ('    已删除旧目录：{0}' -f $_.Name) -ForegroundColor DarkGray
        }
}

function Write-Title {
    Write-Host ''
    Write-Host '==================================================' -ForegroundColor DarkCyan
    Write-Host '            百分兔  打包工具' -ForegroundColor Cyan
    Write-Host '==================================================' -ForegroundColor DarkCyan
    Write-Host ''
}

function Pause-Menu {
    Write-Host ''
    $null = Read-Host '按回车返回主菜单'
}

function Test-Prerequisites {
    $missing = @()
    foreach ($command in @('node', 'pnpm')) {
        if (-not (Get-Command $command -ErrorAction SilentlyContinue)) { $missing += $command }
    }
    if (-not (Get-Command rustc -ErrorAction SilentlyContinue)) { $missing += 'rust' }
    if ($missing.Count -eq 0) { return $true }

    Write-Host ''
    Write-Host '缺少依赖：' -ForegroundColor Red
    foreach ($item in $missing) {
        if ($item -eq 'node') { Write-Host '  - Node.js 20.9+ : https://nodejs.org/' -ForegroundColor Yellow }
        if ($item -eq 'pnpm') { Write-Host '  - pnpm 10       : npm i -g pnpm@10.26.2' -ForegroundColor Yellow }
        if ($item -eq 'rust') { Write-Host '  - Rust          : winget install --id Rustlang.Rustup -e  （装完重开终端）' -ForegroundColor Yellow }
    }
    return $false
}

function Get-Environment {
    while ($true) {
        Write-Title
        Write-Host '  请选择要打包的环境：' -ForegroundColor White
        Write-Host ''
        foreach ($key in $environments.Keys) {
            $item = $environments[$key]
            Write-Host ('   {0}. {1}  ({2})' -f $key, $item.Label, $item.Url)
        }
        Write-Host '   0. 退出'
        Write-Host ''
        $choice = Read-Host '输入序号'

        if ($choice -eq '0') { return $null }
        if ($environments.Contains($choice)) { return $environments[$choice] }

        Write-Host '输入无效，请重新选择。' -ForegroundColor Red
        Start-Sleep -Milliseconds 700
    }
}

function Get-Architecture {
    param($Environment)

    while ($true) {
        Write-Title
        Write-Host ('  环境：{0}' -f $Environment.Label) -ForegroundColor White
        Write-Host ''
        Write-Host '  请选择目标架构：' -ForegroundColor White
        Write-Host ''
        foreach ($key in $architectures.Keys) {
            Write-Host ('   {0}. {1}' -f $key, $architectures[$key].Label)
        }
        Write-Host '   0. 返回环境选择'
        Write-Host ''
        $choice = Read-Host '输入序号'

        if ($choice -eq '0') { return $null }
        if ($architectures.Contains($choice)) { return $architectures[$choice] }

        Write-Host '输入无效，请重新选择。' -ForegroundColor Red
        Start-Sleep -Milliseconds 700
    }
}

function Get-WindowMode {
    param($Environment)

    while ($true) {
        Write-Title
        Write-Host ('  环境：{0}' -f $Environment.Label) -ForegroundColor White
        Write-Host ''
        Write-Host '  请选择窗口模式：' -ForegroundColor White
        Write-Host ''
        foreach ($key in $windowModes.Keys) {
            Write-Host ('   {0}. {1}' -f $key, $windowModes[$key].Label)
        }
        Write-Host '   0. 返回环境选择'
        Write-Host ''
        Write-Host '  提示：全屏 / 无边框模式没有系统按钮，靠网页的「退出应用」退出。' -ForegroundColor DarkGray
        Write-Host ''
        $choice = Read-Host '输入序号'

        if ($choice -eq '0') { return $null }
        if ($windowModes.Contains($choice)) { return $windowModes[$choice] }

        Write-Host '输入无效，请重新选择。' -ForegroundColor Red
        Start-Sleep -Milliseconds 700
    }
}

function Invoke-Build {
    param($Environment, $Architecture, $WindowMode)

    Write-Title
    Write-Host ('  环境：{0}' -f $Environment.Label) -ForegroundColor White
    Write-Host ('  架构：{0}' -f $Architecture.Label) -ForegroundColor White
    Write-Host ('  窗口：{0}' -f $WindowMode.Label) -ForegroundColor White
    Write-Host ''

    $width = '1200'
    $height = '780'

    Write-Host ''
    Write-Host ('  读取线上版本清单（{0}）...' -f $Environment.Label) -ForegroundColor DarkGray
    $script:RemoteVersion = Get-RemotePublishedVersion -Environment $Environment
    $version = Get-SessionVersion -MinVersion $script:RemoteVersion -MinSource ($Environment.Label + ' latest.json')
    $appVersion = $version.Next

    Write-Host ''
    Write-Host ('  将生成：{0}' -f $Environment.Name) -ForegroundColor DarkCyan
    Write-Host ('    地址     : {0}' -f $Environment.Url)
    Write-Host ('    域锁定   : {0}' -f $Environment.SafeDomain)
    Write-Host ('    窗口     : {0}' -f $WindowMode.Label)
    Write-Host ('    版本     : {0}（上次 {1}）' -f $appVersion, $version.Previous)
    if ($script:RemoteVersion) {
        Write-Host ('    线上最新 : {0}' -f $script:RemoteVersion)
    }
    if ($Environment.Bundle) {
        Write-Host '    WebView2 : 内嵌离线安装包（安装包约 140MB）'
    }
    else {
        Write-Host '    WebView2 : 不内嵌（保持小包）'
    }
    Write-Host ''

    $confirm = Read-Host '  开始打包？[Y/n]'
    if ($confirm -eq 'n' -or $confirm -eq 'N') { return }

    if (-not (Test-VersionNotBelow -Candidate $appVersion -Gateway $script:RemoteVersion -Source '线上 latest.json')) {
        Pause-Menu
        return
    }

    if (-not (Test-Prerequisites)) {
        Pause-Menu
        return
    }

    $iconPath = Join-Path $repoRoot 'assets\bft-icon.ico'
    if (-not (Test-Path -LiteralPath $iconPath)) {
        Write-Host ('找不到图标：{0}' -f $iconPath) -ForegroundColor Red
        Pause-Menu
        return
    }

    $injectPath = Join-Path $repoRoot 'scripts\inject\quit-app.js'
    if (-not (Test-Path -LiteralPath $injectPath)) {
        Write-Host ('找不到注入脚本：{0}' -f $injectPath) -ForegroundColor Red
        Pause-Menu
        return
    }

    $nodeModules = Join-Path $repoRoot 'node_modules'
    if (-not (Test-Path -LiteralPath $nodeModules)) {
        Write-Host ''
        Write-Host '==> 首次运行，安装依赖（pnpm install）' -ForegroundColor Green
        pnpm install
        if ($LASTEXITCODE -ne 0) {
            Write-Host 'pnpm install 失败。' -ForegroundColor Red
            Pause-Menu
            return
        }
    }

    $bundleFlag = 'false'
    if ($Environment.Bundle) { $bundleFlag = 'true' }
    Write-Host ''
    Write-Host ('==> 配置 WebView2 打包（{0}）' -f $bundleFlag) -ForegroundColor Green
    node scripts/ci/configure-bundle.mjs windows $bundleFlag
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'configure-bundle 失败。' -ForegroundColor Red
        Pause-Menu
        return
    }

    Write-Host ''
    Write-Host '==> 编译打包工具（pnpm run cli:build）' -ForegroundColor Green
    pnpm run cli:build
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'pnpm run cli:build 失败。' -ForegroundColor Red
        Pause-Menu
        return
    }

    $outputDir = Join-Path $script:OutputDir $Environment.PackageDir
    New-Item -ItemType Directory -Force -Path $outputDir | Out-Null

    $built = @()
    foreach ($oneArch in $Architecture.List) {
        Write-Host ''
        Write-Host ('==> 打包 {0}（{1}）' -f $Environment.Name, $oneArch) -ForegroundColor Green

        if ($oneArch -eq 'arm64') {
            $null = & rustup target add aarch64-pc-windows-msvc 2>&1
        }

        $pakeArgs = @(
            $Environment.Url,
            '--name', $Environment.Name,
            '--icon', $iconPath,
            '--width', $width,
            '--height', $height,
            '--safe-domain', $Environment.SafeDomain,
            '--installer-language', 'zh-CN',
            '--targets', $oneArch,
            '--app-version', $appVersion,
            '--no-restore-last-url',
            '--inject', $injectPath
        )
        if ($WindowMode.Flags.Count -gt 0) { $pakeArgs += $WindowMode.Flags }
        Write-Host ('    node dist/cli.js {0}' -f ($pakeArgs -join ' ')) -ForegroundColor DarkGray

        & node dist/cli.js @pakeArgs
        $pakeExit = $LASTEXITCODE

        # CLI 会把安装包复制到仓库根目录。Windows arm64 上它查找的是
        # "..._aarch64_..." 而 Tauri 实际写 "..._arm64_..."，所以从产物目录兜底。
        $rootMsi = Join-Path $repoRoot ($Environment.Name + '.msi')
        if (-not (Test-Path -LiteralPath $rootMsi)) {
            $candidate = Get-ChildItem -Path (Join-Path $repoRoot 'src-tauri\target') `
                -Recurse -Filter *.msi -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending |
                Select-Object -First 1
            if ($candidate) {
                Copy-Item -LiteralPath $candidate.FullName -Destination $rootMsi -Force
                Write-Host ('    已从产物目录取回：{0}' -f $candidate.FullName) -ForegroundColor DarkYellow
            }
        }

        if (-not (Test-Path -LiteralPath $rootMsi)) {
            Write-Host ('打包 {0} 失败（pake 退出码 {1}）。' -f $oneArch, $pakeExit) -ForegroundColor Red
            continue
        }
        if ($pakeExit -ne 0) {
            Write-Warning ('pake 退出码 {0}，但已取回安装包。' -f $pakeExit)
        }

        # Same name CI produces and the download server serves, so a local build
        # can be uploaded as-is. CI never runs a bundle_webview=false prod build
        # through the normal path, but when it does (prod_slim) the `slim` infix
        # keeps the two packages from colliding.
        $archSuffix = if ($oneArch -eq 'x64') { '64' } else { $oneArch }
        $artifactKey = $Environment.Artifact
        if ($Environment.Key -eq 'prod' -and -not $Environment.Bundle) { $artifactKey = 'prod_slim' }
        $finalName = '{0}_windows{1}_v{2}_baifentu.msi' -f $artifactKey, $archSuffix, $appVersion
        $finalPath = Join-Path $outputDir $finalName
        Move-Item -LiteralPath $rootMsi -Destination $finalPath -Force
        Remove-OldArtifacts -Directory $outputDir -ArtifactKey $artifactKey -KeepPath $finalPath

        $sizeMb = [math]::Round((Get-Item -LiteralPath $finalPath).Length / 1MB, 2)
        $built += New-Object psobject -Property ([ordered]@{
            '架构'     = $oneArch
            '大小(MB)' = $sizeMb
            '文件'     = $finalPath
        })
    }

    Write-Host ''
    if ($built.Count -gt 0) {
        Save-SessionVersion -EnvironmentKey $Environment.Key
        Write-Host ('打包完成（版本 {0}）：' -f $appVersion) -ForegroundColor Green
        $built | Format-Table -AutoSize
        Write-Host ('输出目录：{0}' -f $outputDir) -ForegroundColor Green
    }
    else {
        Write-Host '没有生成任何安装包，请查看上面的报错。' -ForegroundColor Red
    }

    # 还原 tauri.*.conf.json，避免影响下一次(不同环境)的打包
    node scripts/ci/configure-bundle.mjs restore | Out-Null
    Pause-Menu
}

try {
    while ($true) {
        $selectedEnvironment = Get-Environment
        if ($null -eq $selectedEnvironment) { break }

        $selectedArchitecture = Get-Architecture -Environment $selectedEnvironment
        if ($null -eq $selectedArchitecture) { continue }

        $selectedWindowMode = Get-WindowMode -Environment $selectedEnvironment
        if ($null -eq $selectedWindowMode) { continue }

        Invoke-Build -Environment $selectedEnvironment -Architecture $selectedArchitecture -WindowMode $selectedWindowMode
    }
    Write-Host ''
    Write-Host '已退出。' -ForegroundColor DarkGray
}
finally {
    Pop-Location
}
