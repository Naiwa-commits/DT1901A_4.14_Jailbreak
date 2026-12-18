# Changelog

## v1.0.0 — 2026-12-18

- 首个版本：发布 SMARTISAN DT1901A（Android 10 / 4.14.117-perf+）临时 root 方案。
- 包含从 8.0.4 `boot.img` 推导并验证的 LSPrivilege profile（`4.14.117-perf+`）与
  delta 路由移植补丁（`patch/lsprivilege-dt1901a-414.patch`）。
- 预编译 `payload/lsprivilege`（arm64，API 29）、设备端 `session.sh`（Magisk v31.1 运行时会话）。
- `scripts/restore-root.{sh,ps1,cmd}`：清理个人默认值、加严格设备身份门禁、支持单设备自动选择、
  `perf_harden` 全路径恢复；启动后自动等待 CPU 4/5 进入亲和掩码；附带 mock-adb 测试。
- 新增 `scripts/setup-device.{sh,ps1,cmd}`：从用户已安装的 Magisk v31.1 APK 提取负载并完成
  首次部署；附带 mock-adb 测试。
- 文档：中文 README、链路总结、profile 推导、验证记录、LSPrivilege 补丁说明、第三方出处清单。
- 行尾与校验：`.gitattributes` 固定 `*.sh`/`payload/SHA256SUMS.txt` 等为 LF，避免默认 Windows clone（`core.autocrlf=true`）破坏 `session.sh`；
  `setup-device` 增加本地 SHA-256 校验与 Git Bash 原生路径转换（`cygpath`），`restore-root`/`setup-device` 兼容 CRLF 的 `adb devices` 输出。
