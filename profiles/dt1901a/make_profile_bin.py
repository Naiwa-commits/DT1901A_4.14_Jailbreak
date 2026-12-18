"""Serialize the DT1901A candidate HOCON profile into the native PRIV1 v2
wire document (see profile-core NativeProfile.kt and src/core/profile/binary.cpp).

Usage: python -I make_profile_bin.py <profile.conf> <out.bin>
"""
import struct
import sys

MAGIC = 0x0D000721
VERSION = 2
FRONTEND_ROOT_CHILD = 1
BACKEND_SIGRETURN = 4
MIDDLEWARE_SIGRETURN = 5

TASK_KEYS = ["prio", "normal_prio", "sched_task_group", "pi_lock", "pi_waiters",
             "pi_top_task", "pi_blocked_on", "pid", "tgid", "atomic_flags",
             "real_cred", "cred", "comm", "tasks", "seccomp"]
CRED_KEYS = ["copy_size", "usage_offset", "usage_value", "caps_offset", "caps_count",
             "caps_value", "ref_count", "ref0_offset", "ref1_offset", "ref2_offset",
             "ref3_offset", "ref0_image", "ref1_image", "ref2_image", "ref3_image"]
OFFSET_KEYS = ["init_task", "init_cred", "empty_zero_page", "root_task_group",
               "selinux_enforcing", "selinux_blob_sizes", "security_hook_heads",
               "slide_nfulnl_logger", "slide_loggers_0_1", "slide_boot_id"]
SIGRETURN_KEYS = ["waiter_off", "probe_low", "probe_high", "holder_get_fd_set_off",
                  "holder_core_select_off", "holder_do_select_off", "ashmem_misc_fops",
                  "ashmem_fops", "cred_uid_off", "cred_securebits_off", "cred_caps_off",
                  "caps_slots", "futex_wake_off", "futex_wake_size", "kaslr_align",
                  "configfs_read_off", "configfs_write_off", "ashmem_ioctl_off",
                  "ashmem_compat_ioctl_off", "ashmem_mmap_off", "ashmem_open_off",
                  "ashmem_release_off", "noop_llseek_off"]


def parse_conf(path):
    values, stack = {}, []
    for raw in open(path, encoding="utf-8"):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        if line.endswith("{"):
            stack.append(line[:-1].strip())
            continue
        if line == "}":
            stack.pop()
            continue
        if "=" in line:
            k, v = (p.strip() for p in line.split("=", 1))
            try:
                values[".".join(stack + [k])] = int(v)
            except ValueError:
                values[".".join(stack + [k])] = v.strip('"')
    return values


def u64(v):
    return v & 0xFFFFFFFFFFFFFFFF


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    conf = parse_conf(sys.argv[1])
    release = b"4.14.117-perf+"

    sections = []
    def section(name, entries):
        sections.append((name.encode(), [(k.encode(), u64(v)) for k, v in entries]))

    section("meta", [
        ("kernel_major", conf["kernel_major"]),
        ("recommend_shizuku", conf["recommend_shizuku"]),
        ("fallback_route", 0),
        ("safe_mode", 0),
    ])
    section("task_struct", [(k, conf["task_struct." + k]) for k in TASK_KEYS])
    section("cred", [(k, conf.get("cred." + k, 0)) for k in CRED_KEYS])
    section("offset", [(k, conf["offset." + k]) for k in OFFSET_KEYS])
    section("kernel", [
        ("kernel_phys_load", conf["kernel_phys_load"]),
        ("kernel_phys_offset", conf["kernel_phys_offset"]),
        ("image_text_base", conf["image_text_base"]),
        ("kernelsnitch_collisions", conf["kernelsnitch.collisions"]),
        ("mm_struct_sz", conf["kernelsnitch.mm_struct_sz"]),
    ])
    section("execution.recommended_cpus", [
        ("main", 4),
        ("consumer", 5),
    ])
    # Resolved from assets/kernel_profiles/execution-tuning.conf plus the
    # app resolver's select_stack consumer defaults (not used by sigreturn).
    section("execution.heap", [
        ("prepare_max_attempts", 4), ("prepare_timeout_ms", 240000),
        ("kernelsnitch_timeout_ms", 60000),
    ])
    section("execution.race", [
        ("route_wait_ms", 1000), ("route_done_timeout_ms", 300000),
        ("setup_settle_us", 50000), ("state_poll_interval_us", 1000),
    ])
    section("execution.stages", [
        ("w1_attempts", 15), ("w1_settle_us", 100000),
        ("w1_scratch_repair_attempts", 3), ("w2_attempts", 15),
        ("w2_settle_us", 100000), ("w3_chain_rounds", 3),
        ("w3_attempts", 6), ("w3_settle_us", 50000),
    ])
    section("execution.handoff", [
        ("pre_dispatch_settle_ms", 2000), ("module_poll_attempts", 30),
        ("module_poll_interval_ms", 100), ("enforce_poll_attempts", 200),
        ("enforce_poll_interval_ms", 100),
    ])
    section("execution.consumer", [("max_calls", 1), ("burst_calls", 1)])
    section("route.sigreturn_stack",
            [(k, conf["route.sigreturn_stack." + k]) for k in SIGRETURN_KEYS])

    out = bytearray()
    out += struct.pack("<IHHHHHH", MAGIC, VERSION, FRONTEND_ROOT_CHILD,
                       BACKEND_SIGRETURN, MIDDLEWARE_SIGRETURN, len(release), 0)
    out += release
    out += struct.pack("<H", len(sections))
    for name, entries in sections:
        out += struct.pack("<B", len(name)) + name
        out += struct.pack("<I", len(entries))
        for key, value in entries:
            out += struct.pack("<B", len(key)) + key
            out += struct.pack("<Q", value)
    with open(sys.argv[2], "wb") as fh:
        fh.write(out)
    print(f"wrote {sys.argv[2]} ({len(out)} bytes, {len(sections)} sections)")

    # Self-check: parse back exactly like binary.cpp parse_v2.
    d = out
    assert struct.unpack_from("<I", d, 0)[0] == MAGIC
    assert struct.unpack_from("<H", d, 4)[0] == VERSION
    fe, be, mw, rl, _ = struct.unpack_from("<HHHHH", d, 6)
    assert (fe, be, mw) == (1, 4, 5)
    p = 16 + rl
    (nsec,) = struct.unpack_from("<H", d, p); p += 2
    assert nsec == len(sections)
    parsed = {}
    for _ in range(nsec):
        nl = d[p]; p += 1
        sname = d[p:p+nl].decode(); p += nl
        (nent,) = struct.unpack_from("<I", d, p); p += 4
        for _ in range(nent):
            kl = d[p]; p += 1
            key = d[p:p+kl].decode(); p += kl
            (val,) = struct.unpack_from("<Q", d, p); p += 8
            parsed[f"{sname}.{key}"] = val
    assert p == len(d), (p, len(d))
    print("self-check ok: sections", nsec, "fields", len(parsed))


if __name__ == "__main__":
    main()
