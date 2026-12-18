# 第三方出处与许可（Third-Party Notices）

本项目（DT1901A 4.14 临时 Root 研究记录与复现脚本）建立并改编自以下公开工作。
我们遵守各原始项目的许可，并在下方逐项说明来源、许可与改动。本仓库不重新分发
任何 GPL 项目或厂商固件；`LICENSE`（Apache-2.0）适用于本仓库自身代码与文档。

| 项目 | 作者 / 来源 | 许可 | 本仓库的使用方式 |
|---|---|---|---|
| **LSPrivilege**（`feat/oneplus-414-43499` @ `f9e30a9`） | [Octobersama/LSPrivilege](https://github.com/Octobersama/LSPrivilege)（上游：LSPrivilege 项目及贡献者） | Apache-2.0 | delta 移植的基础。`payload/lsprivilege` 由该分支 + 本地改动构建；`patch/lsprivilege-dt1901a-414.patch` 为相对 `f9e30a9` 的补丁；详见 `docs/lsprivilege-delta-port.md`。 |
| **OnePlus 7 Pro 4.14 临时 Root 研究** | [Octobersama/OnePlus7P_4.14_Jailbreak](https://github.com/Octobersama/OnePlus7P_4.14_Jailbreak) | Apache-2.0 | 参考与改编：`scripts/device/session.sh` 改编自其 `scripts/device/magisk-setup.sh`；Magisk 负载提取方式、会话脚本结构与部分文档风格参考了该仓库。 |
| **GhostLock** | [R0rt1z2/GhostLock](https://github.com/R0rt1z2/GhostLock) 及相关公开分支 | 以原仓库为准 | 公开研究参考；本仓库未直接复制其代码。 |
| **CVE-2026-43499 公开研究** | `JoinChang/ghostlock-oneplus`、`x-spy/CVE-2026-43499-popsicle`、`NebuSec/CyberMeowfia`、`yijiacloud/GhostLock-OPPO-PCKM00`、`p2p3p/GhostLock-for-OnePlus`、`AarifZ/ghostlock-oplus`、`EV-Toolkit/GhostLock` 等 | 各自原始许可 | 研究参考与致谢；本仓库未直接复制其代码。 |
| **Magisk**（v31.1） | [topjohnwu/Magisk](https://github.com/topjohnwu/Magisk) | GPL-3.0 | **不重新分发**。`setup-device` 脚本在用户设备上已安装的 Magisk v31.1 APK 中提取运行所需负载；Magisk 源码与许可见其官方仓库。 |
| **LSPrivilege 上游贡献者** | LSPrivilege 项目历史提交作者 | Apache-2.0 | 通过基础仓库保留其版权与许可声明。 |

## Apache-2.0 声明与改动说明

- `payload/lsprivilege` 及 `patch/lsprivilege-dt1901a-414.patch` 基于
  `Octobersama/LSPrivilege` 仓库 `feat/oneplus-414-43499` 分支（提交 `f9e30a9`），
  遵守 Apache License 2.0。完整许可文本见 `LICENSE`。
- 相对基础提交的主要改动（2026-12-17 / 2026-12-18）：
  - 4.14.117 delta 内核的 sigreturn 栈几何与 holder perf 窗口适配；
  - `configfs_write_bin_file` + `dentry->d_fsdata` 写原语适配；
  - W1 1 字节写（保留相邻 `ss_initialized`）；
  - 消费者线程 SCHED_BATCH/SCHED_NORMAL 交替以触发 PI 链；
  - 新增 DT1901A `4.14.117-perf+` profile；
  - （未在真机验证）App 侧 minSdk 29 兼容改动。
- `scripts/device/session.sh` 改编自 `Octobersama/OnePlus7P_4.14_Jailbreak`
  （Apache-2.0）的 `scripts/device/magisk-setup.sh`，针对 DT1901A 的 Magisk v31.1
  会话做了调整（路径、app UID 查询、标记输出、policy 种子）。原项目与本仓库同为
  Apache-2.0。

如果你认为本仓库遗漏了某份出处或许可声明，请通过 GitHub Issue 指出，我们会尽快修正。
