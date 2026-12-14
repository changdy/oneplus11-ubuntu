# PHB110 运行中假死：诊断、Codex 复核与排查建议

> 更新至 2026-12-08 21:34（Asia/Shanghai）。
> 本文是静态诊断和后续排查建议，不是修复验收报告。编写本文时没有连接或操作手机；引用的真机结果均来自已有日志。当前验收状态以[当前进度](status.md)和[验证记录](validation.md)为准。

## 1. 对象与结论摘要

对象为国行一加 11 `PHB110`（Salami），ColorOS 15 `PHB110_15.0.0.831(CN01)` 底包，A 槽内置 Ubuntu 26.04.1 ARM64。日常安装为 `phb110-ubuntu-userdata-20261205T050700Z`，原内核为 `7.3.5-salami-phosh-adsp`，根文件系统为 `/dev/sda14` 上的 ext4。

**目前最可靠的结论不是“基带坏了”或“UFS 坏了”，而是：显示电源恢复会进入一条 Qualcomm ICC/BCM/RPMh 请求链，MM0 请求未完成，显示线程在持有 ICC 全局带宽锁时等待，随后 UFS、GPU、调频、触控和根盘 I/O 被不同程度地拖住。**

同时必须把两类现象拆开：

1. **日常系统的运行中假死**：熄屏后再次点亮时，MDSS/RPMh/ICC 出现持续等待，随后多子系统失去响应。
2. **临时修复候选的物理面板不出图**：控制器、Phoc/Phrog 和扫描计数可以活动，但机主仍只看到一加/Fastboot 旧画面，随后黑屏。软件扫描活动不等于物理面板已经接受并显示新帧。

### 证据等级

| 判断 | 当前等级 | 边界 |
| --- | --- | --- |
| RPMh/TCS 存在持续未完成请求，MM0 是最明确的未应答命令 | 已证实 | 三次硬件快照签名一致 |
| MDSS runtime resume 是可复现的进入路径 | 强证据 | 不等于已证明显示引擎是最底层首因 |
| 日常系统短按电源键后的黑屏也能进入同一阻塞链 | 已证实 | 不是只能在人工 sysfs 或试验脚本中触发 |
| MDSS 持锁等待可把 UFS 时钟恢复和根盘 I/O 拖住 | 强证据 | 有真机同刻栈、指令核对和独立互连夹具支持 |
| 基带运行不是这条 MM0 路径的必要条件 | 已证实 | 基带是否提高故障率仍未知 |
| MM0 不应答是非法投票、AOSS 电源异常还是完成中断问题 | 未证实 | 缺命令数据、成功对照和 AOSS 侧证据 |
| MDSS 保活或 ICC 错误处理已经修好真机 | 不成立 | 有模拟回归，但真机仍未见 Ubuntu 登录页 |
| 所有历史假死、关机停顿都由同一根因造成 | 不成立 | GNOME、IPA/GSI、ModemManager 等有独立事件链 |

## 2. 原始证据链

### 2.1 基带开启和关闭的两轮对照

两轮使用相同的内核、DTB 和模块组，只改变基带是否运行。基带关闭轮的 `modem offline` 状态有实际采样，不只是停用了某个上层服务。

| 真机试验 | 已采到 Phoc 等待 `mdp0-mem` 的开机秒数 | 首次 RPMh WARNING | 首次采到 `cpu-cfg` 等待 |
| --- | --- | --- | --- |
| 基带开启 | 131.18、134.31、137.45 | 140.58 秒 | 140.66 秒 |
| 基带关闭 | 83.72、86.90、90.08 | 91.10 秒 | 93.26 秒 |

配套指令和模块核对显示：

- `mdss_runtime_resume+0x50` 跟在像素内存路径 `mdp0-mem` 的 `icc_set_bw` 调用之后；
- `mdss_runtime_resume+0x80` 跟在寄存器路径 `cpu-cfg` 的调用之后；
- 前一阶段等待已提交批次完成，后一阶段等待提交后续批次。

证据见[两轮请求顺序](../build/freeze-mdss-20261208/wake-command-timeline.txt)、[基带开启时的 Phoc 栈](../build/freeze-20261208/trial-075500.log#L367-L384)和[基带关闭时的 Phoc 栈](../build/freeze-20261208/trial-off-080901.log#L353-L369)。

**结论：基带不是必要条件；基带是否改变时序或故障频率，不能从一开一关各一次复现中计算出来。**

### 2.2 RPMh/TCS 快照

基带开启、基带关闭及较早一次关机相关试验的快照具有相同签名：

- 活动槽组 `group=0x7`，软件占用 `in-use=0x1`；
- `irq-status=0x0`、`irq-enable=0x7`、`gic-pending=0`；
- 后续等待命令为 `SH1、CN0、CN1`；
- 占用槽中的命令顺序为 `MC0、SH1、SH0、MM0、ACV`。

| 地址 | 资源 | msgid | status | 当前解释 |
| --- | --- | --- | --- | --- |
| `0x50000` | MC0 | `0x10108` | `0x10101` | 已有完成状态 |
| `0x50008` | SH1 | `0x10008` | `0x101` | 该命令不要求应答 |
| `0x50004` | SH0 | `0x10108` | `0x10101` | 已有完成状态 |
| `0x50030` | MM0 | `0x10108` | `0x101` | 要求应答但仍未完成 |
| `0x50068` | ACV | `0x10108` | `0x10101` | 已有完成状态 |

原始记录见[基带开启快照](../build/freeze-20261208/bounded-kmsg.txt#L9-L18)、[基带关闭快照](../build/freeze-20261208/off-080607-kmsg.txt#L8-L17)、[较早快照](../build/rpmh-field-20261207/ipa-live-shutdown-kmsg-20261207.txt#L2-L11)和[本机命令数据库](../build/rpmh-field-20261207/stock-rpmh-command-database.txt#L52-L83)。

这组数据证明的是：**采样时 MM0 没有完成，AP 侧也没有可见的完成中断。** 它不能单独证明：

- GIC 或全部中断子系统损坏；
- AOSS 完全没有运行；
- MM0 硬件本身损坏；
- MM0 命令的内容一定合法或一定非法。

后续采样里 `apps_rsc` 仍有少量增长，早期 DPU/fence 等待也曾自行消失。因此不能写成“所有 RPMh 中断永久消失”或“任意一次 DPU 等待都是全机假死起点”。

### 2.3 日常系统自然按键复现

19:32 后的日常内置 Ubuntu 记录排除了“只有人工写 sysfs 才能触发”的疑问：

1. 开机第 186.82～285.44 秒，内屏为 `disabled`、`DPMS Off`，MDSS 为 `suspended`。
2. 机主短按电源键并滑动后，屏幕仍黑；第 360.49 秒能读到电源键和触控中断变化。
3. MDSS 转为 `resuming`，第 440.43 秒仍未完成。
4. Phoc 正在提交一帧，显示驱动持有 ICC 全局带宽锁并等待 RPMh；UFS 恢复和 GPU 降频等待同一锁，ext4 写回等待块设备队列。
5. 第 513.40 秒请求正常重启，systemd 回报超时。

见[按键前后状态](../build/freeze-20261208/stock-key-after-1937.txt)和[显示、存储、GPU 调用栈](../build/freeze-20261208/stockrescue-driver-193837.log)。这条样本把此前试验路径与日常“熄屏后点不亮、随后全机假死”直接连接起来。

### 2.4 为什么显示等待会拖住根盘

Linux ICC core 使用全局 `icc_bw_lock` 保护带宽聚合和同步 `provider->set()`。对内置启动镜像的指令核对确认：

- `icc_set_bw+0x48` 调用 `mutex_lock`；
- `icc_set_bw+0x84` 调用 `apply_constraints`；
- `icc_set_bw+0xcc` 才调用 `mutex_unlock`；
- lock/unlock 使用同一个 `icc_bw_lock`。

同刻真机栈中，MDSS 已在 `apply_constraints/RPMh` 内等待，UFS clock-gating worker 尚停在入口 `mutex_lock`，块 I/O 再等 `ufshcd_hold`。见[指令核对](../build/mdss-icc-wait-20261208/stock-lock.txt)和[真机同刻栈](../build/freeze-20261208/stockrescue-hold-083646.log#L5-L35)。

因此那次根盘停滞可由软件锁链解释，无需假设 UFS 和 MDSS 同时发生独立硬件故障。ext4 在强制重启后的日志恢复也更像非正常断电的后果，不是存储先坏的证据。

独立互连 QEMU 夹具进一步验证：人工暂扣显示 provider 的应答时，另一个独立 provider 的存储请求也无法在放行前完成；候选在熄屏后不再重复申请显示带宽时，存储请求可以先完成。见[六组对照](../build/mdss-icc-wait-20261208/comparison.txt)和[夹具实现](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/mdss-icc-wait-20261208/guest.sh)。

该夹具证明的是**跨 provider 的 ICC 全局软件锁**，没有模拟真实 RPMh、AOSS、UFS 硬件或物理面板。

### 2.5 “假死”不等于所有 CPU 已停止

已有现场中，屏幕全黑后仍能通过 USB SSH 读取 `/proc` 和内核栈；随后需要读取根盘的新程序、SSH 握手和正常重启才逐渐失效。

所以更准确的描述是：**关键电源/带宽事务失控，形成多子系统级联阻塞，而非一开始就整机硬死。** 到最后远程入口完全失效时，仅凭电脑端无法判断内核是否仍在执行。

## 3. Codex 会话复核

另对 Codex 会话《排查加基带后手机假死》的主记录和续接做了只读复核。会话中的陈述没有被当作独立硬件证据，均尽量回查原始日志和固定版本源码。

### 3.1 应保留的正确结论

1. 基带开启不是 MM0 黑屏的必要条件，基带关闭后仍能复现。
2. 最初关注较晚的 `cpu-cfg`，后来通过完整栈和实际指令修正为更早的 `mdp0-mem/MM0`；这是有效的自我修正。
3. 日常内置系统的 UFS/根盘等待可由 ICC 全局锁解释。
4. 保留本机 COS15 `.831` 基带/IPA 固件是合理的控制变量。
5. GNOME 会话退出、IPA 基带停机和 MDSS/MM0 运行假死是不同故障路径。
6. 八分钟复位是受限制的试验恢复手段，不是根因修复。

### 3.2 盲点及当前闭环状态

| 盲点 | 影响 | 当前状态 |
| --- | --- | --- |
| 已看到 `qcom_icc_set` 返回 0，但未及时闭环错误传播 | `-ETIMEDOUT` 可被当成成功，MDSS 继续申请 `cpu-cfg` 和开启时钟 | 已有 `mdss-icc` 试验补丁及模拟回归，真实硬件仍未证明 |
| 单纯 MDSS 保活不覆盖首次点亮 | DPU 子设备可能忽略父设备恢复错误并继续访问硬件 | 后续 `mdss-probe-resume` 试验补上了这一入口，但只有模拟证据 |
| 把保活当成系统级修复 | 其他 MM0 客户、其他 RPMh 故障源和功耗问题未覆盖 | 仍需独立验证 |
| 缺命令数据和成功/失败同请求对照 | 无法区分投票内容、AOSS 电源状态和完成中断问题 | 尚未闭环 |
| “熄屏两秒就能触发”等概括 | 容易把一次复现误读为充分条件或确定性触发 | 应改为“一次两秒熄屏对照中复现” |
| 三次短熄屏软件返回、QEMU 通过 | 不等于内屏出图、触控和 RPMh 硬件恢复 | 后续真机仍只见到旧启动画面 |
| 中午约 92 分钟稳定运行 | 主要处于熄屏，没有执行关键唤醒，不是有效负样本 | 只能证明当时熄屏下远程响应可用 |
| 基带开、关各一次复现 | 没有唤醒次数、使用时间和基带状态的分母统计 | 频率相关性未知 |
| MM0 keepalive 一轮未进入图形界面 | 既不能证明有效，也不能证明无效 | 该轮不构成修复结论 |

### 3.3 MM0 keepalive 的作用域

[MM0 keepalive 补丁](../patches/salami-mm0-keepalive.patch)直接给 SM8550 的全局 `bcm_mm0` 设置 `.keepalive=true`，没有 Salami 板型条件。专用试验包可以这样构造，但若复用到通用 SM8550 内核，会同时改变其他设备。

此外，MDSS 保活并不独占 MM0。固定版本互连表中，MDP 和摄像头 HF 路径均连接 `qns_mem_noc_hf/MM0`；不能笼统把 GPU、视频都称为 MM0 的直接客户，应按真实 path 验证。参见[固定版本 SM8550 互连表](https://github.com/denialwm/linux-perpetua/blob/f2941a66b02ad4e71ca2b219368bac57c8bf8c50/drivers/interconnect/qcom/sm8550.c#L454-L484)。

## 4. 最新候选的真机结果：又分离出一个面板问题

### 4.1 19:16 的长熄屏试验

带八分钟复位的候选在真机上进入 RAM 根，基带运行、六个 UFS LUN 只读，面板报告初始化并发送点亮命令。但机主只看到 Fastboot 标志后黑屏，没有确认 Ubuntu 登录页。

背光在第 111 秒提前开启，未达到计划的长熄屏区间，脚本记录 `LONG_BLANK_FAIL`。机主随后手动强制重启，返回发生在 180 秒之前，因此八分钟紧急复位仍未得到真机验证。见[现场记录](validation.md#12-月-8-日晚带回退镜像的内屏现场对照)。

随后同镜像第二轮未建立 USB 网卡或临时系统标识，故障发生阶段及复位定时器是否就绪均未知，不能归入某一已证实路径。

### 4.2 20:11 的首次上电错误处理候选

后续镜像同时包含 ICC 错误传播和首次 MDSS 上电检查。真机结果为：

- USB 确认进入预期 RAM 覆盖根，基带运行，六盘只读；
- Phrog 登录会话和 Phoc 能响应采样；
- DSI 输出开启，模式为 1440×3216；
- DRM 扫描计数持续增长，MDSS 为 `active`，运行时挂起累计为 0；
- 机主持续看到一加/Fastboot 标志，随后黑屏，始终没有看到 Ubuntu 登录页；
- 三分钟正常回退成功，基带随后完成停机，没有触发八分钟复位。

见[20:11 真机记录](validation.md#12-月-8-日首次点亮时的带宽错误处理)和[图形采样](../build/freeze-20261208/trial-driver-201249.log)。

**这组结果说明：保活和错误处理试验期间未再观察到同一种全机 RPMh 停顿，并完成了正常回退；但它们没有让物理面板显示 Ubuntu。扫描计数、背光软件值和 Phoc 存活均不能代替实际出图验收。**

### 4.3 面板分支的现有线索

- 多个历史 Linux 构建的 WQHD120 初始化包与 COS15 YF07 的 78 条命令一致，未见“加入蜂窝后才改面板初始化表”的证据。
- 原厂同时存在 YF07/YF08 配置，本机物理面板 ID 尚未读取。
- 原厂开机资源配置使用 FHD 几何窗口，Linux 接管后发送 WQHD DSC 参数；这是一次可单独对照的交接切换，但现有数据不能证明本机面板是否接受了新窗口。
- 后续采集已增加 DCS `0x0a` 电源状态、`0xda/0xdb/0xdc` 型号读取以及 PP_DONE、TE 等中断计数；这些项目仍需要真机同步看屏。

见[面板型号与初始化命令对照](validation.md#12-月-8-日原厂面板型号与初始化命令对照)和[像素传输与帧完成信号](validation.md#12-月-8-日核对像素传输与帧完成信号)。

## 5. 各故障和候选补丁的边界

| 项目 | 能解释或改变什么 | 不能据此声称什么 |
| --- | --- | --- |
| [`salami-rpmh-tcs`](../patches/salami-rpmh-tcs.patch) | 在锁内发布命令寄存器，修复一个并发可见性竞争 | 尚未证明它就是 MM0 无 ACK 的原因 |
| [`salami-rpmh-irq-drain`](../patches/salami-rpmh-irq-drain.patch) | 清理 MMIO posted writes 后再允许槽位复用 | 一轮未复现不等于真实丢 IRQ 原因已确认 |
| [`salami-rpmh-request-lifetime`](../patches/salami-rpmh-request-lifetime.patch) | 修复超时后 request/completion 的 UAF | 不恢复硬件，不释放永远未完成的 TCS |
| [`salami-rpmh-bounded-claim`](../patches/salami-rpmh-bounded-claim.patch) | 将取槽的无限等待改为超时错误 | 不是整个批次的端到端期限，不负责取消或复位在途请求 |
| [`salami-mdss-runtime-hold`](../patches/salami-mdss-runtime-hold.patch) | 避免普通熄屏后的父设备再次 runtime suspend/resume | 不解释 MM0 首因，不单独覆盖首次点亮和其他 MM0 客户 |
| [`salami-mm0-keepalive`](../patches/salami-mm0-keepalive.patch) | 给 MM0 的 active/wake bucket 保留最低票 | 现有真机轮没有有效图形验收；补丁无板型限制 |
| [`salami-mdss-icc-errors`](../patches/salami-mdss-icc-errors.patch) | 在 Salami 试验中传播投票错误，MDSS 失败时释放先前投票并保持时钟关闭 | 模拟通过不等于 MM0 已恢复；完成超时后的硬件状态仍是未知 |
| [`salami-mdss-probe-resume`](../patches/salami-mdss-probe-resume.patch) | 在枚举 DPU/DSI 前检查首次父设备恢复，失败时允许重新绑定 | 真机仍未见 Ubuntu 登录页，不能作为出图修复 |
| [GNOME Subscribe 补丁](../patches/gnome-session-subscribe-shutdown.patch) | 解释并修复用户会话退出时漏订阅导致的等待 | 不解释运行中的 MM0 黑屏 |
| [IPA/GSI IRQ 锁补丁](../patches/salami-ipa-gsi-irq-lock.patch) | 修复模型中的中断掩码竞争 | 不能用某次基带正常停止反推真实 IPA 关机故障已修复 |
| [八分钟 `emergency_restart`](../scripts/initramfs/salami-trial-reset.c) | 给只读 RAM 试验提供最后复位兜底 | 依赖 CPU 中断和平台复位；不是修复，也不能用于日常循环重启 |

正常构建入口的 `SALAMI_RPMH_TRIAL` 默认仍为 `0`，试验配置需显式选择，见[构建入口](../scripts/build.sh#L19-L33)。当前日常内置系统并未因此自动获得这些候选修复。

## 6. 建议的排查顺序

### P0：抓“同一请求的成功与失败”，而不是继续盲试修复

先构造**只增强取证、不包含保活或 keepalive**的试验版本，在同一开机内记录每次成功和失败：

1. `qcom_icc_bcm_voter_commit`：调用者、AMC/WAKE/SLEEP 投票、批次和返回码。
2. `rpmh_write_batch`：每条命令的地址、数据、commit、valid、wait、VCD 顺序。
3. `__tcs_buffer_write`：实际写入的 `CMD_DATA`。
4. `tcs_tx_done`：完成时间、槽位、状态和对应的请求序号。
5. 超时点：RSC/GIC、MDSS 电源域和时钟状态，以及可获得的 AOP/AOSS 状态。
6. 对 `MC0 → SH1 → SH0 → MM0 → ACV` 保留成功/失败成对样本。

周期性 `/proc/*/stack` 可保留，但应以提交/完成事件为主，避免把“第一次采到”误当成“第一次发生”。

### P0：把错误传播与硬件恢复分开

固定版本的 [`qcom_icc_set()`](https://github.com/denialwm/linux-perpetua/blob/f2941a66b02ad4e71ca2b219368bac57c8bf8c50/drivers/interconnect/qcom/icc-rpmh.c#L121-L136)调用 voter 后直接返回 0。新增试验补丁已开始处理这一问题，但不能把“返回错误”误当作完整恢复：

- **取槽超时**：新请求尚未发布，可向上报错，但仍需检查 ICC 回滚是否安全。
- **完成超时**：请求已经交给硬件，结果未知；不能盲目回滚重发、清空槽位或让 late completion 覆盖新投票。
- ICC core 的失败回滚会再次调用 `apply_constraints`，需要审查第二次提交及其错误。
- 若硬件永不完成，请求引用按设计保留只是内存安全；TCS 槽位仍可能永久占用。
- 可评估控制器 degraded/quarantine 和停止新提交策略；RSC/AOSS 复位必须有平台依据，不能只清软件位。

离线故障注入至少覆盖：取槽失败、批次中途失败、完成超时、永不完成、迟到完成、回滚再次失败，以及错误确实到达 MDSS/UFS 调用者。

### P0：候选镜像必须先查清“控制器刷新但面板旧画面”

后续面板试验应把以下数据与机主看到的实际画面放在同一时间线上：

- DCS `0x0a` 电源状态和 `0xda/0xdb/0xdc` 面板型号；
- PP_DONE、TE 读指针、帧启动和数据欠载计数；
- FHD 开机画面到 WQHD Linux 帧的几何/DSC 切换；
- 实际登录页截图、内屏目视和触控。

任何一个软件计数都不能单独证明物理面板出图。若保活后 RPMh 停顿消失但旧画面仍在，应优先沿面板型号、DSI 传输和交接路径查，而不是继续增加 RPMh 补丁。

### P1：真机试验坚持单变量

以后获准操作手机时，建议分别验证：

| 轮次 | 唯一主要变量 | 目的 |
| --- | --- | --- |
| A | 原驱动＋完整取证 | 获取成功/失败 MM0 对照 |
| B | 仅 MDSS runtime-hold | 验证普通熄屏规避及功耗 |
| C | 仅带 Salami 限制的 MM0 keepalive | 判断最低票是否改变故障路径 |
| D | ICC 错误传播＋首次上电检查 | 验证失败是否停止后续硬件访问并可恢复 |

每轮固定内核、DTB、模块和 COS15 `.831` 固件，至少覆盖：冷启动首次点亮、短/长熄屏多次重复、实际画面与触控、UFS I/O、SSH 心跳、持续 D 状态、正常重启和功耗。若使用整机休眠，单独测 `s2idle`；摄像头 HF 路径也应列入 MM0 共享资源回归。

若要判断基带是否增加故障率，必须在基带开、关两组中记录相同的唤醒次数、实际亮屏使用时间和失败次数，不能用“一次开机多久没坏”替代分母。

### P2：独立故障独立验收

- GNOME 会话退出只看会话停止与关机进度；
- IPA/GSI 只看基带停止、清表完成和关机；
- ModemManager `SIGSEGV` 需要单独的用户态转储和回归；
- 面板旧画面与 RPMh 多子系统假死分别记录，不以一个补丁同时宣称修好两者。

## 7. 观测结果对应的排查方向

| 新证据 | 优先方向 |
| --- | --- |
| 成功与失败的 MM0 数据、commit 或顺序不同 | BCM 聚合、投票生命周期、MDSS 电源切换 |
| 数据和顺序一致，但失败时 AOSS 无应答 | AOP/AOSS、电源域、时钟、固件交接 |
| AOSS 已完成而 AP 未收到完成事件 | TCS 完成处理、IRQ 清理、GIC 传递 |
| MM0 很晚才完成 | late completion 是否误清新请求或覆盖新投票 |
| MDSS 保活后仍由其他路径触发 MM0 故障 | 摄像头 HF 等其他客户或共享 RPMh 状态 |
| RPMh 停顿消失但面板仍显示启动标志 | 面板型号、DSI 链路、FHD→WQHD 交接 |
| 仅有 GNOME 会话停止倒计时 | 会话退出路径，不归入 MM0 根因 |
| 仅有关机时 `rmtfs/IPA` 等待 | 基带停机和 IPA/GSI 路径，不归入显示唤醒根因 |

## 8. 当前建议与验收门槛

**当前不建议把任何候选直接刷入日常内置系统，也不建议把排查转向重装 Phosh、换根盘或更换整套底包。**

下一步最有价值的两个取证动作是：

1. 获取同一 MM0 请求的成功/失败完整数据和完成事件；
2. 对最新候选同步取得面板状态/型号、PP_DONE/TE 计数和真实画面。

要宣称“日常假死已修复”，至少需要同时满足：

- 不再出现持续未完成的 MM0/RPMh 请求；
- 失败能向上传播，且不会继续访问未上电硬件；
- 无新增持续 D 状态，UFS/根盘和远程入口保持可用；
- 冷启动、短/长熄屏后均有真实画面和触控；
- 整机休眠（若使用）、摄像头 HF 和正常重启通过；
- 熄屏功耗和热可接受；
- GNOME、IPA/GSI 等独立路径没有借此次结论被跳过验收。

在这些证据齐备之前，MDSS 保活只能称为**值得继续验证的局部规避方案**，不能称为最终根因修复。
