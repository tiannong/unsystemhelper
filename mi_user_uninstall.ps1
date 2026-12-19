[CmdletBinding()]
param(
    [string[]]$Packages = @(
        'com.mobiletools.systemhelper',
        'com.miui.dmregservice',
        'com.xiaomi.registration'
    ),
    [switch]$VerifyOnly,
    [switch]$Restore,
    [switch]$AutoDownload,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
$ScriptDir = $PSScriptRoot
if (-not $ScriptDir) { $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }

$PlatformToolsZipUrl = 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip'
$R8JarUrl = 'https://dl.google.com/dl/android/maven2/com/android/tools/r8/8.3.37/r8-8.3.37.jar'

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

function Find-LocalR8 {
    $candidates = @(
        (Join-Path $ScriptDir 'r8-8.3.37.jar'),
        (Join-Path $ScriptDir 'r8.jar')
    )
    foreach ($path in $candidates) {
        if (Test-Path $path) { return $path }
    }
    return $null
}

function Find-JavaTool([string]$ExeName) {
    $localCandidates = @(
        (Join-Path $ScriptDir "jdk\bin\$ExeName"),
        (Join-Path $ScriptDir "java\bin\$ExeName"),
        (Join-Path $ScriptDir "bin\$ExeName"),
        (Join-Path $ScriptDir $ExeName)
    )
    foreach ($path in $localCandidates) {
        if (Test-Path $path) {
            return [pscustomobject]@{ Path = $path; Source = '脚本目录' }
        }
    }
    $cmd = Get-Command $ExeName -ErrorAction SilentlyContinue
    if ($cmd) {
        return [pscustomobject]@{ Path = $cmd.Source; Source = '系统 PATH' }
    }
    return $null
}

function Ensure-ScriptDirTools([bool]$NeedBuildTools) {
    Write-Step "1. 检测脚本目录 ($ScriptDir) 下的工具"

    $adbPath = Find-LocalAdb
    $r8Path = Find-LocalR8
    $javaInfo = Find-JavaTool 'java.exe'
    $javacInfo = Find-JavaTool 'javac.exe'

    $missingDownloadable = @()
    if ($adbPath) {
        Write-Ok "adb.exe: $adbPath"
    } else {
        Write-WarnMsg 'adb.exe: 脚本目录下未找到'
        $missingDownloadable += 'adb'
    }

    if ($NeedBuildTools) {
        if ($r8Path) {
            Write-Ok "R8/D8: $r8Path"
        } else {
            Write-WarnMsg 'r8-8.3.37.jar: 脚本目录下未找到'
            $missingDownloadable += 'r8'
        }

        if ($javaInfo) {
            Write-Ok "java.exe ($($javaInfo.Source)): $($javaInfo.Path)"
        } else {
            Write-WarnMsg 'java.exe: 脚本目录及系统 PATH 均未找到'
        }

        if ($javacInfo) {
            Write-Ok "javac.exe ($($javacInfo.Source)): $($javacInfo.Path)"
        } else {
            Write-WarnMsg 'javac.exe: 脚本目录及系统 PATH 均未找到'
        }
    }

    if ($missingDownloadable.Count -gt 0) {
        Write-Host ''
        Write-WarnMsg "脚本目录缺少以下必需工具，请下载并放入脚本目录 ($ScriptDir)："
        if ($missingDownloadable -contains 'adb') {
            Write-Host '  - Android Platform-Tools (adb.exe):' -ForegroundColor White
            Write-Host "    下载地址: $PlatformToolsZipUrl"
            Write-Host "    存放位置: $(Join-Path $ScriptDir 'platform-tools\adb.exe') (或直接放入脚本目录)"
        }
        if ($missingDownloadable -contains 'r8') {
            Write-Host '  - R8 8.3.37 (r8-8.3.37.jar):' -ForegroundColor White
            Write-Host "    下载地址: $R8JarUrl"
            Write-Host "    存放位置: $(Join-Path $ScriptDir 'r8-8.3.37.jar')"
        }

        $doDownload = $AutoDownload.IsPresent
        if (-not $doDownload -and -not $NoPause) {
            Write-Host ''
            $ans = Read-Host '是否现在自动从官方地址下载缺失工具到脚本目录？(输入 Y 下载，直接回车退出)'
            if ($ans -match '^(y|yes)$') {
                $doDownload = $true
            }
        }

        if (-not $doDownload) {
            throw '请先将缺失工具下载并放置到脚本目录后再重新运行。'
        }

        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        if ($missingDownloadable -contains 'adb') {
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
        }

        if ($missingDownloadable -contains 'r8') {
            Write-Step '正在下载 r8-8.3.37.jar 到脚本目录...'
            $targetR8 = Join-Path $ScriptDir 'r8-8.3.37.jar'
            Invoke-WebRequest -Uri $R8JarUrl -OutFile $targetR8
            $r8Path = Find-LocalR8
            if (-not $r8Path) { throw '下载后仍未在脚本目录找到 r8-8.3.37.jar。' }
            Write-Ok "已下载 r8-8.3.37.jar 到: $r8Path"
        }
    }

    if ($NeedBuildTools -and (-not $javaInfo -or -not $javacInfo)) {
        Write-Host ''
        Write-WarnMsg '未在脚本目录 (jdk\bin\) 或系统 PATH 中检测到 JDK (java.exe / javac.exe)。'
        Write-Host '  若手机拒绝标准卸载，将需要 JDK 来编译接口工具。'
        Write-Host '  可将便携版 JDK 解压到脚本目录的 jdk\ 文件夹 (使 jdk\bin\javac.exe 存在)，或在系统安装 JDK。'
        Write-Host '  参考下载地址: https://adoptium.net/'
    }

    $script:AdbPath = $adbPath
    $script:R8Path = $r8Path
    $script:JavaPath = if ($javaInfo) { $javaInfo.Path } else { $null }
    $script:JavacPath = if ($javacInfo) { $javacInfo.Path } else { $null }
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
        return [pscustomobject]@{ Exists = $false; Installed = $false; Stopped = $true; RawLine = 'Not found on device' }
    }
    $userLine = ($text -split "`r?`n" | Where-Object { $_ -match '^\s+User 0:' } | Select-Object -First 1)
    if (-not $userLine) {
        return [pscustomobject]@{ Exists = $true; Installed = $false; Stopped = $false; RawLine = 'No User 0 line' }
    }
    $installed = ($userLine -match 'installed=true')
    $stopped = ($userLine -match 'stopped=true')
    return [pscustomobject]@{
        Exists    = $true
        Installed = $installed
        Stopped   = $stopped
        RawLine   = $userLine.Trim()
    }
}

function Build-ControlDex([string[]]$AllowedPackages) {
    if (-not $script:JavaPath -or -not $script:JavacPath) {
        throw '标准卸载被系统拒绝，需要 JDK (java.exe / javac.exe) 编译接口工具；请安装 JDK 或将 JDK 放到脚本目录的 jdk\ 下。'
    }
    if (-not $script:R8Path -or -not (Test-Path $script:R8Path)) {
        throw '未找到脚本目录下的 r8-8.3.37.jar。'
    }

    $buildDir = Join-Path $env:TEMP 'systemhelper-tools\auto-control-build'
    New-Item -ItemType Directory -Path $buildDir -Force | Out-Null

    $pkgListJava = ($AllowedPackages | ForEach-Object {
        if ($_ -notmatch '^[a-zA-Z0-9._]+$') { throw "非法包名: $_" }
        "`"$_`""
    }) -join ', '

    $javaSource = @"
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;

public final class UserPackageControl {
    private static final Set<String> ALLOWED = new HashSet<String>(Arrays.asList($pkgListJava));

    public static void main(String[] arguments) throws Exception {
        int uid = (Integer) Class.forName("android.os.Process").getMethod("myUid").invoke(null);
        if (uid != 2000) throw new IllegalStateException("Expected ADB shell UID 2000, got " + uid);
        if (arguments.length < 2) {
            throw new IllegalArgumentException("Usage: <inspect|remove-for-user> <packageName>");
        }
        String action = arguments[0];
        String pkg = arguments[1];
        if (!ALLOWED.contains(pkg)) {
            throw new IllegalArgumentException("Unsupported package: " + pkg);
        }
        Class<?> packageManagerInterface = Class.forName("android.content.pm.IPackageManager");
        Object packageManager = Class.forName("android.app.ActivityThread")
                .getMethod("getPackageManager").invoke(null);
        Class<?> packageManagerConstants = Class.forName("android.content.pm.PackageManager");
        int keepData = packageManagerConstants.getField("DELETE_KEEP_DATA").getInt(null);
        int systemApp = packageManagerConstants.getField("DELETE_SYSTEM_APP").getInt(null);
        Method deleteMethod = packageManagerInterface.getMethod("deletePackageAsUser",
                String.class, int.class, Class.forName("android.content.pm.IPackageDeleteObserver"),
                int.class, int.class);
        System.out.println("UID=" + uid);
        System.out.println("METHOD=" + deleteMethod);
        System.out.println("PACKAGE=" + pkg + " USER=0 KEEP_DATA=" + keepData
                + " DELETE_SYSTEM_APP=" + systemApp);
        if (!"remove-for-user".equals(action)) return;
        try {
            deleteMethod.invoke(packageManager, pkg, -1, null, 0, keepData | systemApp);
            System.out.println("REQUEST_SENT_VERIFY_PACKAGE_STATE:" + pkg);
        } catch (InvocationTargetException exception) {
            exception.getCause().printStackTrace();
            System.exit(1);
        }
    }
}
"@

    $javaFile = Join-Path $buildDir 'UserPackageControl.java'
    [System.IO.File]::WriteAllText($javaFile, $javaSource, [System.Text.UTF8Encoding]::new($false))

    Write-Step '编译临时接口调用工具 (javac + D8)...'
    $oldPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $script:JavacPath --release 8 -encoding UTF-8 -d $buildDir $javaFile 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Java 编译失败。' }

        & $script:JavaPath -cp $script:R8Path com.android.tools.r8.D8 --min-api 26 --output $buildDir (Join-Path $buildDir 'UserPackageControl.class') 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'DEX 转换失败。' }
    } finally {
        $ErrorActionPreference = $oldPref
    }

    $dexPath = Join-Path $buildDir 'classes.dex'
    if (-not (Test-Path $dexPath)) { throw '未生成 classes.dex。' }
    Write-Ok "DEX 已就绪: $dexPath"
    return $dexPath
}

function Test-PackageClean([string]$PackageName) {
    $state = Get-PackageUser0State $PackageName
    if (-not $state.Exists) {
        return [pscustomobject]@{
            Package = $PackageName; Status = '设备无此包'; Installed = $false;
            Receivers = 'N/A'; Services = 'N/A'; Process = 'N/A'
        }
    }

    $listRes = Invoke-Adb @('shell', 'pm', 'list', 'packages', '--user', '0', $PackageName)
    $inList = ($listRes.Output -match [regex]::Escape("package:$PackageName"))

    $simRes = Invoke-Adb @('shell', 'cmd', 'package', 'query-receivers', '--components', '--user', '0', '-a', 'android.intent.action.SIM_STATE_CHANGED', '-p', $PackageName)
    $bootRes = Invoke-Adb @('shell', 'cmd', 'package', 'query-receivers', '--components', '--user', '0', '-a', 'android.intent.action.BOOT_COMPLETED', '-p', $PackageName)
    $receiversClean = ($simRes.Output -match 'No receivers found') -and ($bootRes.Output -match 'No receivers found')

    $svcRes = Invoke-Adb @('shell', 'dumpsys', 'activity', 'services', $PackageName)
    $servicesClean = ($svcRes.Output -match '\(nothing\)')

    $psRes = Invoke-Adb @('shell', 'ps', '-A')
    $procPattern = "$([regex]::Escape($PackageName))(?::[^\s]+)?\s*$"
    $procRunning = [bool]($psRes.Output -split "`r?`n" | Where-Object { $_ -match $procPattern })

    $allClean = (-not $state.Installed) -and (-not $inList) -and $receiversClean -and $servicesClean -and (-not $procRunning)
    return [pscustomobject]@{
        Package   = $PackageName
        Status    = if ($allClean) { '已干净卸载 (installed=false)' } else { "异常 (installed=$($state.Installed))" }
        Installed = $state.Installed
        Receivers = if ($receiversClean) { '无' } else { '仍有残留' }
        Services  = if ($servicesClean) { '无' } else { '仍有活动服务' }
        Process   = if ($procRunning) { '运行中' } else { '无' }
    }
}

$exitCode = 0
try {
    Write-Host '============================================================' -ForegroundColor White
    Write-Host '  小米免 Root 用户级卸载工具 (基于 zd-Ethan/systemhelper)' -ForegroundColor White
    Write-Host '============================================================' -ForegroundColor White

    Ensure-ScriptDirTools -NeedBuildTools:(-not $VerifyOnly -and -not $Restore)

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
    $bootCompleted = (Invoke-Adb @('shell', 'getprop', 'sys.boot_completed')).Output.Trim()
    Write-Ok "设备: $model | 系统: $osVer | Android: $androidVer | boot_completed=$bootCompleted | uid=2000 | user=0"

    if ($Restore) {
        Write-Step '恢复模式：重新登记主用户包'
        foreach ($pkg in $Packages) {
            $res = Invoke-Adb @('shell', 'pm', 'install-existing', '--user', '0', $pkg)
            Write-Host "  $pkg => $($res.Output.Trim())"
        }
    } elseif ($VerifyOnly) {
        Write-Step '仅验证模式：检查包状态与开机日志'
        $pattern = ($Packages | ForEach-Object { [regex]::Escape($_) }) -join '|'
        $logRes = Invoke-Adb @('logcat', '-b', 'events', '-d', '-v', 'threadtime')
        $bootStarts = ($logRes.Output -split "`r?`n" | Where-Object { $_ -match "am_proc_start.*($pattern)[,:\]]" })
        if ($bootStarts) {
            Write-WarnMsg "开机事件日志中发现启动记录:`n$($bootStarts -join "`n")"
        } else {
            Write-Ok '开机事件日志 (am_proc_start) 中未发现目标包启动记录'
        }
    } else {
        Write-Step '3. 检查目标包当前状态并尝试标准卸载'
        $needInterface = @()
        $changedAny = $false

        foreach ($pkg in $Packages) {
            $st = Get-PackageUser0State $pkg
            if (-not $st.Exists) {
                Write-WarnMsg "${pkg}: 系统中不存在该包，已跳过"
                continue
            }
            if (-not $st.Installed) {
                Write-Ok "${pkg}: 已是 installed=false，无需重复处理"
                continue
            }

            Write-Host "  正在尝试标准卸载: $pkg ..."
            $pmRes = Invoke-Adb @('shell', 'pm', 'uninstall', '-k', '--user', '0', $pkg)
            if ($pmRes.ExitCode -eq 0 -and $pmRes.Output -match 'Success') {
                Write-Ok "${pkg}: 标准命令卸载成功"
                $changedAny = $true
            } else {
                Write-WarnMsg "${pkg}: 标准卸载被拒绝 ($($pmRes.Output.Trim()))，加入接口方案队列"
                $needInterface += $pkg
            }
        }

        if ($needInterface.Count -gt 0) {
            $dexPath = Build-ControlDex -AllowedPackages $Packages
            $remoteDex = '/data/local/tmp/user-pkg-control.dex'

            Write-Step '4. 推送临时 DEX 并调用 IPackageManager.deletePackageAsUser'
            try {
                $pushRes = Invoke-Adb @('push', $dexPath, $remoteDex)
                if ($pushRes.ExitCode -ne 0) { throw "推送 DEX 失败: $($pushRes.Output)" }

                $chmodRes = Invoke-Adb @('shell', 'chmod', '444', $remoteDex)
                if ($chmodRes.ExitCode -ne 0) { throw "设置 DEX 权限失败: $($chmodRes.Output)" }

                $inspectRes = Invoke-Adb @('shell', "CLASSPATH=$remoteDex app_process /system/bin UserPackageControl inspect $($needInterface[0])")
                if ($inspectRes.ExitCode -ne 0) { throw "接口检查失败: $($inspectRes.Output)" }
                Write-Ok '接口检查通过 (UID=2000, deletePackageAsUser 可用)'

                foreach ($pkg in $needInterface) {
                    $rmRes = Invoke-Adb @('shell', "CLASSPATH=$remoteDex app_process /system/bin UserPackageControl remove-for-user $pkg")
                    if ($rmRes.ExitCode -ne 0 -or $rmRes.Output -notmatch 'REQUEST_SENT_VERIFY_PACKAGE_STATE') {
                        throw "${pkg} 接口卸载请求失败: $($rmRes.Output)"
                    }
                    Write-Ok "${pkg}: 已提交卸载请求"
                    $changedAny = $true
                }
            } finally {
                Write-Step '5. 清理手机端临时 DEX'
                $null = Invoke-Adb @('shell', 'rm', '-f', $remoteDex)
                Write-Ok "已清理 $remoteDex"
            }
        }

        if ($changedAny) {
            Start-Sleep -Seconds 2
        }
    }

    Write-Step '6. 最终状态回读验证'
    $results = foreach ($pkg in $Packages) { Test-PackageClean $pkg }
    $results | Format-Table -AutoSize | Out-String | Write-Host

    if (-not $VerifyOnly -and -not $Restore) {
        Write-Host '提示：若本次新卸载了应用，建议手动重启一次手机后再次运行脚本并加上 -VerifyOnly 参数（或查看状态）确认重启后仍保持 installed=false。' -ForegroundColor Yellow
    }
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
