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
| bash 恢复脚本（清理版，重启后） | 2026-12-18 全重启后运行 `scripts/restore-root.sh`（第 4 节，`evidence/logs/restore-bash-run.log`）：11 秒恢复，rc=0；`su` 返回 `uid=0(root)`、`u:r:magisk:s0`、`Enforcing`；`perf_harden=1`。清理前版本更早亦在重启后 11 秒恢复 | 通过（rc=0，11s） |
| Windows 恢复脚本（清理前版本） | 2026-12-18 机主在 DT1901A 上实测可用（owner-reported，无留存的命令输出） | 通过（owner-reported） |
| 清理/加固后的 Windows 恢复脚本 | 2026-12-18 重启后真机复测（第 4 节，`evidence/logs/restore-windows-run.log`） | 通过（rc=0，12s） |
| 脚本静态/mock/克隆测试 | `bash tests/test_repo_hygiene.sh` → PASS=9 FAIL=0；`bash tests/test_restore.sh` → PASS=47 FAIL=0；`bash tests/test_setup.sh` → PASS=42 FAIL=0；`powershell -File tests/test_restore.ps1` → PASS=49 FAIL=0；`pwsh -File tests/test_restore.ps1` → PASS=49 FAIL=0；`powershell -File tests/test_setup.ps1` → PASS=43 FAIL=0；`pwsh -File tests/test_setup.ps1` → PASS=43 FAIL=0 | 通过（静态/mock/克隆，不等同真机） |
| 补丁可应用性 | 干净 `f9e30a9` worktree 上 `git apply --check patch/lsprivilege-dt1901a-414.patch` | 通过 |
| 身份门禁 | mock 场景 `wrong_model` / `wrong_kernel` / `wrong_fingerprint`：退出非 0，且调用日志中没有 `setprop security.perf_harden` 或 `lsprivilege` 启动 | 通过 |
| 启动后 CPU 4/5 亲和掩码等待 | mock 场景 `cpus_late`（先 0x6f 后 0xff → 等待后成功）与 `cpus_missing`（超时拒绝且不 `setprop`） | 通过 |
| `perf_harden` 失败恢复 | mock 场景 `timeout` / `no_paranoid_change`：退出非 0 且调用日志包含 `setprop security.perf_harden 1` | 通过 |
| setup-device 版本/完整性检查 | mock 场景：`versionName=30.4`、未安装、APK 缺条目、错误型号均拒绝且不 push；成功路径 push 3 个载荷文件 + 9 个 Magisk 阶段文件（共 12 次 push）并 chmod；本地 SHA-256 校验 | 通过 |

## 4. 清理版恢复脚本真机复测（Option A，2026-12-18）

### 4.1 bash：`scripts/restore-root.sh`

- 命令（仓库根目录，Git Bash）：`ADB=<path-to-adb.exe> bash scripts/restore-root.sh`
  （未传 `SERIAL`，自动选择唯一设备）。
- 前置：`adb reboot`，`sys.boot_completed=1` 后立即运行。
- 结果：rc=0；`session markers seen after 11s`；输出（序列号替换为 `<serial>`）见
  `evidence/logs/restore-bash-run.log`；运行后只读验证见
  `evidence/logs/post-restore-bash-verify.txt`（`perf_harden=1`、`paranoid=3`、`Enforcing`、
  `uid=0(root)`、`u:r:magisk:s0`、`31.1:MAGISK:R`、`magiskd`）。

### 4.2 Windows：`scripts/restore-root.cmd` / `.ps1`

- 命令（仓库根目录，Git Bash）：`NOPAUSE=1 ./scripts/restore-root.cmd -Adb <path-to-adb.exe>`
  （未传 `-Serial`，由脚本自动选择唯一设备）。
- 前置：`adb reboot`，在 `sys.boot_completed=1` 后立即运行（模拟机主重启后最早就手的情形）。
- 结果：rc=0，`[restore-root] OK`；`session markers seen after 12s`；完整输出（序列号已替换为
  `<serial>`）见 `evidence/logs/restore-windows-run.log`。
- 运行后只读验证（`evidence/logs/post-restore-verify.txt`）：
  `perf_harden=1`、`perf_event_paranoid=3`、`getenforce=Enforcing`、
  `su` → `uid=0(root)` / `Enforcing` / `u:r:magisk:s0`、`magisk -v` → `31.1:MAGISK:R`、`magiskd` 存在。
- 复测中观察到的两点（已处理并记录，非隐藏）：
  1. 重启后约 3 秒立即运行的一次，`taskset -p $$` 亲和掩码短暂为 `0x6f`（缺 CPU 4），
     `lsprivilege` 报 `profile cores 4/5 not in allowed cpuset` 并退出；脚本按设计恢复
     `security.perf_harden=1`。之后在 `restore-root` 中加入等待：轮询 `taskset -p $$`
     直到亲和掩码同时包含 CPU 4/5（默认最多 60s，`CPU_WAIT_SECONDS` / `-CpuWaitSeconds`）；
     mock 场景 `cpus_late` / `cpus_missing` 覆盖；修正后冷启动复测（Windows 12s、bash 11s）各一次通过。
  2. 一次运行出现 `sigreturn stack-base probe failed`（sigprobe base=0），随后重跑成功；
     该竞态利用存在一定失败概率，脚本会非零退出并恢复 `perf_harden`，重试即可。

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
- **PowerShell 5.1/7 下的 `restore-root.ps1` 错误分支**（超时、身份不符、缺 CPU 等）仅 mock 覆盖；
  `setup-device.ps1` / `setup-device.sh` 未真机执行。
- **漏洞利用成功率**：观察到偶发 `sigprobe` 失败（见第 4 节），未做统计；失败后可重试。
