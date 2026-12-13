# unsystemhelper
# 小米免 Root 用户级卸载与恢复工具：使用说明与技术原理

本套脚本基于开源实测方案 [`zd-Ethan/systemhelper`](https://github.com/zd-Ethan/systemhelper) 编写，针对澎湃 OS / Android 17（及 Android 16）小米手机，实现**免 Root、免解锁 Bootloader** 的主用户（User 0）系统组件卸载与无损恢复。

---

## 一、文件清单

| 文件名 | 作用 |
| --- | --- |
| `一键卸载小米SystemHelper与注册服务.bat` | 卸载脚本双击启动器（自动绕过 PowerShell 执行策略限制） |
| `mi_user_uninstall.ps1` | 全自动卸载与验证核心脚本 |
| `一键恢复小米SystemHelper与注册服务.bat` | 恢复脚本双击启动器 |
| `mi_user_restore.ps1` | 全自动恢复主用户安装登记脚本 |
| `使用说明与技术原理.md` | 本文档 |

### 默认处理的三个目标包
1. `com.mobiletools.systemhelper`（SystemHelper，注意**不是**高通的 `com.qualcomm.qti.services.systemhelper`）
2. `com.miui.dmregservice`（小米设备管理注册服务）
3. `com.xiaomi.registration`（小米注册组件）

---

## 二、怎么使用

### 1. 准备工具（放在脚本同一目录下）
脚本会**优先且严格检查自身所在目录**下的工具：
- **卸载与恢复均必需**：`adb.exe`
  - 位置：脚本目录下的 `adb.exe` 或 `platform-tools\adb.exe`
  - 官方下载：https://dl.google.com/android/repository/platform-tools-latest-windows.zip
- **仅 Android 17 接口卸载方式必需**：
  - `r8-8.3.37.jar`：放在脚本目录下
    - 官方下载：https://dl.google.com/dl/android/maven2/com/android/tools/r8/8.3.37/r8-8.3.37.jar
  - **JDK（`java.exe`、`javac.exe`）**：优先读取脚本目录下的 `jdk\bin\`（或 `java\bin\`、`bin\`），若未放置则自动使用系统 `PATH` 中已安装的 JDK（参考下载：https://adoptium.net/）。

> 自动下载支持：如果脚本目录缺少 `adb.exe` 或 `r8-8.3.37.jar`，直接双击 `.bat` 运行时脚本会提示具体缺失项和官方地址；输入 `Y` 并回车即可自动下载并解压到脚本目录。

### 2. 手机端准备
1. 在手机「设置 → 我的设备 → 全部参数与信息」连续点击「OS 版本」开启开发者模式。
2. 进入「更多设置 → 开发者选项」，开启 **USB 调试**（部分小米机型若需调试修改权限，也可按需开启「USB 调试（安全设置）」）。
3. 用数据线连接电脑（确保仅连接这一台设备），在手机弹窗中勾选并点击 **允许 USB 调试**。

### 3. 执行卸载
1. 直接双击 **`一键卸载小米SystemHelper与注册服务.bat`**。
2. 脚本会自动完成以下全流程：
   - 检测脚本目录工具完整性；
   - 校验设备状态（`uid=2000(shell)`、当前用户 `User 0`）；
   - 检查每个包是否已处于 `installed=false`（已卸载的会自动跳过，可重复安全运行）；
   - 先尝试标准命令 `pm uninstall -k --user 0`；若系统拒绝，自动编译临时工具并调用系统接口完成卸载；
   - 清理手机端的 `/data/local/tmp/user-pkg-control.dex`；
   - 回读 `pm list packages`、`dumpsys package`、`query-receivers`、`dumpsys activity services` 和 `ps -A` 输出汇总表格。

   - 即使执行 `cmd appops set --user 0 <包名> RUN\\\_ANY\\\_IN\\\_BACKGROUND ignore` 和 `am force-stop`，手机重启后系统的电话/基带相关组件仍可通过 `android.intent.action.SIM\\\_STATE\\\_CHANGED` 等系统广播（例如 `SIMStateReceiver`）直接把应用拉起。
2. **常规 ADB 命令在 Android 17 / 澎湃 OS 4 上被拦截**：
   - `pm disable-user --user 0` → `Cannot disable system packages.`
   - `pm uninstall -k --user 0` → `only root can delete system app for a particular user`
   - `pm hide --user 0` → 缺少 `android.permission.MANAGE\\\_USERS` 权限
   - 单独禁用 `SIMStateReceiver` → `Shell cannot change component state ...`

### 2. Android 17 接口级用户卸载的实现原理
在 Android 17（如小米澎湃 OS 4）中，`pm` 命令行工具对系统应用的用户级卸载加了前端拦截限制，但底层系统服务接口 `IPackageManager` 仍允许拥有 `UID 2000`（普通 ADB Shell）身份的进程发起指定用户的系统包移除请求。

脚本通过以下步骤在**不获取 Root** 的情况下完成调用：
1. **编译最小化 Java 字节码**：
   使用 `javac --release 8` 将内置的 `UserPackageControl.java` 编译为 `.class`，再通过 Google 官方 `R8/D8`（`com.android.tools.r8.D8 --min-api 26`）转换为 Android Dalvik 字节码 `classes.dex`。
2. **以 ADB Shell 身份通过 `app\_process` 启动**：
   将 `classes.dex` 推送至手机 `/data/local/tmp/user-pkg-control.dex`（权限设为 `444`），然后运行：
   ```text
   CLASSPATH=/data/local/tmp/user-pkg-control.dex app_process /system/bin UserPackageControl ...
   ```
   `app\\\_process` 是 Android 原生启动 Java 进程的工具，此时进程继承 ADB Shell 的 `UID 2000` 权限，无需任何第三方 APK 或 Root 授权。
3. **反射调用 `IPackageManager.deletePackageAsUser`**：
   在进程内通过反射获取 `ActivityThread.getPackageManager()`（即系统级 Binder 接口 `android.content.pm.IPackageManager` 的代理对象），调用其方法：
   ```java
   deletePackageAsUser(
       packageName,                 // 白名单校验过的目标包名
       -1,                          // versionCode = -1（不限定版本）
       null,                        // observer = null（异步调用，不注册旧回调）
       0,                           // userId = 0（仅针对主用户 User 0）
       DELETE_KEEP_DATA | DELETE_SYSTEM_APP  // 1 | 4 = 5
   );
   ```
   - `DELETE\_KEEP\_DATA (1)`：保留应用数据目录，避免影响系统数据结构；
   - `DELETE\_SYSTEM\_APP (4)`：允许对系统分区预装应用执行当前用户的卸载登记。
4. **异步提交与状态回读验证**：
   `deletePackageAsUser` 属于异步 Binder 请求，返回本身只表示请求已提交。因此脚本等待 2 秒后，通过系统包管理器状态与组件解析接口进行交叉验证：
   - `dumpsys package` 中 `User 0` 显示 `installed=false`、`stopped=true`、`notLaunched=true`；
   - `pm list packages --user 0` 中不再出现目标包；
   - `cmd package query-receivers` 查询 `SIM\_STATE\_CHANGED` 与 `BOOT\_COMPLETED` 返回 `No receivers found`；
   - `dumpsys activity services` 返回 `(nothing)`，`ps -A` 无对应进程。

### 3. 为什么可以免 Root 无损恢复？
本方案执行的是**用户级卸载（解除 User 0 的安装登记）**，而系统只读分区（例如 `/system/priv-app/...`）中的原始 APK 文件并未被物理删除（免 Root 也无法删除只读系统分区文件）。

因此，恢复时只需调用：
```text
adb -d shell pm install-existing --user 0 <包名>
```
Android 的 `PackageManagerService` 会直接根据系统分区里现存的 APK 重新为主用户 `User 0` 建立安装登记，使其立刻恢复为 `installed=true`。

### 4. 安全与边界说明
- **严格隔离作用域**：Java 源码内强制校验 `Process.myUid() == 2000`，仅允许操作白名单包名且固定针对 `User 0`，执行后在 `finally` 块中自动删除手机端 `/data/local/tmp/\\\*.dex`。
- **系统更新与刷机影响**：系统 OTA 升级或恢复出厂设置后，系统可能会重新登记部分预装包，届时重新执行一次卸载脚本即可。
- **不担保范围**：直接接口调用在实测的澎湃 OS 4 / Android 17 设备上有效，但是否在未来更严格的 Android 安全补丁中长期有效取决于后续系统策略变化。

### 5. 关于隐私与验证边界

本次曾读取手机的应用权限、权限调用记录、进程和服务状态。在红米K70E上尝试读取应用私有目录时返回 `Permission denied`，`run-as` 返回应用不可调试。两台均未读取私有数据库或抓取实际上传报文，不能据此断言已经泄露了哪些具体个人数据，也不能把卸载验证表述为已经证明整台手机完全没有数据上报。

本方案的结果是阻止当前用户继续正常运行该包，不能撤回可能已经上传的数据。两种方式执行时均请求保留应用数据，但本次未逐项读取核对内部数据内容。

本文件记录上述两台设备的实测，不对第三方审计仓库的全部结论作独立背书。系统升级或恢复出厂设置后，应重新检查用户安装状态。

### 附录：临时工具完整源码

本附录仅用于红米K70E 实测采用的接口方式，非澎湃4的标准卸载方式无需此工具。文件名必须为 `SystemHelperControl.java`。源码固定目标包和用户编号，默认只检查接口，仅在参数为 `remove-for-user` 时提交操作。

```java
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

/** 仅检查或移除主用户的 SystemHelper 安装登记，保留数据和系统原始文件。 */
public final class SystemHelperControl {
    public static void main(String[] arguments) throws Exception {
        int uid = (Integer) Class.forName("android.os.Process").getMethod("myUid").invoke(null);
        if (uid != 2000) throw new IllegalStateException("Expected ADB shell UID 2000, got " + uid);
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
        System.out.println("PACKAGE=com.mobiletools.systemhelper USER=0 KEEP_DATA=" + keepData
                + " DELETE_SYSTEM_APP=" + systemApp);
        if (arguments.length == 0 || !"remove-for-user".equals(arguments[0])) return;
        try {
            deleteMethod.invoke(packageManager, "com.mobiletools.systemhelper", -1, null, 0,
                    keepData | systemApp);
            // 接口异步执行；需在主机回读安装状态，不能把调用返回视为卸载成功。
            System.out.println("REQUEST_SENT_VERIFY_PACKAGE_STATE");
        } catch (InvocationTargetException exception) {
            exception.getCause().printStackTrace();
            System.exit(1);
        }
    }
}
```
