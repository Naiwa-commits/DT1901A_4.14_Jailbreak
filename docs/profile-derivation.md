# DT1901A（delta）4.14 profile 推导记录

> **状态说明（2026-12-18）**：本文是 2026-12-17 的静态推导记录，当时 profile 尚未在设备上验证。
> 后续 delta 移植与真机验证完成了本文第 3 节列出的障碍，最终随仓库发布的 `4.14.117-perf+.conf`
> 做了如下修正并在 DT1901A 真机上端到端验证通过（详见 `docs/verification.md`）：
> - `configfs_write_off` 由 `configfs_write_file`（`0x27bec0`）改为 `configfs_write_bin_file`（`0x27c1e8` = 2605544）；
> - 第 3 节第 1/2/3 条由 `patch/lsprivilege-dt1901a-414.patch` 的 delta 路由移植解决
>   （sigprobe `+0x10`、holder perf 窗口、W1 1 字节写 `leaf=0`）。
> 其余推导内容保留为当时的研究记录原文，相关内部路径已改为仓库内相对说明。

本仓库保留的推导产物：

- `profiles/dt1901a/4.14.117-perf+.conf` — LSPrivilege profile（`route.sigreturn_stack`）
- `profiles/dt1901a/profile-delta-4.14.117.bin` — 由上述 conf 序列化得到的设备端 profile（PRIV1 v2）
- `profiles/dt1901a/build_profile.py` — profile 生成脚本（符号偏移来自恢复的内嵌 kallsyms）
- `profiles/dt1901a/make_profile_bin.py` — conf → `profile.bin` 序列化脚本（结果与设备验证版本 MD5 一致）

推导过程使用的 `kallsyms-8.0.4.txt`（约 4.9 MB）与完整 `disasm_*.txt` 证据未随仓库分发
（可由验证过的 8.0.4 `boot.img` 重现）；`boot.img` 本身与固件不再分发。

## 1. Tooling

- Source: `github.com/Octobersama/LSPrivilege`, branch `feat/oneplus-414-43499`, commit
  `f9e30a94ff807ae51558c712e797d4ed2708f0`（第三方参考仓库）。
- Extractor 使用 Rust 1.97.1 与上游 `lsprivilege-extract` 构建（2026-12-17）。
- Extractor analysis with the recovered kallsyms:

```text
release                 4.14.117-perf+
kernel_major            4.14
kernel_family           unverified (no family layout will be emitted)
primitive               remove_waiter@0xab4f8 unpatched
path multicast_waiter   available
path select_stack       available
path tcp_zerocopy       missing
suggested route         none (low)
```

`primitive remove_waiter@0xab4f8 unpatched` is the positive check (the extractor did **not**
exit with code 6 / "already fixed").

Extractor limitations hit on this kernel:

- `boot.img` header v2 is rejected ("unsupported boot header version 2"); the raw unpacked
  kernel Image is accepted.
- In-image kallsyms finder returned 0 tables / 0 name blocks: its `parse_token_table_at`
  expects `kallsyms_token_index` immediately after the token table (8-byte aligned), but on
  this build the table spans `0x1568500..0x1568861` and the index sits at `0x1568900` after
  padding; its `decode_names` also requires an `_end` anchor symbol, which this kallsyms
  table does not contain (`_text` and `load_module` are present). Recovered with
  `extract_embedded_kallsyms.py`:
  offsets `0x1380600`, num_syms `114646` at `0x13f0700`, names `0x13f0800`, markers `0x1567700`,
  token_table `0x1568500`, token_index `0x1568900`; base `0xffffff8008080000`.
  Anchors verified: `_text=0xffffff8008080000`, `remove_waiter=0xffffff800812b4f8`,
  `init_task=0xffffff8009c1c3c0`, `init_cred=0xffffff8009c2c840`, `selinux_enforcing=0xffffff800a490000`.
- `--format conf` refuses 4.14: `error: --format conf needs a 5.x/6.x release, got 4.14.117-perf+`.
- `--format json` fails on missing `off_selinux_blob_sizes`, `off_selinux_enforcing` (the fork's
  5.x/6.x geometry path; 4.14 sigreturn profiles are not emitted by the extractor).

因此最终 profile 使用 `profiles/dt1901a/build_profile.py` 从恢复的 kallsyms 与下文推导出的
几何参数组装而成。

## 2. Derived profile values

All offsets are relative to `_text` (image base `0xffffff8008080000`). Bytes from
`boot_unpacked/kernel` (also verified via the payload partition hashes).

### 2.1 Kernel identity / constants

| Field | Value | Evidence |
|---|---|---|
| `release` | `4.14.117-perf+` | `adb shell uname -r`; kernel banner |
| `image_text_base` | `0xffffff8008080000` (`-549621071872`) | `_text` link address; constant also present in image at offset `0x1380480` |
| `kernel_phys_offset` | `0x80000000` | QCOM 39-bit arm64 DRAM base; `/proc/iomem` denied on device → LIKELY |
| `kernel_phys_load` | `0x88080000` | `0x80000000 + (0xffffff8008080000 - 0xffffff8000000000)` = OnePlus profile formula; xbl_config FDT had no NOMAP map → LIKELY |
| `kaslr_align` | `0x200000` | arm64 4K-page KASLR alignment (matches 4.14 reference) |
| `kernel_major` | `4` | release |

### 2.2 Image symbols (`kallsyms-8.0.4.txt`)

| Field | Hex | Decimal | Symbol |
|---|---:|---:|---|
| `offset.init_task` | `0x1b9c3c0` | 28951488 | `init_task` |
| `offset.init_cred` | `0x1bac840` | 29018176 | `init_cred` |
| `offset.empty_zero_page` | `0x1da7000` | 31092736 | `empty_zero_page` |
| `offset.root_task_group` | `0x1dadc00` | 31120384 | `root_task_group` |
| `offset.selinux_enforcing` | `0x2410000` | 37814272 | `selinux_enforcing` (old-style 4.14 global int; no `selinux_state` symbol exists) |
| `offset.slide_nfulnl_logger` | `0x1b920e8` | 28909800 | `nfulnl_logger` |
| `offset.slide_loggers_0_1` | `0x1b92008` | 28909576 | `loggers` |
| `offset.slide_boot_id` | `0x1e4a838` | 31762488 | `sysctl_bootid` |
| `offset.selinux_blob_sizes` | 0 | — | not present on this 4.14 build (reference profile also uses 0) |
| `offset.security_hook_heads` | 0 | — | symbol exists (`0x17a0120`) but not used by the sigreturn route; kept 0 like the 4.14 reference |

Route symbol fields:

| Field | Hex | Decimal | Symbol |
|---|---:|---:|---|
| `holder_get_fd_set_off` | `0x1fd890` | 2087056 | `get_fd_set` |
| `holder_core_select_off` | `0x1fd688` | 2086536 | `core_sys_select` |
| `holder_do_select_off` | `0x1fd980` | 2087296 | `do_select` |
| `ashmem_misc_fops` | `0x1d10158` | 30474584 | `ashmem_misc + 0x10` (`miscdevice.fops` slot; relocation at `ashmem_misc+0x10` → `ashmem_fops`) |
| `ashmem_fops` | `0x128c5f8` | 19449336 | `ashmem_fops` (relocation table entries confirm slots 1/4/9/10/11/12/14 = ashmem_llseek/read_iter/ioctl/compat_ioctl/mmap/open/release) |
| `configfs_read_off` | `0x27bdd0` | 2604496 | `configfs_read_file` |
| `configfs_write_off` | `0x27c1e8` | 2605544 | `configfs_write_bin_file`（2026-12-18 修正；初稿曾误用 `configfs_write_file` `0x27bec0`） |
| `ashmem_ioctl_off` | `0xc401a0` | 12845472 | `ashmem_ioctl` |
| `ashmem_compat_ioctl_off` | `0xc409a0` | 12847520 | `compat_ashmem_ioctl` |
| `ashmem_mmap_off` | `0xc409f0` | 12847600 | `ashmem_mmap` |
| `ashmem_open_off` | `0xc40b18` | 12847896 | `ashmem_open` |
| `ashmem_release_off` | `0xc40b90` | 12848016 | `ashmem_release` |
| `noop_llseek_off` | `0x1e3058` | 1978456 | `noop_llseek` |
| `futex_wake_off` | `0xe4480` | 935040 | `futex_wake` |
| `futex_wake_size` | `0x2a0` | 672 | next symbol (`exit_robust_list` `0xe4720`) − `futex_wake`; function `ret` at `0xe4708` |

### 2.3 Stack geometry (`route.sigreturn_stack`)

| Field | Value | Evidence |
|---|---:|---|
| `waiter_off` | `0xd8` (216) | `sys_futex` frame `0x70` → `do_futex` frame `0x200` (`stp x28,x27,[sp,#-0x60]!` + `sub sp,#0x1a0`); `rt_mutex_init_waiter(&rt_waiter)` called with `rt_waiter = do_futex sp + 0xd8` (`disasm_do_futex.txt` `0xe563c`) ⇒ waiter at `E-0x198`. `sys_rt_sigreturn` frame `0x280` (`stp x28,x23,[sp,#-0x40]!` + `sub sp,#0x240`); fpsimd vregs copied to `sp+0x10` with size `0x200` (`disasm_sys_rt_sigreturn.txt` `0xa878`) ⇒ vregs at `E-0x270`. `waiter_off = (-0x198) - (-0x270) = 0xd8` |
| `probe_low` | `0xa278` (41592) | first instruction after `sys_rt_sigreturn` prologue (`sub sp,sp,#0x240` at `0xa274`; body starts `0xa278`) |
| `probe_high` | `0xa950` (43344) | next symbol `do_notify_resume`; function last instruction `0xa948`/`0xa94c` |
| `cred_uid_off` | `4` | `init_cred` dump: usage@0, uid@4; `sys_getuid` disassembly loads `[cred,#4]` |
| `cred_securebits_off` | `36` (`0x24`) | `struct cred` layout; `init_cred` caps start at `0x28` |
| `cred_caps_off` | `40` (`0x28`) | `init_cred` dump: permitted/effective/bset full at `0x30/0x38/0x40`, inheritable `0x28` empty |
| `caps_slots` | `3` | W2 fills offsets caps_off+8, +16, +24 = permitted/effective/bset; matches `init_cred` |

### 2.4 `task_struct` offsets (verified by disassembly + init_task relocations)

Relocation table discovered at file offset `0x19128d8` (105,366 `R_AARCH64_RELATIVE` entries, parsed
from the 8.0.4 kernel image) gives the pointer fields of `init_task`; `init_cred` pointers at
`+0x7a0`/`+0x7a8`, `root_task_group` at `+0x380`.

| Field | Hex | Evidence |
|---|---:|---|
| `prio` | `0xa0` | `task_blocks_on_rt_mutex`: `ldr w9,[x20,#0xa0]` → waiter prio; init_task 120 |
| `normal_prio` | `0xa8` | init_task int 120 at `0xa8` (prio/static_prio/normal_prio at `0xa0/0xa4/0xa8`) |
| `sched_task_group` | `0x380` | init_task relocation `+0x380` → `root_task_group` |
| `pi_lock` | `0x864` | `remove_waiter` (`add x21,current,#0x864`); `task_blocks_on_rt_mutex` (`add x24,x2,#0x864`) |
| `pi_waiters` | `0x870` | `remove_waiter` rb-tree root at `task+0x870`, rb_leftmost at `0x878` |
| `pi_top_task` | `0x880` | `rt_mutex_setprio` loads/stores `[x20,#0x880]` |
| `pi_blocked_on` | `0x888` | `remove_waiter` zeroes `[current,#0x888]`; `task_blocks_on_rt_mutex` stores waiter at `[x20,#0x888]` |
| `pid` | `0x5f8` | `sched_show_task` `ldr w2,[x19,#0x5f8]`; `copy_process` stores `p->pid` |
| `tgid` | `0x5fc` | `copy_process` stores `p->tgid` at `[x19,#0x5fc]` |
| `atomic_flags` | `0x5c0` | `sys_prctl` PR_SET/GET_NO_NEW_PRIVS bitops on `current+0x5c0` |
| `real_cred` | `0x7a0` | init_task relocation `+0x7a0` → `init_cred` |
| `cred` | `0x7a8` | init_task relocation `+0x7a8` → `init_cred`; `sys_getuid` loads `[current,#0x7a8]` |
| `comm` | `0x7b0` | `sched_show_task`/`__set_task_comm` 16-byte copy to `task+0x7b0` |
| `tasks` | `0x4f8` | `show_state_filter` walks `init_task+0x4f8` and `x - 0x4f8` |
| `seccomp` | `0x848` | `__secure_computing` `ldr w9,[current,#0x848]` (mode) |

### 2.5 `cred` and `kernelsnitch`

| Field | Value | Evidence |
|---|---:|---|
| `cred.copy_size` | 168 (`0xa8`) | `cred_init`: `kmem_cache_create("cred_jar", size=0xa8, ...)` |
| `cred.usage_offset` / `usage_value` | `0` / `1` | `init_cred[0] == 4`; usage is the first `atomic_t` (reference profile's `4` is not applicable to this layout) |
| `cred.caps_offset` / `caps_count` / `caps_value` | `40` / `5` / `-1` | `init_cred` cap fields at `0x28..0x4f`; 5 × 8-byte cap sets |
| `cred.ref_count` | 0 | no reference repairs needed (matches 4.14 reference) |
| `kernelsnitch.mm_struct_sz` | 880 (`0x370`) | `fork_init` `kmem_cache_create("mm_struct", size=0x370, ...)` at `0x1839670` |
| `kernelsnitch.collisions` | 6 | tuning carried from 4.14 reference (advisory; not image-derived) |

## 3. Known portability blockers in the LSPrivilege 4.14 route code

These are **code-level** OnePlus-4.14.190 constants, not profile fields. They must be addressed
before any on-device attempt; the candidate profile alone is not sufficient.

1. **`sigprobe_base_impl` hard-codes `sample.regs[31] + 0x40`**
   (`src/core/route/sigreturn/sigreturn_holder.cpp`, around line 365). OnePlus's
   `sys_rt_sigreturn` stores the fpsimd vregs at `sp + 0x40` (frame `0x2d0`). Delta's frame is
   `0x280` and the copy destination is `sp + 0x10` (`disasm_sys_rt_sigreturn.txt` `0xa878`).
   With the unmodified code the returned base is `vregs + 0x30`, so the overlay's fake pointers
   land at wrong kernel addresses. Needs a parameterized vregs offset (or a delta-specific
   patch: `+ 0x10`).
2. **`holder_perf_leak` hard-codes per-function IP window lengths**
   (`sigreturn_holder.cpp`): `get_fd_set` `[gf, gf+0xe0)`, `core_sys_select`
   `[cs+0x20, cs+0x208)`, `do_select` `[ds+0x30, ds+0x6f8)`. Delta function sizes:
   `get_fd_set` `0xc8` (`0x1fd890..0x1fd958`), `do_select` `0x678`
   (`0x1fd980..0x1fdff8`), so both windows spill into the following functions
   (`zero_fd_set`, `set_fd_set`/`sys_select`) and can misclassify samples.
   The positive checks hold on delta: `core_sys_select` allocates `stack_fds` at `sp+0x50`
   and shares `&fds` at `sp+0x20`; `do_select` keeps `x19 = &fds` so `x19+0x30 == stack_fds`;
   `get_fd_set` keeps the destination fd_set in `x19`. Recalibrate the window lengths in code.
3. **W1 writes 8 zero bytes at `selinux_enforcing`** (`apply_request` Zero mode,
   `preserve_child=false`). Delta uses the old 4.14 `int selinux_enforcing` global at
   `0x2410000`; the next symbol `ss_initialized` is at `0x2410004` (both inside
   `__bss_rtic_start..end`). The 8-byte zero write also clears `ss_initialized`. OnePlus's
   `selinux_state.enforcing` field was byte-packed differently; verify whether clearing
   `ss_initialized` is acceptable on this 4.14 SELinux build or needs a 1-byte write/port change.
4. **KernelSnitch tuning**: `mm_struct_sz` is derived (880), `collisions = 6` is carried from
   the 4.14 reference and may need tuning.
5. **`kernel_phys_load` / `kernel_phys_offset`** are derived from the standard 39-bit QCOM
   layout (`0x88080000` / `0x80000000`); `/proc/iomem` is denied and `xbl_config.img` FDT
   had no unique NOMAP/Kernel memory map, so these are LIKELY, not VERIFIED.
6. **Probe window** `[0xa278, 0xa950)` also includes the `sys_rt_sigreturn` epilogue where SP
   has been restored (`0xa30c` `add sp,sp,#0x240`), as well as the stack-check failure stub;
   samples in those few instructions would yield a wrong base (same class of risk as the
   reference profile's wider window).

## 4. Verdict

- The image's `remove_waiter` is **unpatched** (CVE-2026-43499 primitive present); the exact
  8.0.4 boot image has been verified against the running device.
- A complete 23-field `sigreturn_stack` candidate profile plus `task_struct`/`cred`/`offset`
  geometry was derived statically from the 8.0.4 image (all symbol offsets from the recovered
  embedded kallsyms; struct/stack offsets from disassembly and relocation data).
- 推导阶段（2026-12-17）结论：candidate 不能直接运行，第 3 节第 1–3 条需要 LSPrivilege 4.14
  路由代码的 delta 移植（并对 W1 写做决策）。
- **最终结果（2026-12-18）**：上述移植已完成并真机验证：W1 改为 1 字节写（`leaf=0`），保留相邻
  `ss_initialized`；`configfs_write_off` 修正为 `configfs_write_bin_file` 并通过
  `dentry->d_fsdata` 写原语完成任意写；会话 root 与 Magisk v31.1 运行时验证通过。
