# DT1901A 4.14 临时 Root（CVE-2026-43499 / GhostLock）

面向 **SMARTISAN DT1901A（坚果 Pro 3，`delta`/`aries`）** 的临时 Root 研究记录与复现脚本：
在 Smartisan OS 8.0.4（Android 10 / SDK 29，内核 `4.14.117-perf+`，bootloader locked）上
通过 delta 移植的 CVE-2026-43499 链路获取 **会话级 root + Magisk v31.1 运行时**。
重启后 root 清除，再次运行恢复脚本即可重新获得，不刷写、不解锁、不格机。

> 仅供学习研究与自有设备使用。内核漏洞利用存在 panic/重启风险，请自行评估并备份数据。
> 只支持下面列出的精确构建；脚本会校验型号、内核与 fingerprint，不匹配直接退出。

## 当前状态

| 项目 | 结果 |
|---|---|
| delta 漏洞链（adb shell + CLI） | **VERIFIED**：W1 清 SELinux enforcing、W2 改 cred 为 uid 0，handoff 启动 Magisk 会话后回到 Enforcing |
| Magisk v31.1 运行时 | **VERIFIED**：`su` → `uid=0(root)`、`u:r:magisk:s0`、`Enforcing`；Magisk App 显示 31.1 (31100)，`magisk -v` = `31.1:MAGISK:R` |
| `restore-root.sh`（重启后恢复） | **VERIFIED**：清理版 2026-12-18 重启后真机复测通过（11 秒，rc=0） |
| `restore-root.ps1` / `.cmd` | **VERIFIED**：清理版 2026-12-18 重启后真机复测通过（12 秒）；均含身份门禁、自动选设备与 CPU 4/5 亲和等待 |
| 首次部署脚本 `setup-device.*` | 静态 + mock 测试通过；**未在真机实际执行**（设备上的载荷是研究阶段部署的） |
| 无 PC 自举 / App 直跑 / 持久 root | **UNSUPPORTED / UNVERIFIED**（见下方限制） |
| Kernel / App 路径 | LSPrivilege 的 Android App 路径与 minSdk 29 构建未在真机验证 |

## 目标环境（必须精确匹配）

```text
model:        DT1901A (SMARTISAN delta / aries)
Android:      10 / SDK 29 (Smartisan OS 8.0.4)
fingerprint:  SMARTISAN/aries/aries:10/QKQ1.191222.002/1655369074:user/dev-keys
kernel:       4.14.117-perf+
ABI:          arm64-v8a
bootloader:   locked, verified boot, SELinux Enforcing, user build
boot.img:     SHA-256 328cff8ef29c67cc4c3e2f01c3ff2387f759672578a455d322ee24c3c5ba374e (8.0.4)
```

前置条件：

1. 手机已安装 **Magisk App v31.1**（`com.topjohnwu.magisk`）；本仓库**不打包** Magisk。
2. 手机开启 USB 调试，电脑有 `adb`（Windows PowerShell 5.1+ / 7+，或 Git Bash/WSL + `unzip`）。
3. 不要把本仓库的二进制/脚本用于其它机型或其它构建。

## 快速开始

Windows（推荐，PowerShell 5.1/7）：

```bat
rem 1) 首次部署：从手机上已安装的 Magisk v31.1 APK 提取运行文件并 push 载荷
scripts\setup-device.cmd

rem 2) 每次重启后恢复临时 root（约 11 秒）
scripts\restore-root.cmd

rem 3) 验证
adb shell "/system/xbin/su -c 'id; getenforce; cat /proc/self/attr/current'"
```

bash（Git Bash / WSL）：

```sh
bash scripts/setup-device.sh
bash scripts/restore-root.sh
```

参数与环境变量（两套脚本一致）：

- `-Serial <serial>` / `SERIAL=<serial>`：指定设备；省略时仅在恰好连接 1 台设备时自动选用，否则报错。
- `-Adb <path>` / `ADB=<path>`：adb 路径；默认用 PATH 中的 `adb`。
- `-DeviceDir <dir>` / `DIR=<dir>`：设备端载荷目录，默认 `/data/local/tmp/lspriv-delta`。
- `-Manager <pkg>` / `MANAGER=<pkg>`：Magisk 包名，默认 `com.topjohnwu.magisk`。
- `-MagiskApk <path>` / `MAGISK_APK=<path>`：`setup-device` 可选，使用本地 Magisk v31.1 APK
  （否则从手机已安装的 APK pull 出来）。

`setup-device` 会：校验设备身份 → 检查 Magisk App `versionName=31.1` → 提取
`libmagisk.so`、`libbusybox.so`、`libmagiskboot.so`、`libmagiskinit.so`、`libmagiskpolicy.so`
与 3 个 `assets/*.sh` → push 到设备 `lsprivilege`、`profile.bin`、`session.sh`、`magisk/` 并 `chmod`。

`restore-root` 会：校验设备身份 → 检查载荷已部署 → 若当前已 root 则直接验证退出 →
临时 `setprop security.perf_harden 0` → 启动 `lsprivilege` 漏洞链与会话脚本 →
轮询 `session.log` 标记 → 验证 `su` uid=0 与 Enforcing → **无条件**恢复
`security.perf_harden 1`（超时/失败同样恢复）。

## 目录结构

```text
README.md                         本文件
CHANGELOG.md                      版本记录
LICENSE                           Apache-2.0
THIRD_PARTY_NOTICES.md            第三方出处与许可
docs/
  root-chain-summary.md           链路总结、delta 修改、校验和、限制
  profile-derivation.md           由 8.0.4 boot.img 推导 profile 的记录
  verification.md                 VERIFIED / UNVERIFIED 清单与证据
  lsprivilege-delta-port.md       LSPrivilege 本地提交、补丁与构建说明
profiles/dt1901a/
  4.14.117-perf+.conf             VALIDATED profile 配置
  profile-delta-4.14.117.bin      设备端 profile.bin
  build_profile.py                profile 生成脚本
  make_profile_bin.py             conf → bin 序列化脚本
payload/
  lsprivilege                     预编译 arm64 二进制（API 29）
  SHA256SUMS.txt                  校验和
scripts/
  setup-device.{cmd,ps1,sh}       首次部署
  restore-root.{cmd,ps1,sh}       每次重启后恢复
  device/session.sh               设备端 Magisk 会话脚本（改编自 OnePlus 7P 参考）
patch/
  lsprivilege-dt1901a-414.patch   相对 LSPrivilege f9e30a9 的 delta 补丁
evidence/
  device-env.txt                  只读环境快照（无序列号）
  logs/                           运行日志（已清理）
tests/
  mock_adb/                       测试用假 adb
  test_repo_hygiene.sh            全新 clone 的行尾/哈希/可重建性检查
  test_restore.{sh,ps1}           restore-root 测试
  test_setup.{sh,ps1}             setup-device 测试
```

## 运行测试

```sh
bash tests/test_repo_hygiene.sh
bash tests/test_restore.sh
bash tests/test_setup.sh
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test_restore.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test_setup.ps1
pwsh -NoProfile -File tests/test_restore.ps1
pwsh -NoProfile -File tests/test_setup.ps1
```

这些是 mock-adb 的黑盒测试，不代表在真机上运行；真机验证记录见 `docs/verification.md`。

## 限制与未验证项（务必阅读）

- **会话级 root**：完整重启即清除；不是持久 root，不解锁 bootloader，不刷写分区。
- **每次重启后需要外部主机**：当前没有无 PC 自举方案。漏洞入口需要 shell 身份
  （`security.perf_harden` 是 `shell_prop`，普通 App 无法设置）；Shizuku/本地 shell 等
  路径在 Android 10 上同样依赖电脑 adb，且未在本设备验证。
- **App 直跑路径未验证**：LSPrivilege App 自身 uid 执行 exploit 未在 DT1901A 上验证；
  App 的 API 29 兼容改动未构建 APK；只验证了 adb shell + CLI 路径。
- **仅精确构建可用**：其它型号/内核/fingerprint 一律拒绝运行。
- **研究方法说明**：`docs/profile-derivation.md` 中部分 QCOM 物理内存参数为 LIKELY
  （非 VERIFIED），但完整链路已在设备上端到端验证。
- **风险**：内核竞态/栈改写类漏洞可能触发 kernel panic 或重启；请不要在关键设备上使用，
  并在运行前自行备份。运行期间设备会短暂进入 SELinux permissive（由会话脚本恢复 Enforcing）。
- **失败概率**：复测中观察到偶发 `sigprobe` 失败（脚本非零退出并恢复 `perf_harden`，重跑即可成功）。
  重启后刚开机时大核 4/5 可能短暂不在亲和掩码内，`restore-root` 会自动等待（默认最多 60 秒）。

## 出处与许可

本仓库的代码与文档采用 [Apache License 2.0](LICENSE)（与基础仓库一致）。
`payload/lsprivilege` 与补丁基于 `Octobersama/LSPrivilege`（`feat/oneplus-414-43499` @ `f9e30a9`）；
`scripts/device/session.sh` 改编自 `Octobersama/OnePlus7P_4.14_Jailbreak` 的
`scripts/device/magisk-setup.sh`；Magisk 属于 `topjohnwu/Magisk`（GPLv3），本仓库**不重新分发**
Magisk 二进制/APK，`setup-device` 仅从用户自己安装的 Magisk v31.1 APK 中提取运行文件。
完整清单与改动说明见 `THIRD_PARTY_NOTICES.md` 与 `docs/lsprivilege-delta-port.md`。

谢谢上述公开工作与社区分享。
