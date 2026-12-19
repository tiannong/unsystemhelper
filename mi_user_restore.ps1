[CmdletBinding()]
param(
    [string[]]$Packages = @(
        'com.mobiletools.systemhelper',
        'com.miui.dmregservice',
        'com.xiaomi.registration'
    ),
    [ValidateSet('allow', 'default', 'keep')]
    [string]$BackgroundMode = 'default',
    [switch]$AutoDownload,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
$ScriptDir = $PSScriptRoot
if (-not $ScriptDir) { $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }

$PlatformToolsZipUrl = 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip'

function Write-Step([string]$Message) {
    Write-Host "`n==> $Message" -ForegroundColor Cyan
}

function Write-Ok([string]$Message) {
    Write-Host "  [OK] $Message" -ForegroundColor Green
}

function Write-WarnMsg([string]$Message) {
    Write-Host "  [!]  $Message" -ForegroundColor Yellow
}

function Write-ErrMsg([string]$Message) {
    Write-Host "  [X]  $Message" -ForegroundColor Red
}

function Find-LocalAdb {
    $candidates = @(
        (Join-Path $ScriptDir 'adb.exe'),
        (Join-Path $ScriptDir 'platform-tools\adb.exe')
    )
    foreach ($path in $candidates) {
        if (Test-Path $path) { return $path }
    }
    return $null
}

function Ensure-ScriptDirAdb {
    Write-Step "1. 检测脚本目录 ($ScriptDir) 下的 ADB 工具"
    $adbPath = Find-LocalAdb
    if ($adbPath) {
        Write-Ok "adb.exe: $adbPath"
        $script:AdbPath = $adbPath
        return
    }

    Write-WarnMsg 'adb.exe: 脚本目录下未找到'
    Write-Host ''
    Write-WarnMsg "脚本目录缺少 ADB 工具，请下载并放入脚本目录 ($ScriptDir)："
    Write-Host '  - Android Platform-Tools (adb.exe):' -ForegroundColor White
    Write-Host "    下载地址: $PlatformToolsZipUrl"
    Write-Host "    存放位置: $(Join-Path $ScriptDir 'platform-tools\adb.exe') (或直接放入脚本目录)"

    $doDownload = $AutoDownload.IsPresent
    if (-not $doDownload -and -not $NoPause) {
        Write-Host ''
        $ans = Read-Host '是否现在自动从官方地址下载 Platform-Tools 到脚本目录？(输入 Y 下载，直接回车退出)'
        if ($ans -match '^(y|yes)$') {
            $doDownload = $true
        }
    }

    if (-not $doDownload) {
        throw '请先将 adb.exe / platform-tools 放置到脚本目录后再重新运行。'
    }

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Write-Step '正在下载并解压 Platform-Tools (adb.exe) 到脚本目录...'
    $tmpZip = Join-Path $env:TEMP "platform-tools-$([guid]::NewGuid().ToString('N')).zip"
    try {
        Invoke-WebRequest -Uri $PlatformToolsZipUrl -OutFile $tmpZip
        Expand-Archive -Path $tmpZip -DestinationPath $ScriptDir -Force
    } finally {
        if (Test-Path $tmpZip) { Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue }
    }

    $adbPath = Find-LocalAdb
    if (-not $adbPath) { throw '解压后仍未在脚本目录找到 adb.exe。' }
    Write-Ok "已下载 adb.exe 到: $adbPath"
    $script:AdbPath = $adbPath
}

function Invoke-Adb([string[]]$AdbArgs) {
    $oldPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $script:AdbPath -d @AdbArgs 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $oldPref
    }
    return [pscustomobject]@{
        ExitCode = $code
        Output   = ($output | ForEach-Object { "$_" }) -join "`n"
    }
}

function Get-PackageUser0State([string]$PackageName) {
    $res = Invoke-Adb @('shell', 'dumpsys', 'package', $PackageName)
    $text = $res.Output
    if ($text -match 'Unable to find package:') {
        return [pscustomobject]@{ Exists = $false; Installed = $false; RawLine = 'Not found on device' }
    }
    $userLine = ($text -split "`r?`n" | Where-Object { $_ -match '^\s+User 0:' } | Select-Object -First 1)
    if (-not $userLine) {
        return [pscustomobject]@{ Exists = $true; Installed = $false; RawLine = 'No User 0 line' }
    }
    return [pscustomobject]@{
        Exists    = $true
        Installed = ($userLine -match 'installed=true')
        RawLine   = $userLine.Trim()
    }
}

$exitCode = 0
try {
    Write-Host '============================================================' -ForegroundColor White
    Write-Host '  小米免 Root 用户级恢复工具 (基于 zd-Ethan/systemhelper)' -ForegroundColor White
    Write-Host '============================================================' -ForegroundColor White

    Ensure-ScriptDirAdb

    Write-Step '2. 检查手机连接状态'
    $stateRes = Invoke-Adb @('get-state')
    if ($stateRes.ExitCode -ne 0 -or $stateRes.Output.Trim() -ne 'device') {
        throw "未检测到唯一已授权的 USB 调试设备。请确保只连接一台手机、开启 USB 调试并允许授权。`nADB 输出: $($stateRes.Output)"
    }

    $idRes = Invoke-Adb @('shell', 'id')
    if ($idRes.Output -notmatch 'uid=2000\(shell\)') {
        throw "ADB shell 身份异常: $($idRes.Output)"
    }
    $userRes = Invoke-Adb @('shell', 'am', 'get-current-user')
    if ($userRes.Output.Trim() -ne '0') {
        throw "当前手机主用户不是 0，实际为: $($userRes.Output.Trim())"
    }

    $model = (Invoke-Adb @('shell', 'getprop', 'ro.product.model')).Output.Trim()
    $osVer = (Invoke-Adb @('shell', 'getprop', 'ro.build.version.incremental')).Output.Trim()
    $androidVer = (Invoke-Adb @('shell', 'getprop', 'ro.build.version.release')).Output.Trim()
    Write-Ok "设备: $model | 系统: $osVer | Android: $androidVer | uid=2000 | user=0"

    Write-Step '3. 重新登记主用户 (User 0) 系统应用'
    foreach ($pkg in $Packages) {
        $st = Get-PackageUser0State $pkg
        if (-not $st.Exists) {
            Write-WarnMsg "${pkg}: 系统分区中不存在该包，已跳过"
            continue
        }
        if ($st.Installed) {
            Write-Ok "${pkg}: 当前已是 installed=true，无需恢复"
        } else {
            $res = Invoke-Adb @('shell', 'pm', 'install-existing', '--user', '0', $pkg)
            if ($res.ExitCode -ne 0 -or $res.Output -notmatch 'installed for user:\s*0') {
                throw "${pkg} 恢复安装失败: $($res.Output)"
            }
            Write-Ok "${pkg}: 已恢复主用户安装登记 ($($res.Output.Trim()))"
        }

        if ($BackgroundMode -ne 'keep') {
            $appOpsRes = Invoke-Adb @('shell', 'cmd', 'appops', 'set', '--user', '0', $pkg, 'RUN_ANY_IN_BACKGROUND', $BackgroundMode)
            if ($appOpsRes.ExitCode -ne 0) {
                Write-WarnMsg "${pkg}: 设置后台权限 ($BackgroundMode) 失败: $($appOpsRes.Output)"
            } else {
                Write-Ok "${pkg}: 后台权限 RUN_ANY_IN_BACKGROUND 已设为 $BackgroundMode"
            }
        }
    }

    Write-Step '4. 恢复后状态回读验证'
    $results = foreach ($pkg in $Packages) {
        $st = Get-PackageUser0State $pkg
        if (-not $st.Exists) {
            [pscustomobject]@{ Package = $pkg; Status = '设备无此包'; InUser0List = 'N/A'; Installed = $false }
            continue
        }
        $listRes = Invoke-Adb @('shell', 'pm', 'list', 'packages', '--user', '0', $pkg)
        $inList = ($listRes.Output -match [regex]::Escape("package:$pkg"))
        [pscustomobject]@{
            Package     = $pkg
            Status      = if ($st.Installed -and $inList) { '已恢复 (installed=true)' } else { "异常 (installed=$($st.Installed))" }
            InUser0List = if ($inList) { '是' } else { '否' }
            Installed   = $st.Installed
        }
    }
    $results | Format-Table -AutoSize | Out-String | Write-Host
} catch {
    $exitCode = 1
    Write-ErrMsg $_.Exception.Message
} finally {
    if (-not $NoPause) {
        Write-Host ''
        Read-Host '执行完毕，按回车键退出' | Out-Null
    }
}

exit $exitCode
