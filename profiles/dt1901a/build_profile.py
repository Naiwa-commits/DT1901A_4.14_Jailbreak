"""Build the LSPrivilege 4.14 profile for DT1901A (delta) from the
verified 8.0.4 kernel image.

Usage: python -I build_profile.py <kallsyms.txt> <out.conf>

Symbol offsets are computed from the recovered embedded kallsyms table.
Non-symbol geometry (struct offsets, stack geometry) was derived by
disassembling the same kernel image; see profile-derivation.md for the
evidence and for the known route-code incompatibilities.
"""
import sys

TEXT_BASE = 0xFFFFFF8008080000


def load_symbols(path):
    syms = {}
    for line in open(path, "r", encoding="ascii"):
        addr, typ, name = line.split(None, 2)
        syms.setdefault(name.strip(), []).append((int(addr, 16) - TEXT_BASE, typ))
    return syms


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    syms = load_symbols(sys.argv[1])
    out_path = sys.argv[2]

    def off(name, expected_type=None):
        vals = syms.get(name, [])
        if len(vals) != 1:
            raise SystemExit(f"symbol {name!r} not unique/found: {vals}")
        o, t = vals[0]
        if expected_type and t not in expected_type:
            raise SystemExit(f"symbol {name!r} has type {t}, expected {expected_type}")
        return o

    # Image-relative symbol offsets (verified against the 8.0.4 kallsyms table).
    s = {
        "sys_rt_sigreturn": off("sys_rt_sigreturn"),
        "futex_wake": off("futex_wake"),
        "exit_robust_list": off("exit_robust_list"),
        "core_sys_select": off("core_sys_select"),
        "get_fd_set": off("get_fd_set"),
        "do_select": off("do_select"),
        "configfs_read_file": off("configfs_read_file"),
        # Route pwrite() primitive needs the binary write handler (bin_buffer@0x48/bin_buffer_size@0x50).
        "configfs_write_bin_file": off("configfs_write_bin_file"),
        "ashmem_ioctl": off("ashmem_ioctl"),
        "compat_ashmem_ioctl": off("compat_ashmem_ioctl"),
        "ashmem_mmap": off("ashmem_mmap"),
        "ashmem_open": off("ashmem_open"),
        "ashmem_release": off("ashmem_release"),
        "noop_llseek": off("noop_llseek"),
        "ashmem_misc": off("ashmem_misc"),
        "ashmem_fops": off("ashmem_fops"),
        "init_task": off("init_task"),
        "init_cred": off("init_cred"),
        "empty_zero_page": off("empty_zero_page"),
        "root_task_group": off("root_task_group"),
        "selinux_enforcing": off("selinux_enforcing"),
        "nfulnl_logger": off("nfulnl_logger"),
        "loggers": off("loggers"),
        "sysctl_bootid": off("sysctl_bootid"),
    }
    s["ashmem_misc_fops"] = s["ashmem_misc"] + 0x10  # miscdevice.fops slot (relocation-verified)
    s["futex_wake_size"] = s["exit_robust_list"] - s["futex_wake"]  # 0x2a0
    # Probe window: sys_rt_sigreturn prologue ends at 0xa274 (sub sp,sp,#0x240);
    # the next instruction is 0xa278. The function ends before do_notify_resume.
    s["probe_low"] = s["sys_rt_sigreturn"] + 0x18
    s["probe_high"] = off("do_notify_resume")

    # Stack geometry derived from the disassembly (see profile-derivation.md):
    # sys_futex frame 0x70 -> do_futex frame 0x200 -> rt_waiter at do_futex sp+0xd8
    # => waiter = E - 0x198. sys_rt_sigreturn frame 0x280 (stp #-0x40 + sub #0x240),
    # fpsimd vregs copied to sp+0x10 => vregs = E - 0x270. waiter_off = 0xd8.
    waiter_off = 0xD8

    # task_struct offsets derived from disassembly / relocation data:
    task = {
        "prio": 0xA0,            # task_blocks_on_rt_mutex loads [task+0xa0]; init_task 120
        "normal_prio": 0xA8,     # init_task normal_prio 120 at 0xa8
        "sched_task_group": 0x380,  # init_task relocation -> root_task_group
        "pi_lock": 0x864,        # remove_waiter / task_blocks_on_rt_mutex
        "pi_waiters": 0x870,     # rb_root at task+0x870 (rb_leftmost at 0x878)
        "pi_top_task": 0x880,    # rt_mutex_setprio loads/stores [task+0x880]
        "pi_blocked_on": 0x888,  # remove_waiter / task_blocks_on_rt_mutex
        "pid": 0x5F8,            # sched_show_task; copy_process stores pid/tgid
        "tgid": 0x5FC,
        "atomic_flags": 0x5C0,   # sys_prctl PR_SET/GET_NO_NEW_PRIVS bit ops
        "real_cred": 0x7A0,      # init_task relocation -> init_cred
        "cred": 0x7A8,           # sys_getuid; init_task relocation -> init_cred
        "comm": 0x7B0,           # sched_show_task / __set_task_comm 16-byte copy
        "tasks": 0x4F8,          # show_state_filter walks init_task + 0x4f8
        "seccomp": 0x848,        # __secure_computing loads mode at [current+0x848]
    }

    # Route geometry derived from kallsyms/disassembly.
    route = {
        "waiter_off": waiter_off,
        "probe_low": s["probe_low"],
        "probe_high": s["probe_high"],
        "holder_get_fd_set_off": s["get_fd_set"],
        "holder_core_select_off": s["core_sys_select"],
        "holder_do_select_off": s["do_select"],
        "ashmem_misc_fops": s["ashmem_misc_fops"],
        "ashmem_fops": s["ashmem_fops"],
        "cred_uid_off": 4,
        "cred_securebits_off": 36,
        "cred_caps_off": 40,
        "caps_slots": 3,
        "futex_wake_off": s["futex_wake"],
        "futex_wake_size": s["futex_wake_size"],
        "kaslr_align": 0x200000,
        "configfs_read_off": s["configfs_read_file"],
        "configfs_write_off": s["configfs_write_bin_file"],
        "ashmem_ioctl_off": s["ashmem_ioctl"],
        "ashmem_compat_ioctl_off": s["compat_ashmem_ioctl"],
        "ashmem_mmap_off": s["ashmem_mmap"],
        "ashmem_open_off": s["ashmem_open"],
        "ashmem_release_off": s["ashmem_release"],
        "noop_llseek_off": s["noop_llseek"],
    }

    image_text_base = TEXT_BASE
    signed_image_base = image_text_base - (1 << 64) if image_text_base >= (1 << 63) else image_text_base
    lines = []
    w = lines.append
    w("# LSPrivilege kernel profile - SMARTISAN DT1901A (delta/aries), Smartisan OS 8.0.4")
    w("# VALIDATED on device (2026-12-18) with the delta-ported sigreturn route:")
    w("# derived offline from the verified 8.0.4 boot.img, then exercised end-to-end")
    w("# on DT1901A (kernel 4.14.117-perf+). See profiles/dt1901a/profile-derivation.md")
    w("# and docs/verification.md in the DT1901A_4.14_Jailbreak repository.")
    w(f'release = "4.14.117-perf+"')
    w("schema_version = 1")
    w("kernel_major = 4")
    w("recommend_shizuku = 1")
    w('backend = "cve_2026_43499_sigreturn"')
    w("kernel_phys_load = 2282225664      # 0x88080000 (0x80000000 + 0x8080000; LIKELY)")
    w("kernel_phys_offset = 2147483648    # 0x80000000 DRAM base")
    w(f"image_text_base = {signed_image_base}    # {image_text_base:#x}")
    w("")
    w("execution {")
    w("  recommended_cpus { main = 4 consumer = 5 }   # both gold cluster (2.42 GHz)")
    w("}")
    w("")
    w("route {")
    w("  sigreturn_stack {")
    for k, v in route.items():
        w(f"    {k} = {v}")
    w("  }")
    w("}")
    w("fallback { to = \"none\" }")
    w("")
    w("kernelsnitch {")
    w("  collisions = 6                   # tuning from 4.14 reference; advisory")
    w("  mm_struct_sz = 880               # 0x370; fork_init kmem_cache_create(\"mm_struct\")")
    w("}")
    w("task_struct {")
    for k, v in task.items():
        w(f"  {k} = {v}")
    w("}")
    w("cred {")
    w("  copy_size = 168                  # 0xa8; cred_init kmem_cache_create size")
    w("  usage_offset = 0                 # init_cred[0] == 4")
    w("  usage_value = 1")
    w("  caps_offset = 40                 # cap_inheritable (0x28)")
    w("  caps_count = 5")
    w("  caps_value = -1")
    w("  ref_count = 0")
    w("}")
    w("offset {")
    w(f"  init_task = {s['init_task']}")
    w(f"  init_cred = {s['init_cred']}")
    w(f"  empty_zero_page = {s['empty_zero_page']}")
    w(f"  root_task_group = {s['root_task_group']}")
    w(f"  selinux_enforcing = {s['selinux_enforcing']}")
    w("  selinux_blob_sizes = 0")
    w("  security_hook_heads = 0")
    w(f"  slide_nfulnl_logger = {s['nfulnl_logger']}")
    w(f"  slide_loggers_0_1 = {s['loggers']}")
    w(f"  slide_boot_id = {s['sysctl_bootid']}")
    w("}")
    text = "\n".join(lines) + "\n"
    with open(out_path, "w", encoding="ascii", newline="\n") as fh:
        fh.write(text)
    print(text)
    print(f"wrote {out_path}")


if __name__ == "__main__":
    main()
