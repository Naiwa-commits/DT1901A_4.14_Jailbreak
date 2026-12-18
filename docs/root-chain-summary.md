# DT1901A 4.14 临时 Root 链路总结

本文记录 SMARTISAN DT1901A（坚果 Pro 3，`delta`/`aries`）在 Smartisan OS 8.0.4 上通过
CVE-2026-43499（GhostLock）获得**会话级临时 root + Magisk v31.1 运行时**的方法。
漏洞链、Magisk 会话与清理后的 `restore-root.{sh,ps1,cmd}` 恢复脚本均已在真机验证；首次部署脚本 `setup-device.*` 与部分错误分支仅做静态/mock 测试（详见 `docs/verification.md`）。重启后 root 清除，可用 `scripts/restore-root.*` 重新获得。

## 1. 目标设备与构建

| 项目 | 值 | 证据 |
|---|---|---|
| 型号 | DT1901A（SMARTISAN，`delta`/`aries`） | `getprop ro.product.model` |
| 系统 | Smartisan OS 8.0.4-202206161624-user-dlt，Android 10 / SDK 29 | `getprop` |
| 构建标识 | `SMARTISAN/aries/aries:10/QKQ1.191222.002/1655369074:user/dev-keys` | `getprop ro.build.fingerprint` |
| 内核 | Linux `4.14.117-perf+`（2022-06-16 构建） | `uname -r` |
| ABI | arm64-v8a | `getprop ro.product.cpu.abi` |
| 安全状态 | bootloader locked，verified boot，SELinux Enforcing，user build | `getprop ro.boot.flash.locked` / `getenforce` |
| 8.0.4 `boot.img` SHA-256 | `328cff8ef29c67cc4c3e2f01c3ff2387f759672578a455d322ee24c3c5ba374e` | 固件包校验 |

脚本会强制校验 **型号 + 内核版本 + fingerprint** 三项完全匹配；任一不符立即退出，
不会执行 `setprop` 或漏洞利用。

## 2. 结果

- `su -c 'id; getenforce; cat /proc/self/attr/current'` 返回：
  `uid=0(root)`、`Enforcing`、`u:r:magisk:s0`。
- Magisk App（`com.topjohnwu.magisk`）v31.1 (31100) 显示已安装、Ramdisk 支持、
  Superuser 里有 Shell 授权记录；`magiskd` 运行；`magisk -v` 输出 `31.1:MAGISK:R`。
- **仅会话级**：完整重启后 `magiskd`、`/debug_ramdisk` 的 tmpfs、`/system/xbin/su`
  魔法链接和 live SELinux policy 都消失；重新运行恢复脚本约 11 秒恢复。
- 除运行期 `/data/local/tmp/lspriv-delta/` 下的文件、`/data/magisk` 与 `/debug_ramdisk`
  tmpfs 外，不修改任何持久分区；不刷写、不解锁、不格机。

## 3. 漏洞利用链路（CVE-2026-43499）

1. **解锁 perf 采样**：DT1901A 上 `perf_event_paranoid=3`。通过 adb shell 执行
   `setprop security.perf_harden 0` 后内核将其降为 `1`（该属性是 `shell_prop`，
   只有 `shell`/`adbd`/`vendor_init` 能设置，普通 App 无权限）。
2. **sigreturn 栈覆盖**：delta 移植后的 LSPrivilege（`lsprivilege`）结合
   `profile-delta-4.14.117.bin` 走 `sigreturn_stack` 路由：
   - 用 `sys_rt_sigreturn` 的 fpsimd vregs 覆盖内核栈上的 fake lock / waiter；
   - 用 `select` 阻塞线程的 holder perf 窗口定位栈上 fd_set 表（fake fops）；
   - 通过 PI-futex 代理锁回滚与 `rb_erase` 产生任意写；
   - 通过 `configfs` 读/写原语访问内核内存（4.14.117 上使用
     `configfs_write_bin_file`（`0x27c1e8`），并先把 holder 表写入 `/dev/ashmem`
     dentry 的 `d_fsdata` 以满足其解引用；`configfs_read_file` 用于任意读）。
3. **W1：SELinux permissive**（1 字节写）：把 `selinux_enforcing` 清 0
   （`leaf=0`，只写 1 字节，保留相邻 `ss_initialized`）。
4. **W2：cred 改写**：把 root 子进程的 `cred` 改为 `uid=0` 并填满 capabilities
   （`child is root with full credentials!`）。
5. **handoff**：root 子进程运行会话脚本（`scripts/device/session.sh`，部署为
   `/data/local/tmp/lspriv-delta/session.sh`）：
   - 在临时 permissive 窗口里挂 tmpfs 到 `/debug_ramdisk`，准备 `/data/magisk` 运行文件；
   - 加载 `magiskpolicy --live --magisk`，启动 `/debug_ramdisk/magisk --daemon`；
   - 执行 `--post-fs-data`，准备 `preinit` 块设备节点，写入 `root_access=3` 和
     shell（uid 2000）/ Magisk App UID 的允许策略；
   - `setenforce 1` 回到 Enforcing，写入 `session.log` 标记
     `session: done enforce=Enforcing`。
6. **恢复脚本**轮询 `session.log` 标记，验证 `su` uid 0 + Enforcing，随后把
   `security.perf_harden` 恢复为 `1`（无论成功失败都会恢复）。

## 4. Delta 移植的 5 处改动

详见 `docs/lsprivilege-delta-port.md` 与 `patch/lsprivilege-dt1901a-414.patch`：

1. `sigprobe_base_impl`：`sample.regs[31] + 0x10`（delta `sys_rt_sigreturn` 的 vregs
   复制位置是 `sp+0x10`，frame 0x280；OnePlus 参考为 `+0x40`）。
2. holder perf 窗口按 delta 函数尺寸修正：`get_fd_set` 0xc8、`core_sys_select` `sp+0x50`、
   `do_select` `sp+0x3f0`（frame 0x3a0 + 0x50）。
3. `configfs_write_off` 使用 `configfs_write_bin_file`（`0x27c1e8`），并用
   `dentry->d_fsdata` 写原语补上 4.14.117 所需字段；`configfs_read_file` 读原语遍历
   `init_task.tasks` 找到目标 file。
4. W1 使用 1 字节零写（`leaf=0`，保留 `ss_initialized`）。
5. 消费者线程交替 `SCHED_BATCH(3)` / `SCHED_NORMAL(0)`（nice=19），确保 4.14.117
   `__sched_setscheduler` 不会因 policy+nice 未变而提前返回，从而每次 PI arm 都能走到
   `rt_mutex_adjust_pi`。

## 5. 产物与校验和

| 文件 | 大小 | MD5 | SHA-256 |
|---|---:|---|---|
| `payload/lsprivilege` | 4,565,152 | `0619a19530315da6e61111df591cac28` | `e38922a854d2267d6b99bafb718ee29a3e3fa6d417d638f1204b24bfc276382d` |
| `profiles/dt1901a/profile-delta-4.14.117.bin` | 2,410 | `2cc4c398367aed4e61da49fd08f068e2` | `3af12191bc7dedacb7cd68e72afa94954db766cf753140a4e03c264ff149bd73` |
| `scripts/device/session.sh` | 2,991 | `84f15531d759d161389670a4f7c23041` | `7d3c5a3a824c657afe2fadae95acc4658b4d9f163e289a9d26598daa8a0f15c3` |

`payload/SHA256SUMS.txt` 可从仓库根目录用 `sha256sum -c payload/SHA256SUMS.txt` 校验。
`profile-delta-4.14.117.bin` 由 `profiles/dt1901a/make_profile_bin.py` 从
`4.14.117-perf+.conf` 确定性序列化得到（重新生成 MD5 相同）。

## 6. 使用方式

- 首次部署：`scripts\setup-device.cmd`（Windows）或 `bash scripts/setup-device.sh`（bash）。
- 每次重启后恢复：`scripts\restore-root.cmd` / `bash scripts/restore-root.sh`。
- 详细步骤与依赖见 `README.md`；测试和证据见 `docs/verification.md`。

## 7. 限制与未验证项

- **不能在无外部设备时自举**：漏洞入口需要 shell 身份（`security.perf_harden` 是
  `shell_prop`，普通 App 无法设置）；当前方案每次重启后需要电脑通过 USB adb 运行恢复脚本。
- **仅支持上述精确构建**；其它机型、内核或构建指纹都不保证可用，脚本会直接拒绝运行。
- **App 直跑路径未验证**：LSPrivilege 的 Android App 路径（及 SDK 29 APK 构建）没有在
  DT1901A 上验证；本仓库只验证 adb shell + CLI 路径。参考的 OnePlus 7 Pro 4.14 资料显示
  App 自身 UID 直跑会在 `perf_event_open` 被拒绝（SELinux/perf_event_paranoid）。
- **不是持久 root**：重启即失效，未解锁 bootloader，不刷写 boot/system。
- **内核漏洞风险**：竞态/栈改写类利用可能导致内核 panic 或重启；不要在有重要未备份数据
  的设备上运行；只在你拥有的设备上使用。
- 需要 Android 10（SDK 29）与 arm64；Windows 需要 PowerShell 5.1+ 或 7+；bash 侧
  `setup-device.sh` 需要 `unzip` 与 `adb`。
