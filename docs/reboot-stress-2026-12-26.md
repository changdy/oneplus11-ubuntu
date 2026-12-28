# PHB110 连续重启压测与 Fastboot 路径卡死排查（2026-12-26）

**状态：已搁置。** 普通重启路径稳定；经 Bootloader Fastboot 再 `fastboot reboot` 的路径出现过 1 次卡在 Orange State，根因未定位。逐项原始记录见[验证记录](validation.md)中“12 月 26 日连续重启压测”一节。

设备 PHB110 / 22811、COS15 `.831`、A 槽内置 Ubuntu 26.04.1、内核 `unified-psi-20261225`（`/sys/kernel/notes` = `cbe633e69ab4...`）。本轮未改写任何分区或 GPT，未持久化任何系统设置。

## 1. 起因：复核 Codex 历史会话

机主要求复核 5 个 Codex 会话（12 月 9–13 日）：

| 会话 | 主题 | 当前结论 |
| --- | --- | --- |
| 排查 Codex 经 fastboot 启动卡死（12/9） | 怀疑 Fastboot 临时启动导致卡死 | 当时 3 次普通重启通过，发现 GNOME 会话退出等 90 s，已修复 |
| 重启并监控开关机问题（12/9） | 开机前 2 分钟报错 | MDSS 探测超时、音频 DSP 超时等已修复 |
| 协调并行排查 / 修复假死（12/11–12） | 显示/视频申请 MM0 带宽时 RPMh 不应答，经 ICC 全局锁拖垮 UFS 与 SSH | 未查到固件内根因；靠启动带宽保底、MDSS 常开、IRQ 分流规避，12/25 加两层看门狗兜底 |
| 分析刷机卡死修复方案（12/13） | 判断“修复还是规避” | 属规避而非根治，F/G/P 等实验未找到彻底方案；另遇 USB 错误 43，已于 12/14–15 修复 |

结论：外围问题多数已修复；MM0/RPMh 不应答属闭源固件黑盒，长期运行不建议继续深挖，改为实测验证规避与兜底是否有效。

## 2. 连续重启压测

这两份脚本按当时的 `unified-psi` 版本检查，不能直接用于新版验收。仓库版默认只检查 USB，另设 `SALAMI_WIFI_HOST` 可在 USB 迟迟未恢复时辅助检查 Wi-Fi。

脚本已入库：[`phb110-reboot-stress.py`](../scripts/probes/reboot/phb110-reboot-stress.py)（普通重启）与 [`phb110-bl-reboot-stress.py`](../scripts/probes/reboot/phb110-bl-reboot-stress.py)（`reboot bootloader` → `fastboot getvar` 核对 → `fastboot reboot`）。两者从不入库的 `build/local/device-access.md` 读取 sudo 密码，日志写入 `build/reboot-stress-20261226/`。每轮检查 notes、`SYS_STATE`、失败单元、渲染节点、看门狗、IRQ 分流、pstore 及内核/上次关机日志中的旧故障特征；第 1、中间、最后一轮等待越过约 122 s 启动带宽保护解除点；电池超过 45 °C 或电量过低时停止。

| 路径 | 结果 | 要点 |
| --- | --- | --- |
| 普通 `sudo reboot` | **25/25 通过** | USB SSH 53.6–75.1 s 恢复；RPMh/MM0 超时、DPU 超时、锁死、EXT4 错误、音频超时、90 s 关机超时均为 0；峰值 33.2 °C |
| Bootloader Fastboot 路径 | **6/7，第 7 轮卡死** | 前 6 轮进入 Fastboot 约 9.5 s、回到系统 53.5–67.6 s；第 7 轮 `fastboot reboot` 后停在 Orange State 约 1 小时，USB、Wi-Fi、Fastboot 均无设备，机主长按强制重启恢复 |

脚本初版把正常的 `ramoops:` 初始化行误判为 `Oops:`，并把已被 `salami-prepare-gpu.service` 重探解决的 GPU 延迟探测计为告警，已修正。1/7 对 0/25 在统计上不显著（Fisher 精确检验 p≈0.22），不能断言只有 Fastboot 路径会触发。

## 3. 第 7 轮卡死的定位

- 恢复后 `journalctl --list-boots` 无第 7 轮记录，ext4 挂载无日志回放，pstore 为空。
- 内置 initramfs 的 `/init` 有 180 s 自救定时器（已解包 `guard.cpio` 确认），且命令行含 `panic=10 oops=panic`，但第 7 轮未自救。
- 机主目视普通启动：Orange State 黄字从约 1 s 起与一加标志一直保留到开机约 45 s（msm/面板接管），之后短暂黑屏、出现启动日志、进入登录页。**屏幕画面无法区分 ABL 卡死与 Linux 早期卡死。**
- 卡死窗口因此限定为：ABL 交接至 `/init` 前（内核约 0–4 s），或 `/init` 至 rw 挂载前（约 4–11 s）的整机冻结。软件层看门狗都覆盖不到。

## 4. 新发现

1. **黑匣子从未生效。** `/sys/kernel/reboot/mode=cold`，PSCI 冷复位不保留 DDR，ramoops（`0xe2000000`，2 MiB，仅 console）在 25 次重启后均无留存；12 月 25–26 日所说“崩溃留档”只有 `systemd-coredump` 有效。
2. **暖复位不可用。** 机主在场时运行时写入 `warm` 后普通重启，手机黑屏无 USB 设备，超过 4 分钟未开机，长按恢复后模式自动回到 `cold`。**禁止设置 `reboot=warm` 或持久化 `warm`。**
3. 面板为 `samsung,amb670yf07-cs`（经 Iris 桥接），没有 `simple-framebuffer`，早期屏幕标记不可行。

## 5. 与其他项目对照

| 对照项 | 一加 10 Pro（negroni） | 一加 11 各主线项目（含本项目） |
| --- | --- | --- |
| 启动布局 | 主线 DTB 写入 `vendor_boot`，擦除 `dtbo`，`boot.img` 含内核 + ramdisk + 真实 cmdline | `boot.img` 仅含 Image + 追加 DTB，无 ramdisk，`CONFIG_CMDLINE_FORCE`；原厂 `vendor_boot`、`dtbo` 保留，ABL 每次仍要处理原厂载荷 |
| 早期内核 | 无 MM0 问题 | 本项目在 0–0.2 s 加入 RPMh/ICC/MM 保护和 UFS 省电关闭 |
| pstore | 曾捕获部分 Oops | 本项目与 salami-bootchain（含原厂安卓对照）均为空 |
| A/B 成功位 | 需服务防止 ABL 耗尽重试 | 每轮 `slot-successful:a=yes`，暂不相关 |

[salami-bootchain](../references/salami-bootchain/docs/open-questions.md) 实测同型号 ABL 在非标准载荷下行为不确定（同一材料回落时间 12–630 s、重试 2–4 次）。**推断（未证实）**：“原厂 vendor_boot/dtbo + 追加 DTB”的交接方式是 ABL 侧偶发卡死的首要可疑点，本项目早期 RPMh/MM 钩子是内核侧第二可疑点。

## 6. 搁置时的待办与前提

| 方向 | 做法 | 前提与风险 |
| --- | --- | --- |
| 区分 ABL 还是内核 | 把 `leds_qcom_flash`/`led_class_flash` 编入内核，闪光灯节点设 `linux,default-trigger = "heartbeat"`：从不闪是 ABL 卡死，闪后停止是内核冻结 | 构建机 `/opt/salami-build/` 已缺 [`build-phb110-unified.sh`](../scripts/peripherals/build-phb110-unified.sh) 的 9 个输入及固定工作目录，需先花数小时重建输入链；复现约 7 次出现 1 次，每次卡住需机主在场按键 |
| 消除 ABL 非标准流程 | 仿照 10 Pro，把主线 DTB 写入 `vendor_boot_a`，清空 `dtbo_a` | 改写两处原厂分区（已有校验备份，ABL 不动，可在 Fastboot 刷回）；salami-bootchain 曾记录此路线被拒；需机主明确授权并到场 |
| 日常规避 | 只用系统内重启；仅在刷机或救援时进入 Fastboot，且机主在场 | 无 |

现机仍为 `unified-psi-20261225`，运行正常。
