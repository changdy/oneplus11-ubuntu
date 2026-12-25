# PHB110 后置主摄 IMX890

后续 [cam26 帧率复测](camera-performance.md#cam26)保持 4096×3072，主摄逐帧抽样 300 帧，交付 30.01 帧/秒。2026-12-24 [cam11](camera-performance.md#2026-年-12-月-24-日增益对焦马达与-3000-帧长测cam6cam11) 使用惰性激活 `ak7377 2-000c`、驱动内延迟约束、CCI `scl_stretch_en=1` 与中断拆分完成 750 帧长测（30.01 帧/秒、`over_50ms=0`、`max=33.40 ms`、147/147 次流中 CCI 零错、`SMMU=0`、`Kernel warnings=0`）。同日已修复 `imx581`→`imx890` 同总线（`cci0`）切换超时与 `call_s_stream` 警告（`cam-app7` 12/12 通过），并将四摄与 `libcamera` 链路常驻集成到内置 `boot_a`（`split-cam1`，普通重启 `ALL_VERIFY_INSTALLED_PASS`、零失败单元、PipeWire 自动枚举 4 路 `[libcamera]`、GStreamer 12/12 切换零错，详见[验证记录](validation.md#12-月-24-日四摄切换卡死修复与内置常驻集成split-cam1)）。2026-12-25 依次部署 `libcamera 0.7.0-1ubuntu2+salami1`（基础属性、黑电平、GPU SoftISP）、`+salami2`（三后摄手动/连续 CDAF 自动对焦闭环与冷启动识别竞态修复），并最终升级至 **`libcamera 0.7.0-1ubuntu2+salami3`**（[`0004-phb110-eeprom-awb-and-gpu-lsc.patch`](../patches/libcamera/0004-phb110-eeprom-awb-and-gpu-lsc.patch) + [`scripts/peripherals/calibrate-phb110-eeprom.py`](../scripts/peripherals/calibrate-phb110-eeprom.py)）：只读提取单机四摄出厂 EEPROM OTP 的 3100K/5100K 白平衡锚点、Paged-255 `17×13` GPU SoftISP 暗角补偿表与三颗后摄 VCM 精确行程（严格跳过序列号区间 `0x00A0..0x00CD`，`i2c-3 0x58` OIS EEPROM 留待后续 OIS 驱动），并移除激进未标定 CCM、加入高光中性化，实测 `imx581`/`imx890` 四角亮度分别提升 **`+10.2%`/`+16.6%`**、高光紫边降至 **`0.00%`**、`imx890` AF 锁定 **`bestPos=918`**、GPU 12/12 切换零错；同步收口中文四摄命名/屏蔽内部原始 V4L2 节点、`dma_heap` `video` 组 ACL 权限、Snapshot 默认硬编、10s 扬声器→麦克风 `720p30` H.264/AAC 声画回环（`AV_DECODE=PASS`，三音调 SNR `64.7–69.3 dB`）与 GNOME Snapshot 50.0 真实 GUI 实时取景验收。详见[验证记录](validation.md#12-月-25-日单机模组-eeprom-出厂校准salami3暗角与高光紫边修复及声画相机应用闭环验收)；室外日光色感与手持成片观感待机主可选复核。前摄 S5K3P9、超广角 IMX581 和长焦 IMX709 的独立驱动、切换测试和接收错误计数见[三颗副摄实机记录](camera-aux.md)。

主摄已在 V4L2 连续交付 4096×3072 RAW10。[cam15](#cam15)首次收到连续 30 帧。[cam16](#cam16)从新启动直接开流，停流后重新打开，两轮各收到 30 帧，约 4.9 帧/秒，曝光往返响应可重复。[cam17](#cam17)解决了本次复测的停流警告，第二轮曝光写入出现一次超时。保留 cam16 作为对照。仅用临时 RAM 镜像测试，内置系统未安装试验驱动。实屏预览、对焦、色彩和相机应用均未验收。

## 2026 年 12 月 15 日实机记录

本轮经机主授权无人值守，只通过 Bootloader Fastboot 临时启动。未目视确认实屏、镜头朝向和现场光照。只在 RAM 中处理像素，电脑仅留汇总统计和筛选后的日志。

cam5 至 cam8 的工具在丢弃过渡帧之后才打印统计。下文的超时指未能完成第一组采样，停流时读到的 `done=0` 也只是中断状态快照。旧记录不能判定过渡期是否有个别缓冲区出队。

### cam5

17:04，从登录页正常退出到 Bootloader，现场读回 `kalama`、已解锁、A 槽可启动且成功。内置 Ubuntu 未提供槽位和解锁字段，进入前已匹配型号、项目、COS15 831 基带和原厂启动组件、A/B 两槽启动摘要及六组主备 GPT。

- [驱动记录](../build/camera-20261215/cam5/active.txt)在 6.57 秒读到 `imx890 2-0010` 的 `0x0890`，确认本机主摄使用七位地址 `0x10`。CSID2 为 `0x01302102`，CSIPHY2 为 1500 档、掩码 `0x2a`，停流时三组状态均为 `0x67`。CSID2 中断 2 次，VFE2 为 0。驱动屏蔽了 PHY 中断，不能凭该项计数断定无信号。
- [采集记录](../build/camera-20261215/cam5/camera.txt)中 `/dev/media0` 和 `/dev/video6` 的媒体图、格式、开流、增益 128、曝光 100 均设置成功。等帧 3 秒超时，未取得稳定样本。停流成功，卸载前运行时状态仍为 active，12 个模块均卸载。17:07:47 再次读到已解锁的 A 槽，普通重启命令得到确认。

回程第 87、104 秒已恢复 SSH，图形目标尚未就绪。第 128 秒的[回程核验](../build/camera-20261215/cam5/after-130.log)通过，内置配套、两槽启动摘要和六组 GPT 匹配，登录服务、IMS、Wi-Fi、USB 均恢复，失败单元为零。

### cam6

针对 cam5 等帧超时，第二组实验用[提取脚本](../scripts/probes/imx890/salami-mode.py)从固定且校验过的参考源码导入 74 项全局设置和 109 项模式设置（现已固化为 [`patches/phb110-imx890-salami-tables.patch`](../patches/phb110-imx890-salami-tables.patch)，构建期不再动态改写内核源文件）。保留 7.3.5 的 CCI、供电、V4L2 控件和出错处理，由驱动在控件设置完成后写入一次 `0x0100=1`。参考源码表末尾另有一次开流写入，导入时移除。

[模式补丁](../patches/phb110-imx890-salami-mode.patch)使用 `SRGGB10_1X10` 和 `pRAA`，行长 15616、帧长 3452。按同一套 19.2 MHz PLL 公式和表内倍频值 316、224，像素率为 1617920000，链路频率为 537.6 MHz。这是推算值。接收器单独采用参考项目的 1500 档参数，仍然屏蔽 PHY 中断。停流前相隔 80 ms 读两次 `0x0005`。本轮同时更换发送模式和接收配置，两组差异不能归因于单一寄存器。

17:13 第二次临时启动。[驱动日志](../build/camera-20261215/cam6/active.txt)确认 `0x0100=1`，帧计数 98 → 101，读回无错。CSID2 中断仍只有 2 次，三组状态均为 `0x67`。[用户态](../build/camera-20261215/cam6/camera.txt)仍在第一个曝光组等帧超时。17:16 返回 Fastboot，已解锁 A 槽标志未变，重启回内置系统。[第 123 秒核验](../build/camera-20261215/cam6/after-130.log)通过。

### cam7

17:20，第三次临时启动。与 cam6 使用相同的设备树和 IMX890 模块。[接收诊断补丁](../patches/phb110-imx890-rx.patch)读取 CSID 和 PHY 状态，启用参考项目的中断掩码，每次开流在第 256 次 PHY 中断时重新屏蔽。没有在内核中输出帧内容。启动镜像 SHA-256 为 `9814ae7cbec190bfe771f495051d7be6a048e22afdac579357e894c36fa28bc1`。使用 `--ram-rx` 构建。

| [实际路径](../build/camera-20261215/cam7/camera.txt) | 速率表 | 帧计数 | CSID RX | RDI0 状态 | 停流时 done |
| --- | --- | --- | --- | --- | --- |
| CSIPHY2 → CSID2 → VFE2 | 参考 1500 | 99 → 102 | `0x400077` | `0x611ff8` | 0 |
| CSIPHY2 → CSID2 → VFE2 | 内核 1200 | 98 → 101 | `0x400077` | `0x611ff8` | 0 |
| CSIPHY2 → CSID0 → VFE0 | 参考 1500 | 98 → 101 | `0x400077` | `0x611ff8` | 0 |

[实机状态](../build/camera-20261215/cam7/active.txt)按一加 [CSID780 中断定义](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/0241347436d48df011e2a6f6fe2d8740c26a379c/vendor/qcom/opensource/camera-kernel/drivers/cam_isp/isp_hw_mgr/isp_hw/ife_csid_hw/cam_ife_csid780.h)解读。RX 有三个通道的 SOT、EOT 和未映射 VC/DT 标志，RDI0 有输入帧开始和结束事件。Gen3 的缓冲区完成事件由 CSID 转交 VFE，单凭 VFE 中断为零不能确定失败位置。该轮三组都在短曝光阶段超时。卸载前传感器已进入运行时挂起，模块均成功卸载。17:23 读回 A 槽状态正常后重启。

[第 128 秒内置系统复核](../build/camera-20261215/cam7/after.log)通过。下一轮进入前发现另一个 SSH 会话，已等光感任务完成清理并确认手机空闲。

### cam8

17:28，[第四轮](../build/camera-20261215/cam8/boot.log)临时启动 `--ram-rdi`，SHA-256 为 `f58288895f69e407e118330396aaf24b758a41483fbcb7a6cc591657dfdf24f4`。按一加 [CSID780 启动顺序](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/0241347436d48df011e2a6f6fe2d8740c26a379c/vendor/qcom/opensource/camera-kernel/drivers/cam_isp/isp_hw_mgr/isp_hw/ife_csid_hw/cam_ife_csid_hw_ver2.c#L4978-L5007)试验[全帧 RDI0 配置](../patches/phb110-imx890-rdi.patch)，关闭没有窗口及采样模式的裁剪和丢弃，在路径配置后补发寄存器更新。新配置只用于诊断。

[停流前状态](../build/camera-20261215/cam8/active.txt)中，三次接收包计数分别为 448148、450993、449128，ECC 和 CRC 计数均为 0。未映射长包首部为 VC0、DT `0x30`、字数 5120，目标 RAW10 过滤器为 VC0、DT `0x2b`。模组模式表同时出现这两种类型，仅凭未映射包不能判定主图类型错误。RDI0 配置 1 读回 `0x8400`，VFE 写单元 23 使能，未见总线溢出或尺寸错误，停流时完成状态为零。[三次采集](../build/camera-20261215/cam8/camera.txt)均超时，停流、运行时挂起和卸载通过。17:31:14 重新查验 A 槽成功标志后普通重启。

该版 `SMMU fault messages=1` 不可作为故障证据。旧正则会匹配 `iommu: Default domain type: Translated` 中的 `fault`，QEMU 也可复现误报。日志未保留原始内核全文，无法回溯该次命中内容，后续版本已收紧匹配条件。

[内置系统第 177 秒复核](../build/camera-20261215/cam8/after.log)通过。cam9 只构建和验证了 Lite 路径，未上机。为区分完全收不到帧和少量出帧后停滞，后续构建单独统计第一帧并在等帧超时时输出本组已完成的出队次数。

### cam13

19:08，USB SSH 已恢复。上次启动的内核栈中，显示驱动提交总线带宽时在 RPMh 等待，不能据此确认最初诱因。[一次性光感试验服务](../build/phb110-als-20261215/once-cleanup-1908.log)已清理。重新核验 PHB110 22811、COS15 831、内置 A/B 启动摘要、六组主备 GPT、当前内核、通话和空闲状态后，19:09:42 在已解锁且成功的 A 槽[临时启动](../build/camera-20261215/cam13/boot.log) `--ram-rup`。

| [采集路径](../build/camera-20261215/cam13/camera.txt) | [传感器帧计数](../build/camera-20261215/cam13/active.txt) | VFE 完成 | 首帧均值 | p01 / p50 / p99 / p99.9 |
| --- | --- | --- | --- | --- |
| CSID2 / VFE2 参考 1500 | 100 → 103 | 1 | 64.32 | 63 / 64 / 66 / 68 |
| CSID2 / VFE2 内核 1200 | 102 → 105 | 1 | 64.31 | 63 / 64 / 66 / 68 |
| CSID0 / VFE0 参考 1500 | 101 → 104 | 1 | 64.31 | 63 / 64 / 66 / 68 |

三次均有 `reset=0 rdi0=e11ff8 buf=4000`，用户态收到 `seq=0 bytes=15728640`，随后三秒轮询超时。停流时驱动报告完成 1、仍有 2 项活动缓冲区，SMMU 错误计数为 0。停流后检查时传感器仍为 active，模块全部卸载。临时启动前四轮没有记录过渡期，故尚不能归因于 cam13 的寄存器更新。亮度接近黑电平，现场光照和镜头朝向未知。19:12:51 读回解锁的 A 槽，普通重启后[第 123 秒核验](../build/camera-20261215/cam13/after.log)通过。

### cam14

19:17:03，[第六轮临时启动](../build/camera-20261215/cam14/boot.log)使用 `--ram-refill`，SHA-256 为 `5aa15515375be42daf41cb3368780c70313a50f674dba700eee04792cfa53494`。每次单拍都在开流前设置控件，只取第一个缓冲区，停流并退出采集进程。CSIPHY2 参考 1500、CSID2、VFE2 RDI0 保持一致。

| [独立开流](../build/camera-20261215/cam14/camera.txt) | 曝光行数 | 增益码 | 均值 | p01 / p50 / p99 / p99.9 |
| --- | --- | --- | --- | --- |
| 短曝光 | 100 | 128 | 64.31 | 63 / 64 / 66 / 68 |
| 长曝光 | 3400 | 128 | 74.38 | 64 / 72 / 112 / 204 |
| 恢复短曝光 | 100 | 128 | 64.32 | 63 / 64 / 66 / 68 |
| 长曝光、16 倍增益 | 3400 | 15360 | 225.63 | 71 / 185 / 828 / 1023 |

四次均为 `seq=0`、15,728,640 字节，亮度随曝光升高又回落。高增益时部分采样达到 10 位满量程。第五次设置传感器彩条模式 2，控件和开流成功，未交付帧。[CSID 日志](../build/camera-20261215/cam14/active.txt)仅见 7 个包，传感器计数仍在变化。该次失败使后续对照未执行，批次返回 1。停流、挂起和卸载成功。未目视确认色彩、焦点或实际图案。

19:20:12 回到已解锁 A 槽，检查可启动和成功标志后普通重启。第 87 秒可登录但服务仍在启动，[第 121 秒](../build/camera-20261215/cam14/after.log)登录界面、IMS 和网络就绪，当前启动未见严重内核错误。19:22 另一次光感开机采样开始，相机试验暂停。

### cam15

19:26:07，[临时启动](../build/camera-20261215/cam15/boot.log) `--ram-refill`。沿用 cam14 的 DTB、传感器和 CAMSS 模块，场景测试移除彩条步骤。镜像 SHA-256 为 `a1205def09eaa2920bc62a71728d0409cf6596429fed4bc9168dec61c7980d37`。

- [五次独立单拍](../build/camera-20261215/cam15/shots.log)均取到完整首帧。短、长、恢复短曝光的 p99.9 为 69、252、69，长曝光加 16 倍增益升至 1023，恢复后为 69。
- [连续采集](../build/camera-20261215/cam15/camera.txt)中，模式 1 增加一次初始地址更新，仍只收到一帧。模式 2 先写 CSID 中断清除命令并回读，再通知 VFE 交付和回填缓冲区。单次开流出队 30 帧，序号 0 至 29。脚本成功后结束，未在本机试模式 3 或 Lite。
- [稳定样本](../build/camera-20261215/cam15/summary.log)分别取序号 7 至 9、17 至 19、27 至 29。开流后保持增益码 128，曝光 100 → 3400 → 100 行，三组均值的中位数为 64.32 → 74.49 → 64.32，p99.9 为 69 → 253 → 69。[内核停流记录](../build/camera-20261215/cam15/active.txt)显示 VFE2 完成 31 项，CSID2 收到 894954 个包，ECC、CRC 和 SMMU 错误均为 0。传感器计数 196 → 199。内核完成数和用户态出队数分别统计。

传感器挂起，模块已卸载。19:29:17 普通重启，回到 A 槽。[第 125 秒](../build/camera-20261215/cam15/after.log)内置系统、启动分区、GPT 和 Wi-Fi 通过，IMS 尚未注册。[第 232 秒](../build/camera-20261215/cam15/check-ims.log)复查已注册，语音服务就绪，未手动调整蜂窝服务。

### cam16

19:33:59，[临时启动](../build/camera-20261215/cam16/boot.log) `--ram-stream`。在 cam13 基础上只应用[先清中断再回填的补丁](../patches/phb110-imx890-stream.patch)，去掉逐次中断打印和时序选择参数。未预热、未单拍，使用参考 1500 档、CSIPHY2 → CSID2 → VFE2 RDI0。第一次进程关闭设备，间隔 4 秒后由新进程重新打开。

| [实机出队](../build/camera-20261215/cam16/camera.txt) | V4L2 序号 | 首末帧时间差 | 交付速率 | 采样均值中位数 | p99.9 中位数 |
| --- | --- | --- | --- | --- | --- |
| 首次开流 | 0 至 29 | 5.886661 秒 | 4.93 帧/秒 | 64.32 → 74.53 → 64.32 | 70 → 255 → 69 |
| 停流重开 | 0 至 29 | 5.974381 秒 | 4.85 帧/秒 | 64.32 → 74.50 → 64.32 | 69 → 255 → 69 |

[两轮统计](../build/camera-20261215/cam16/summary.log)均为 `pRAA`、每行 5120 字节、每帧有效载荷 15,728,640 字节。按 29 个 VFE 完成间隔计算速率。序号在驱动交付时递增，序号连续不能排除传感器端或接收端丢帧。现场光照未知，不能仅凭分位数验收画质。

[驱动记录](../build/camera-20261215/cam16/active.txt)显示两次 VFE2 均完成 31 项，传感器计数分别为 193 → 196 和 196 → 198，ECC、CRC、VFE 溢出和 SMMU 错误均为 0。两轮停流后约 55 ms 各出现一次 `Received wm done for unmapped index`。7.3.5 的 `video_stop_streaming()` 从 VFE 向传感器停流，`vfe_put_output()` 已释放写通道映射，CSID 仍可能上报完成事件。此时 `vfe_buf_done()` 拒绝交付。两轮 STREAMOFF 成功，最终传感器挂起、模块卸载。

| cam16 产物 | SHA-256 |
| --- | --- |
| `ram/boot.img` | `be7484ef9dc7c667501607df464563ea9b97780041d33c82a60c5bd3d630202a` |
| `qcom-camss.ko` | `f01f1b5d72c079a89a0ed105059b5b947c5270fe30e9c30adba922128559f75b` |

DTB 和传感器模块摘要与 cam13 相同。[离线回归](../build/camera-20261215/cam16/qemu.txt)覆盖 VFE2 和 VFE3 的中断清除顺序、两次交付及回填、RAW10 解包和 RAM 超时回退。[供电故障注入](../build/camera-20261215/cam16/power.log)覆盖七个位置。

19:37:10 普通重启回已解锁的 A 槽。第 99 秒 USB 已恢复，服务尚未就绪。[第 122 秒](../build/camera-20261215/cam16/after-125.log)内置系统、两槽启动摘要、六组主备 GPT、登录服务、Wi-Fi 和 IMS 均通过。

### cam17

19:42:38，[临时启动](../build/camera-20261215/cam17/boot.log) `--ram-stop`。该版在 cam16 上增加[停流补丁](../patches/phb110-imx890-stop.patch)。VFE 释放写通道前，先关闭对应的 CSID RDI0 完成中断和数据通路，在未持有输出锁时等待中断处理结束。重开前清除残留完成状态。[QEMU](../build/camera-20261215/cam17/qemu.txt)覆盖完整和 Lite 路径上的模拟迟到中断、重新开启和回填，未模拟真实中断延迟。

[采集记录](../build/camera-20261215/cam17/camera.txt)中两次均出队 30 帧，序号从 0 到 29。停流时[驱动记录](../build/camera-20261215/cam17/active.txt)均为 `ctrl=0 mask=0`，未再出现释放写通道后的完成警告。两次均正常 STREAMOFF，模块卸载前传感器已挂起。ECC、CRC、溢出及 SMMU 错误计数均为 0。

| [实测耗时](../build/camera-20261215/cam17/timing.log) | VFE 交付帧率 | 等待 | 出队 | 抽样及日志 | 重新排队 | 完成间隔范围 |
| --- | --- | --- | --- | --- | --- | --- |
| 首次开流 | 4.81 帧/秒 | 70.55 ms | 0.053 ms | 30.51 ms | 112.10 ms | 96 至 273 ms |
| 停流重开 | 4.92 帧/秒 | 60.74 ms | 0.022 ms | 30.94 ms | 111.31 ms | 93 至 289 ms |

表内四个步骤按各自累计墙钟时间除以 30，包含被抢占时间。初始缓冲区入队和设置控件的时间未计入。两轮亮部 p99.9 均为 70 → 258 → 70，但第二轮恢复 100 行曝光时 CCI 主机 0 队列 0 超时，随后复位也超时，写 `0x0202` 返回 `-110`。批次结果为 `capture_rc=1`，[严格检查](../build/camera-20261215/cam17/summary.log)按预期拒绝。即使之后的帧变暗，控件调用仍记为失败。

本轮 CCI 和 CSID2 中断均由 CPU0 处理。7.3.5 的 `i2c-qcom-cci.c` 对队列和复位的等待上限均为 100 ms。该版 CAMSS 使用 `vb2_dma_sg_memops`，重新排队会经过设备方向的 DMA 同步，完成中断中 `vb2_buffer_done()` 会经过 CPU 方向的同步。现有计时不能直接推断同步耗时或 CCI 超时原因。下轮优先分别测量中断处理、缓存同步和调度延迟，单独比较 CCI 与 CSID2 分配到不同 CPU 时的表现，保持 DMA 同步和 100 ms 超时不变。

| cam17 产物 | SHA-256 |
| --- | --- |
| `ram/boot.img` | `2e61970a5557f2d0a2cd1e2ba1fa2a90fe2f6e459363a20703e9a0fb7d9274ae` |
| `qcom-camss.ko` | `9f95301421abbb651a2cc0a6451606f8a55ff2ba7f239c5af6dc616eac5acfc9` |

19:45:48 [自动返回 Bootloader](../build/camera-20261215/cam17/return-vars.log)，A 槽已解锁、可启动且成功，19:45:49 普通重启。[第 128 秒复核](../build/camera-20261215/cam17/after.log)确认已从内置系统启动，A/B 启动摘要和六盘主备 GPT 匹配，USB、Wi-Fi、登录服务和 IMS 恢复，当前启动没有失败服务或严重内核错误。

## 离线试验与版本差异

17:38，另一项[光感试验请求普通重启后失联](ambient-light.md#12-月-15-日第二次正常重启后连接异常)。直至 19:08 恢复核验前均只做离线试验。

- [cam10](../build/camera-20261215/cam10/qemu.txt) 的 `--ram-lite` 使用与 cam8 相同的 DTB、IMX890 和 CAMSS 模块。先选 CSID3、VFE3 Lite RDI0，再试第二档速率及长曝光首帧，最后切换回 CSID2、VFE2。镜像 SHA-256 为 `d71bdb4019592192ce9b4bf86de4209d6c413ea10c56fa4db72ab9ee3cf47613`。
- [cam11](../build/camera-20261215/cam11/qemu.txt) 的 [时序补丁](../patches/phb110-imx890-rup.patch)参考 [Qualcomm 的 CAMSS 提案 v21](https://lkml.iu.edu/2610.1/07408.html)。7.3.5 会在 VFE 排入两个初始缓冲区时各发一次更新，此时 CSID 尚未配置。cam8 保留这两次写入，在 RX 配置前又补发一次。新试验把首次更新移到 RX 配置之后、RDI0 启动之前，保留后续回填时更新。它只针对 SM8550 的 CSIPHY2、C-PHY、单路 RDI0。[后续提案 v24](https://lists.openwall.net/linux-kernel/2026/11/02/1179)已调整接口设计，这项试验不能视作已合入的 SM8550 修复。cam11 的 SHA-256 为 `3a1c4dc3d9c66192d197b0b5224f6d2f403e63929854f05a3e0d2992e905090b`。
- cam12 开始在 QEMU 中额外调用实际 VFE 排队和 CSID 中断函数。首轮未给模拟 CSID 注册回调表，触发 `receiver` 测试模块异常。此构建不用于实机。修复只涉及 QEMU 模拟对象，手机 RAM 镜像不含该模块。
- [cam13 离线回归](../build/camera-20261215/cam13/qemu.txt)通过。对两档 PHY 表分别验证 VFE2 完整路径和 VFE3 Lite 路径。排入两项初始地址后，模拟寄存器的写入顺序为 RX 配置、RUP/AUP、RDI0 启动。单独注入 RUP 中断不会交付缓冲区，注入两次对应路径的完成位后，驱动按序交付两项并补入后两项。寄存器、完成信号和 VB2 消费端均为模拟，未验证真实 DMA。[供电故障测试](../build/camera-20261215/cam13/power.log)及 RAM 版虚拟计时回退均通过。

| cam13 产物 | SHA-256 |
| --- | --- |
| `ram/boot.img`，Android v4，192 MiB | `8f7c7148681fc4345e3d8fce71e75813022f261de907fb62857e83cbb2e14868` |
| `salami.dtb` | `04cbcd6c088b2a93ac71c05e648c25cf3b6b30dd5a090e52518bfc5b76115250` |
| `imx890.ko` | `5e330c881e81a750b70d99ff582dadee24b71df9fa2f586df8db7d6c7d8d4f33` |
| `qcom-camss.ko` | `9b9a97e002a2e35a72ba86e98236c7d4465a3a5877575dfbde89e2dd6e9cda6e` |

[cam14 起的回填试验](../patches/phb110-imx890-refill.patch)只在停流时修改参数。模式 0 保持 cam13 时序。模式 1 对两个初始缓冲区各提交一次更新。模式 2 在确认中断清除后才交付并补入下一项。模式 3 合并两项改动。起因是 [Qualcomm 在新一代 CSID 上关于地址更新和队列深度的讨论](https://lore-kernel.gnuweeb.org/lkml/20261024-kaanapali-camss-v22-5-7da3ea49c8a1%40oss.qualcomm.com/T/)。SM8550 使用 CSID780，寄存器布局和更新机制有差异，因此只用本机的联合 RUP/AUP 命令对照。QEMU 对 VFE2 和 VFE3 分别检查四种顺序及后续两次回填，不能替代实际的连续收帧验证。

## 读取采集证据

每次开流的第一帧单列为 `first`。用 `irq`、`rdi0 completed`、`first` 和 `stalled` 对照中断、内核交付和用户态出队。cam15 起，独立单拍与连续采集分开判定。两份日志读取工具只处理本地统计，不连接设备。

```bash
python3 -B scripts/probes/test-phb110-imx890.py
python3 -B scripts/probes/imx890/shots.py build/camera-20261215/cam15
python3 -B scripts/probes/imx890/summary.py build/camera-20261215/cam15
python3 -B scripts/probes/imx890/summary.py build/camera-20261215/cam16
```

`shots.py` 核对五次单拍的格式、控件、开停流和首帧。`summary.py` 只接受同一次开流内的完整曝光往返序列，cam16 起分别验证两轮的完整性、时间戳和交付速率。两者均需检查亮度与对比度。不能把多次开流得到的序号 0 合并成视频。

## 范围与构建

目标是国行一加 11 PHB110，项目 22811，ColorOS 15 `PHB110_15.0.0.831(CN01)`，内核 `7.3.5-salami-phosh-adsp-rpmh-trial`。本轮只测主摄的 V4L2 RAW10 链路。保留 [内置整合版](full-2026-12-15.md) 和 [link6 回退组](stable-2026-12-15.md)。本实验没有为 Phosh 安装相机程序或内核包。

[构建脚本](../scripts/peripherals/build-phb110-camera.sh)在私有挂载命名空间叠加经校验的内核、设备树和工具，沿用 link6 的启动修复。内核源码 `6a08d76244eb41e16e2a93fadf172b69879a3f67`，项目起点 `a9f45345c1a2114d5885284a20fc7e0c744791a0` 加本次改动，具体输入见每轮 `inputs.sha256`。在 SalamiBuild-Ubuntu 下从仓库根目录以 root 执行，复建需换新编号。构建名进入 initramfs，旧轮次还会有诊断脚本差异，复建应使用新生成的清单。

```bash
set -euo pipefail
p=/opt/salami-build
dir="$p/camera-20261215"
mkdir -p "$dir"
n=18
bash scripts/probes/with-phb110-gcc.sh bash scripts/peripherals/build-phb110-camera.sh \
    "$p/boot-repro-20261213/base1" "$p/stable-phb110-20261215-01" "$dir/cam$n" --ram-stream
python3 scripts/probes/imx890/power.py "$dir/cam$n"
VIRTUAL_TIMER=1 bash scripts/probes/imx890/run.sh "$dir/cam$n" "$dir/test$n"
```

`--ram-refill` 供时序对照和五次单拍使用。`--ram-stream` 直接用先清中断再回填的顺序，验证全新启动和停流重开。`--ram-stop` 在此基础上加入停流前屏蔽完成中断、等待中断处理结束和重新使能的试验。以上三种均使用一加 11 表、`SRGGB10_1X10` 和 `pRAA`。场景测试不切换彩条。

缺省只生成 QEMU 测试内核。`--ram` 使用 cam5 的 Ace 3 表，`--ram-salami` 使用 cam6 的一加 11 表。`--ram-rx` 加入接收诊断和两档速率表，`--ram-rdi` 再调整 RDI0。在 RDI0 基础上，`--ram-lite` 先走 Lite 路径，`--ram-rup` 保持完整路径并延迟初始寄存器更新。所有 RAM 选项都额外生成独立的 `ram/boot.img`，不连接手机。每轮两份内核使用同一份配置、设备树和 12 个驱动模块。RAM 版不含虚拟 I²C 或模拟接收器模块，强制内置 initramfs，只有 BusyBox、已核验的本地 COS15 ADSP 固件、USB NCM、采集和回退工具。启动脚本没有内置根选择、分区挂载、交互 shell 服务或照片导出路径。固件和镜像留在本机。

| cam6 产物 | SHA-256 |
| --- | --- |
| `ram/boot.img`，Android v4，192 MiB | `a30faa925b30f4f3b01cb899ef4ad2734cfab220e759911b42ac5ab6a425187b` |
| `salami.dtb`，内置和尾附一致 | `04cbcd6c088b2a93ac71c05e648c25cf3b6b30dd5a090e52518bfc5b76115250` |
| `imx890.ko` | `5e330c881e81a750b70d99ff582dadee24b71df9fa2f586df8db7d6c7d8d4f33` |
| `qcom-camss.ko` | `44fd35d2cb86cf090636f588668ac64fd7cda4415939382b16a9d0d9fe53e8f4` |

| cam5 产物 | SHA-256 |
| --- | --- |
| `ram/boot.img`，Android v4，192 MiB | `59d06f71a9521515c94afb5aee59d7a52c880725336c7b77b0283095be8a913a` |
| `salami.dtb`，内置和尾附一致 | `6dd8d7619b3b2dcc181e3d1422b88c3be1271bc431ee3380f10f3c866b044019` |
| `imx890.ko` | `e8b56f255c147d98325c88f2d0629660fd2584ac8a52dbf5e6e3cd9d770f8b5d` |
| `qcom-camss.ko` | `3f5e23d731687fdf292dfb856cdeef30b57301833c11eb303a1b84b8ceee09ef` |

## 板级依据

- [salami-camera-cphy 的供电与收帧记录](https://github.com/fpestudios48/salami-camera-cphy/blob/37cf951f1d4771248b9f2a88a5d264e7b994468b/docs/imx890-power-rails.md)给出另一台机器的六路供电、七位地址 `0x10`、三组 C-PHY 和曝光对照。其内核为 7.3-rc5。原试验 `0x1a` 和五路供电保留在[试验设备树](../config/salami-camera-trial.dtsi)的旧分支，只有新构建定义 `PHB110_IMX890_CPHY`。
- 本机 .831 留档 `build/hardware-peripherals-20261205/` 下的 `stock-peripheral-map.txt`、`check-main-camera-rails.txt` 和 `camera-trial/imx890-power-check.log` 提供原厂板级连线和 QTech 模组时序。另参考 [一加 Android 15 的 Salami 设备树](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/0241347436d48df011e2a6f6fe2d8740c26a379c/vendor/qcom/proprietary/camera-devicetree/oplus/salami_camera_overlay_common.dtsi) 和同版 `cam_sensor_util.c`，该源码对应 .860。`VAF=0` 沿用声明电压，保留 L6M。地址已由本机读回 ID 确认。
- 先应用[原有上电补丁](../patches/salami-imx890-power-up.patch)，再应用 [PHB110 补丁](../patches/phb110-imx890-cphy.patch)。驱动严格要求六路真实电源，按 VANA、CUSTOM1、VDIG、VIO、VAF、CUSTOM2 顺序启动，分别为 M3 2.8 V、M5 1.8 V、M1 1.104 V、N5 1.8 V、M6 2.8 V、M4 2.8 V。GPIO102 输出 MCLK2 19.2 MHz，GPIO117 低有效复位，释放后等 12 ms，在 CCI0 主机 0 上读 `0x0016`，只接受 `0x0890`。试验使用保守延时和逆序断电，未逐项复现原厂关机延时。
- CAMSS 的 PHY 和 PLL 用 L1E、L3E。7.3.5 自带 C-PHY，cam5 沿用其 708 MHz 链路频率和 1500 档配置。限定 SM8550、CSIPHY2、三组线、掩码 `0x2a`、708 MHz，调整公共寄存器、复位和使能顺序。保留内核的中断掩码。三个通道各有四个速率值与参考项目不同，按一加 `V212_ENHANCE` 校验。
- [采集工具](../scripts/probes/imx890/capture.c)按设备树和实体名找到 IMX890 → CSIPHY2 → CSID2 → VFE2 RDI0，不依赖固定的 `/dev/video6`。cam5 使用 `SBGGR10_1X10` 和 `pBAA`，cam6 起改为 `SRGGB10_1X10` 和 `pRAA`，均为 4096×3072。通过多平面 MMAP 排队，检查错误标志、行跨度和有效字节数。开流后设模拟增益码 128，曝光行数 100 → 3400 → 100。每组稳定采样排除过渡帧，对三帧分行抽样计算分位数、均值和同色相邻像素差。需结合曝光往返变化判断场景响应，单有芯片 ID、非零帧或测试图均不充分。

## 离线验证

[回归入口](../scripts/probes/imx890/run.sh)检查内置设备树，ARM64 QEMU 下分别验证缺 VAF 和两组线均拒绝探测、错误 ID `0x0891` 被拒绝、正确 ID 绑定、模式写入失败时阻止开流，以及两轮模拟开流、控件、停流和运行时挂起。接收端以模拟寄存器记录 125 次写入，cam7 起每个速率表 136 次写入，CSID2 `rx_cfg0=0x01302102`。一加源码核对包括 4 个公共、36 个速率和 69 个固定寄存器。[供电测试](../scripts/probes/imx890/power.py)覆盖六路电源和时钟的七个故障点。cam10 同时检查完整和 Lite 的 RDI0 配置，QEMU RAM 回退测试可用 VIRTUAL_TIMER=1 以虚拟时钟走满 180 秒。以上不验证物理总线或实际像素。

## 临时试验与回退

上机前查验 PHB110、底包、内置镜像、上轮日志、通话和会话状态。Ubuntu 未提供解锁和槽位字段时记录最近一次 Fastboot 证据，进入 Bootloader 后重新查验目标、解锁、当前槽、可启动和成功标志。需要机主目视时，在首次启动和重启恢复前分别确认现场配合。本次机主明确同意无人值守，未作目视验收。仅用 `fastboot boot` 临时加载核过摘要的 RAM 镜像。

[RAM 入口](../scripts/probes/imx890/ram-init.sh)从 `/init` 启动计时，180 秒请求返回 Bootloader。USB NCM 只提供本轮的构建名、状态、采集统计和筛选后的驱动日志。若内核在计时器前卡死，按[恢复记录](validation.md#这台-phb110-的回退路径)现场处理。返回 Bootloader 后复核状态，普通重启回 A 槽，检查内置 Ubuntu、两槽启动摘要和六盘主备 GPT。
