# 一加 11 显示和视频带宽交接对照

2026-12-13，PHB110，项目 22811，ColorOS 15.0.0.831(CN01)。本次仅查公开源码、项目存档，在电脑上做 ARM64 函数回放。没有连接手机或改动内核、镜像和工作树。以下所称原厂行为指匹配版本的开源代码分支。没有原厂 Android 的逐笔运行时记录，不能据此断言整机实际进入哪种资源状态。

**结论**　三个一加 11 参考项目没有给出已验证的 MM0 完全撤回后恢复方案。最有价值的原厂差异是开机资源交接、普通显示路径分段和独立显示控制器的配合。当前能用实机对照锁定的是撤回前后的状态。唤醒时同一条命令在两种状态下有不同结果，无法据此认定某个固定数值、等待时长或固件为唯一原因。

## 1　为何不能直接照搬另外三个刷机包

本项目 [构建入口](../scripts/build.sh#L12) 已经使用第一个项目的参考提交与内核基线。比较范围是项目指定的内核源文件、实际补丁序列和板级配置，没有把发行说明当成真机验证。

| 参考项目与版本 | 实际处理 | 对本次故障的意义 |
|---|---|---|
| [qingzhou704/oneplus11-mainline-linux](../references/oneplus11-mainline-linux/tools/apply-kernel-patches.sh#L9) f0dde104，linux-perpetua f2941a66 加 8 个补丁文件 | [模块配置](../references/oneplus11-mainline-linux/kernel/kernel.config#L73)启用 MSM、YF07 和视频 Iris 模块。[面板补丁](../references/oneplus11-mainline-linux/patches/kernel-069-panel-vooc-fixes.patch#L7)用锁和就绪状态约束 DSI 操作。[视频补丁](../references/oneplus11-mainline-linux/patches/kernel-067-iris-video.patch#L746)处理断电和中断竞争。 | 这些是相邻层的修复。保留原有 MM0/MM1 提交路径。项目 [安装范围](../references/oneplus11-mainline-linux/INSTALL.md#L5) 是 ColorOS 16。不能从其硬解声明推断 .831 的恢复结果。 |
| [Ynkcc/salami-mainline](../references/salami-mainline/patches/series) ffcc6079，Linux v7.3 c03c1a14 加 10 个补丁 | [MSM 内建、面板模块化](../references/salami-mainline/patches/0004-defconfig.patch#L322)，[设备树](../references/salami-mainline/patches/0003-dts-salami.patch#L1021)启用 MDSS、DSI 和 YF07，面板驱动使用 DCS 休眠命令。所查系列没有把 [SoC 默认禁用的 Iris 视频节点](../build/phb110-stock831-crosscheck-20261213/ynk-base/arch/arm64/boot/dts/qcom/sm8550.dtsi#L3703) 重新启用。 | 可对照显示探测时机。其视频负载与本项目不同，不能当作 MM1 正常工作的样本。 |
| [degdag/ubuntu-oneplus-salami](../references/ubuntu-oneplus-salami/salami-kernel_build.sh#L2) d52d8c6c | 脚本浅拉取未固定版本的 degdag/sm8550-mainline。此次核对默认分支 7.3-salami 在 [ebc3c66e](https://github.com/degdag/sm8550-mainline/tree/ebc3c66e586688fc43c2e3f025a325faa8b91a7b) 的源码。[板级 DTS](../build/phb110-stock831-crosscheck-20261213/degdag/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dts#L1000)启用 Iris 和 MDSS，面板为 YF08。 | 有一处可借鉴的 QoS 配置，见下文。该提交仅代表本次解析结果。其 [Makefile](../build/phb110-stock831-crosscheck-20261213/degdag/arch/arm64/boot/dts/qcom/Makefile#L395) 只列通用 salami.dtb，脚本另引的 12G 专名 DTS 在该提交未找到，无法确认历史 12G 镜像的实际构成。 |

三个内核基线的七个文件逐字节相同，含 msm_mdss.c、ICC 核心、icc-rpmh.c、bcm-voter.c、rpmh.c、rpmh-rsc.c、rpmhpd.c。前两个项目启用的补丁都没改这七个文件和 sm8550.c。三个基线中常规 MM0、MM1 定义一致，MM0 不带保活，MM1 为使能位模型。均由 APPS 端管 MMSS 的请求。[MDSS](../build/phb110-stock831-crosscheck-20261213/qing-base/drivers/gpu/drm/msm/msm_mdss.c#L231) 启用时先请求 400 MB/s，再申请寄存器通路、开时钟，关闭时先关时钟，再撤数据和寄存器请求。其 [ICC 提交层](../build/phb110-stock831-crosscheck-20261213/qing-base/drivers/interconnect/qcom/icc-rpmh.c#L121)未向上传递 BCM 提交错误，MDSS 本身也没有检查这两次带宽申请。回退到这些源文件会失去本项目新增的错误检查。

**可复用的差异**　[degdag 的 MDP 与视频 QoS](../build/phb110-stock831-crosscheck-20261213/degdag/drivers/interconnect/qcom/sm8550.c#L653) 与 [.831 的对应定义](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/interconnect/qcom/kalama.c#L738) 一致。两个端口分别为 MDP 0x2d000/0x2e000、视频 0x30000/0x31000，优先级 0，紧急转发 1，禁止优先级转发 0。另两个基线的对应节点没有这些表项。QoS 管理流量优先级，MM0 回执属于资源申请，两者不能等同。原厂 [配置 QoS 前会临时申请依赖，再释放](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/interconnect/qcom/icc-rpmh.c#L258)，degdag [通用初始化](../build/phb110-stock831-crosscheck-20261213/degdag/drivers/interconnect/qcom/icc-rpmh.c#L204) 的时序不同。源码表值相同无法证明真机寄存器相同。建议先查初始化日志与安全可读的状态，暂不把 QoS 改动混入 G。

## 2　原厂 .831 到底做了什么

对照一加官方 [平台内核 71aa060e](https://github.com/OnePlusOSS/android_kernel_oneplus_sm8550/commit/71aa060ec9aa99352406edf9298099367b56b864) 和 [驱动及设备树 57664e71](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/commit/57664e711cd1e284f91fe907feb45db790d8e452)。下列本地链接均指向按上述提交取出的源文件。

1. **开机交接有两层。** [原厂 ICC](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/interconnect/qcom/icc-rpmh.c#L449) 注册节点时先用空操作和初始带宽为零的回调，另由 [BCM 初始化](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/interconnect/qcom/icc-rpmh.c#L242) 主动申请保活资源。普通 [MM0 有 keepalive_early，MM1 无此标记](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/interconnect/qcom/kalama.c#L2138)。初始化阶段 [三个请求集合的 X/Y 都设为 16000](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/interconnect/qcom/bcm-voter.c#L103)。[同步时](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/interconnect/qcom/icc-rpmh.c#L570)清理初始状态，只重提标为保活或早期保活的资源。MM1 可能因 QoS 初始化和视频客户端单独变化。主线 [ICC 注册](../build/phb110-stock831-crosscheck-20261213/qing-base/drivers/interconnect/core.c#L1080)在缺少 get_bw 时使用 INT_MAX，[同步](../build/phb110-stock831-crosscheck-20261213/qing-base/drivers/interconnect/core.c#L1218)逐节点清空和重算。因此，主线相邻两笔撤回请求不能直接代表原厂同步过程。
2. **显示驱动还要接住开机画面。** [MSM 初始化](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/display-drivers/msm/msm_drv.c#L872)取得运行时电源引用，申请开机画面的 [3 GB/s 平均与峰值配额](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/display-drivers/msm/sde_power_handle.h#L17)。存在符合条件的连续开机画面时，[初始化结束仍保留引用](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/display-drivers/msm/sde/sde_kms.c#L2411)，在 [画面提交完成](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/display-drivers/msm/sde/sde_kms.c#L1669)且相应显示激活、所有开机画面退出后，[切换配额并释放引用](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/display-drivers/msm/sde/sde_kms.c#L1378)。仅复制 keepalive_early 仍允许同步时归零，首次带宽请求成功也不能代替画面交接完成。
3. **恢复存在两类路径。** [普通电源启用路径](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/display-drivers/msm/sde_power_handle.c#L877) 先按各数据段申请配额，再开供电、申请寄存器访问、更新 RSC、开时钟。关闭时先更新 RSC、关时钟、撤寄存器请求、释放供电引用，最后倒序撤各数据段。另有 [显示专用 RSC](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/proprietary/display-devicetree/display/kalama-sde.dtsi#L171) 和 [独立的 MM0 投票端](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/interconnect/qcom/kalama.c#L2260)。[可用时优先选择显示 RSC](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/display-drivers/msm/sde/sde_core_perf.c#L1442)，[动态更新](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/display-drivers/msm/sde_rsc.c#L1079)可等待命令槽并写入休眠与唤醒集合。主系统的一笔撤回不足以说明所有投票端都已空闲。专用 RSC 的 active-only 标签也不能套到普通显示数据路径。
4. **两种失败有区别。** 原厂在硬件自动管理模式下，可能在[提交前拒绝活动请求](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/soc/qcom/rpmh.c#L87)并返回 -EBUSY。[投票代码](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/interconnect/qcom/bcm-voter.c#L364)允许该分支继续处理唤醒集合。D 的 [0x50030 命令已发出但完成位缺失](../build/mm-lab-20261213/attended-D/relay.log#L324)，对应另一条路径。原厂 [活动批次超时](../build/phb110-stock831-crosscheck-20261213/op-kernel/drivers/soc/qcom/rpmh.c#L480)会触发严重内核错误。不要把已提交的 -110 当作未提交的 -EBUSY 处理，也不要移除错误传播或在途保护。
5. **视频需独立验证。** [Iris3 上电](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/video-driver/driver/variant/iris3/src/msm_vidc_iris3.c#L744)先申请总线资源，成功后才给控制器和硬件上电。[关闭时撤回](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/video-driver/driver/variant/iris3/src/msm_vidc_iris3.c#L681)。登录页没有视频活动时，不能用显示唤醒成功代表视频首开通过。

## 3　离线回放和实机证据

[实机存档设备树](../build/black-screen-20261210/stock-831-display.dts#L9687)与 [GitHub 设备树](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/proprietary/display-devicetree/display/kalama-sde.dtsi#L217)的三项峰值参数一致，均为 2500000、0、800000 kB/s。[驱动解析](../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom/opensource/display-drivers/msm/sde_power_handle.c#L487)转换为字节每秒。普通启用时，显示到缓存请求 2.5 GB/s、缓存到内存请求 0.8 GB/s。主线 mdp0-mem 将两段连为一条，首次请求为 0.4 GB/s。**把整条路径直接调到 2.5 GB/s 会连带改变其他资源，不能复现原厂分段行为。**

[回放程序](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/phb110-stock831-crosscheck-20261213/verify.py)分别从原厂与主线抽取 qcom_icc_aggregate、bcm_div、bcm_aggregate 和 tcs_cmd_gen，使用各自的标签和命令宏、[实机命令表](../build/rpmh-field-20261207/stock-rpmh-command-database.txt#L71)与节点参数，交叉编译后在 QEMU ARM64 用户态运行。以下只计算普通 MM0 单独位于同组末尾、没有其他消费者和初始节点下限时的数值，不代表实际下发顺序。初始保活单独按原厂初始化标志运行。

| 模型输入 | MM0 活动命令 |
|---|---|
| 原厂初始化保活开启 | 0x6fa03e80 |
| 退出早期保活，仍有开机画面配额 | 0x61c10e08 |
| 退出早期保活，无显示需求 | 0x40000000 |
| 主线首次 0.4 GB/s 峰值 | 0x600001df |
| 原厂普通显示前段 2.5 GB/s 峰值 | 0x60000bb2 |

两版驱动对相同的运行时 MM0 输入得到相同命令。未模拟电压、硬件低功耗转换、其他请求者和确认。原厂各值是模型预测。[D/E 现场对照](../build/mm-lab-20261213/compare-DE.log)的唤醒请求同为 0x600001df。D 空闲时撤回为 0x40000000 且已确认，唤醒缺完成位。E 空闲时保留 0x60004001，唤醒约 44.85 微秒收到确认。可见 0x600001df 能被接受，无法用命令字本身解释故障，仍需区分关闭之前和之后的状态。

## 4　建议的验证顺序

- 把启动交接与运行时恢复分开。启动记录同步入口、MDSS 探测的临时撤回、首帧、交接结束和视频首次使用。[A 记录](phb110-mm-lab-2026-12-13.md#L14)中首次申请后、首帧前仍有两次主动撤回。
- 保留 F/F1 系列为非零对照。沿用原会话的现场要求，G 首先只验证撤回顺序。记录启动保护已结束、CN1 实际归零与批次结果、MM0 真实撤回及完成、挂起计数、首次恢复命令和确认、实屏、存储。若没有真实撤回，单列为未覆盖。G 保持控制器活跃时的开机成功不能作为结果。
- 如果 G 仍失败，先离线比较整条路径和分段路径在相同数值下的命令分组，再单独比较峰值差异。保持其他变量一致。关注 MM0 同批的 SH0/SH1 等共享资源以及各路完成位。[旧回放](../build/phb110-mm-research-20261213/spread.log)显示分段后仍可能与 CPU 共享地址。独立 RSC、供电引用、QoS 和视频首次打开需各自验证。无需由此推断必须换底包。

[71 份源文件及提交、Git 对象和 SHA-256 清单](../build/phb110-stock831-crosscheck-20261213/sources.tsv) · [核验输出](../build/phb110-stock831-crosscheck-20261213/verify.log) · [下载脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/phb110-stock831-crosscheck-20261213/fetch.py)。在 WSL 的仓库根目录执行 `(cd build/phb110-stock831-crosscheck-20261213 && python3 verify.py)` 可离线复核。需要 aarch64-linux-gnu-gcc、qemu-aarch64-static 和原始项目日志。
