# LSPrivilege delta 移植与补丁说明

## 1. 基础仓库与来源

- 基础项目：[Octobersama/LSPrivilege](https://github.com/Octobersama/LSPrivilege)
  分支 `feat/oneplus-414-43499`，提交 `f9e30a94ff807ae51558c712e797d4ed2708f0`。
  （该仓库基于 LSPrivilege 上游与 OnePlus 7 Pro / GhostLock 公开工作，Apache-2.0。）
- 2026-12-17 克隆该提交作为基础；2026-12-18 在本地分支 `feat/dt1901a-414-43499`
  上完成 DT1901A（delta，4.14.117-perf+）适配提交。
- 本仓库**没有**向任何 `Octobersama` 仓库推送提交；对上游的全部改动以
  `patch/lsprivilege-dt1901a-414.patch` 形式随本仓库分发，可对 `f9e30a9` 干净应用
  （已验证 `git apply --check`）。

## 2. 本地提交（`feat/dt1901a-414-43499`）

基于 `f9e30a9`，共 3 个提交：

| 提交 | 内容 | 设备验证状态 |
|---|---|---|
| `6b8c3be` | `fix(route): port sigreturn 4.14.117 delta geometry` — `src/core/race/threads.cpp`、`src/core/route/sigreturn/sigreturn_holder.cpp`、`src/core/route/sigreturn_stack_route.cpp`、`src/core/session/backend/cve_2026_43499_sigreturn_backend.cpp`、`src/core/support/decls.hpp`、`src/core/support/util.cpp` | **VERIFIED**：CLI/adb shell 全链路真机通过 |
| `e5ddf22` | `feat(profile): add DT1901A 4.14.117-perf+ profile` — `app/src/main/assets/kernel_profiles/index.conf`、`app/src/main/assets/kernel_profiles/4.14.117-perf+.conf`、`tools/extract_rs/examples/disasm_at.rs` | profile conf 与 `profiles/dt1901a/4.14.117-perf+.conf` 内容一致（含最终 `configfs_write_off = 2605544`）；`disasm_at.rs` 为反汇编小工具 |
| `9d67ef9` | `chore(app): allow API 29 build (unvalidated on device)` — `app/build.gradle.kts`（`minSdk = 29`，`lspriv.prebuiltJni` 开关）、`MainActivity.kt`（`WindowCompat` 兼容） | **UNVERIFIED**：仅为 Android 10 构建 App 的准备改动；未构建 APK、未在设备上运行 App 路径 |

> 说明：提交 `e5ddf22` 中的 profile 资产文件最初在 `f9e30a9` 工作区里是旧草稿
> （`configfs_write_off = 2604736`）；提交时已与真机验证过的
> `g0-profile/offsets-candidate.conf` 同步为 `2605544`（`configfs_write_bin_file`）并更新
> 为 VALIDATED 头注释。

## 3. 补丁与构建

- 补丁：`patch/lsprivilege-dt1901a-414.patch`（`git diff f9e30a9..HEAD`，461 行，
  无二进制差异）。
- 应用方式（在 `Octobersama/LSPrivilege` 的 `f9e30a9` 工作区）：

  ```sh
  git apply patch/lsprivilege-dt1901a-414.patch
  ```

- 构建原生二进制（与原参考仓库一致，需要 Android NDK）：

  ```sh
  make -C src lsprivilege    # NDK r30.1，API 29（arm64-v8a）
  # 产物：build/native/lsprivilege
  ```

- 发布二进制 `payload/lsprivilege` 由上述本地提交状态构建：
  - 大小 4,565,152 字节
  - MD5 `0619a19530315da6e61111df591cac28`
  - SHA-256 `e38922a854d2267d6b99bafb718ee29a3e3fa6d417d638f1204b24bfc276382d`
  - **未声称逐字节可复现构建**；来源由提交状态 + 补丁 + 校验和共同佐证。

## 4. 核心改动摘要

1. `sigreturn_holder.cpp`：
   - `sigprobe_base_impl`：`sample.regs[31] + 0x10`（delta vregs 位于 `sp+0x10`，frame 0x280）；
   - holder perf 窗口：`get_fd_set` 0xc8、`core_sys_select` `sp+0x50`、`do_select` `sp+0x3f0`（frame 0x3a0 + 0x50）。
2. `sigreturn_stack_route.cpp`：
   - `configfs_write_off` 使用 `configfs_write_bin_file`（`0x27c1e8`）；
   - 4.14.117 的 `configfs_write_bin_file` 在加锁前解引用 `dentry->d_fsdata`；
     `/dev/ashmem` dentry 该字段为 NULL。利用 fake-fops `configfs_read_file` 读原语遍历
     `init_task.tasks` → `task->files`（0x7d0）→ `files->fdt`（0x20）→ `fdt->fd`（+8）→
     `struct file` → `f_path.dentry`（file+0x18），再用一次 PI/rb_erase arm 把
     `holder_table` 写入 `dentry->d_fsdata`（dentry+0x78）；此后即可经 `simple_write_to_buffer`
     任意写。
3. `cve_2026_43499_sigreturn_backend.cpp`：
   - W1 使用 `leaf=0`（`preserve_child=!leaf`），即对 `selinux_enforcing` 的 1 字节零写，
     保留相邻 `ss_initialized`。
4. `threads.cpp` + `util.cpp` + `decls.hpp`：
   - `sched_setattr_tid` 增加 policy 参数；消费者线程按 arm 奇偶交替 `SCHED_BATCH(3)` /
     `SCHED_NORMAL(0)`，nice=19，使 4.14.117 `__sched_setscheduler` 不因 policy+nice 不变
     提前返回，确保每次都能到达 `rt_mutex_adjust_pi`。
5. `app/.../4.14.117-perf+.conf`：新增 DT1901A profile（`release = "4.14.117-perf+"`）。

## 5. 许可与致谢

- 以上改动基于 Apache-2.0 的 `Octobersama/LSPrivilege`；本仓库以 Apache-2.0 发布，
  保留原许可与版权声明。完整出处清单见根目录 `THIRD_PARTY_NOTICES.md`。
- 感谢 LSPrivilege 上游贡献者以及 OnePlus 7 Pro 4.14 移植工作的公开记录。
