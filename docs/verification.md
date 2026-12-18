# 验证记录（Verification）

本页区分 **VERIFIED**（有命令与输出证据）与 **UNVERIFIED / UNSUPPORTED**。
未在真机跑过的内容不会写成已验证。

## 1. 产物校验和

| 文件 | 大小 | MD5 | SHA-256 |
|---|---:|---|---|
| `payload/lsprivilege` | 4,565,152 | `0619a19530315da6e61111df591cac28` | `e38922a854d2267d6b99bafb718ee29a3e3fa6d417d638f1204b24bfc276382d` |
| `profiles/dt1901a/profile-delta-4.14.117.bin` | 2,410 | `2cc4c398367aed4e61da49fd08f068e2` | `3af12191bc7dedacb7cd68e72afa94954db766cf753140a4e03c264ff149bd73` |
| `scripts/device/session.sh` | 2,991 | `84f15531d759d161389670a4f7c23041` | `7d3c5a3a824c657afe2fadae95acc4658b4d9f163e289a9d26598daa8a0f15c3` |

验证命令（仓库根目录）：

```sh
sha256sum -c payload/SHA256SUMS.txt
python -I profiles/dt1901a/make_profile_bin.py profiles/dt1901a/4.14.117-perf+.conf /tmp/regen.bin
md5sum /tmp/regen.bin   # 期望 2cc4c398367aed4e61da49fd08f068e2
```

状态：**VERIFIED**（与设备上 `/data/local/tmp/lspriv-delta/` 中的 `lsprivilege`、`profile.bin`、
`session.sh` 的 MD5 一致；profile 可确定性重建）。

## 2. 设备环境（只读采集，见 `evidence/device-env.txt`）

```text
model=DT1901A
fingerprint=SMARTISAN/aries/aries:10/QKQ1.191222.002/1655369074:user/dev-keys
kernel=4.14.117-perf+
android=10
sdk=29
build_id=QKQ1.191222.002 dev-keys
security_patch=2022-03-10
build_type=user
bootloader_locked=1
selinux=Enforcing
perf_harden=1
perf_event_paranoid=3
```

## 3. 已验证内容（VERIFIED）

| 项目 | 证据 / 命令 | 结果 |
|---|---|---|
| delta 漏洞链 CLI 路径 | `evidence/logs/exploit-run.log`（`run5.log`，去 ANSI）；W1 permissive → W2 cred 改写 → `child is root with full credentials!` → handoff | 通过 |
| Magisk v31.1 会话脚本 | `evidence/logs/session.log`、`evidence/logs/magisk-setup.log`：`custom magisk session start uid=0 enforce=Permissive`、`magisk -v after 1s: 31.1:MAGISK:R`、`magisk setup finished enforce=Enforcing`、`session: done enforce=Enforcing` | 通过 |
| Linux 恢复脚本（重启后） | 2026-12-18 全重启后运行 `restore-root.sh`，约 11 秒恢复；`su` 返回 `uid=0(root)`、`u:r:magisk:s0`、`Enforcing`；`perf_harden` 恢复为 1 | 通过（历史记录） |
| Windows 恢复脚本（清理前版本） | 2026-12-18 机主在 DT1901A 上实测可用（owner-reported，无留存的命令输出） | 通过（owner-reported） |
| 清理/加固后的 Windows 恢复脚本 | 见第 4 节（真机复测后更新） | 待复测 |
| 脚本静态/mock 测试 | `bash tests/test_restore.sh` → PASS=38 FAIL=0；`bash tests/test_setup.sh` → PASS=39 FAIL=0；`powershell -File tests/test_restore.ps1` → PASS=40 FAIL=0；`pwsh -File tests/test_restore.ps1` → PASS=40 FAIL=0；`powershell -File tests/test_setup.ps1` → PASS=41 FAIL=0；`pwsh -File tests/test_setup.ps1` → PASS=41 FAIL=0 | 通过（静态/mock，不等同真机） |
| 补丁可应用性 | 干净 `f9e30a9` worktree 上 `git apply --check patch/lsprivilege-dt1901a-414.patch` | 通过 |
| 身份门禁 | mock 场景 `wrong_model` / `wrong_kernel` / `wrong_fingerprint`：退出非 0，且调用日志中没有 `setprop security.perf_harden` 或 `lsprivilege` 启动 | 通过 |
| `perf_harden` 失败恢复 | mock 场景 `timeout` / `no_paranoid_change`：退出非 0 且调用日志包含 `setprop security.perf_harden 1` | 通过 |
| setup-device 版本/完整性检查 | mock 场景：`versionName=30.4`、未安装、APK 缺条目、错误型号均拒绝且不 push；成功路径 push 全部 9 个文件并 chmod | 通过 |

## 4. 清理版 Windows 恢复脚本真机复测

（待在 Task 6 完成后填写：日期、命令、输出摘要、`su/getenforce/perf_event_paranoid` 结果与日志路径。）

## 5. 未验证 / 不支持（UNVERIFIED / UNSUPPORTED）

- **无 PC 自举**：`security.perf_harden` 是 `shell_prop`（设备策略仅 `shell`/`adbd`/`vendor_init`
  可设置），普通 App 无法设置；不做支持声明。
- **App 直跑路径**：LSPrivilege App 以自身 uid 执行 exploit 未在 DT1901A 上验证；参考的
  OnePlus 7 Pro 4.14 记录显示 direct app-UID 在 `perf_event_open` 失败（SELinux /
  `perf_event_paranoid`）。
- **Android 10 的 App 构建**：`chore(app)` 提交（minSdk 29）未构建 APK、未在设备运行。
- **持久 root**：重启清除；未解锁 bootloader、未刷写任何分区。
- **其它机型/构建**：脚本强制精确 fingerprint，其他构建未测试也不支持。
- **bash 版 `setup-device.sh` 与 PowerShell `setup-device.ps1`**：仅 mock 测试；未在真机上
  运行过 clean staging（当前设备上的 `/data/local/tmp/lspriv-delta/` 是研究阶段手工部署的）。
- **PowerShell 5.1/7 下的 `restore-root.ps1` 其他分支**（错误路径、超时）仅 mock 覆盖。
