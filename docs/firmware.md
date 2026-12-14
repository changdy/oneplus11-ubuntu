# 原厂固件提取与 ADSP 启动

本页记录 COS15 831 原厂固件的来源与 USB-C 主机模式的验证。内置 Ubuntu 的 SIM、LTE 和 5G 接续流程见 [COS15 蜂窝数据](cellular.md)。

一加 11 的 USB-C 主机供电由 ADSP 和 PMIC GLINK 控制，USB 角色由 UCSI 设置。从外置根文件系统启动时，这组依赖需要在挂载根文件系统之前就绪。

已从 OPPO 更新服务器上的 `PHB110_15.0.0.831(CN01)` 更新包提取 ADSP 固件。提取过程使用这台手机的 OTA 公钥证书验证 payload 元数据签名，并校验每个数据块和生成的分区镜像。重建的 `modem.img` SHA-256 为 `ae9c2fef1df72e46a3a9ead3eda34ee9d1a7333787bfa21f829b4c13bbc21bb1`。本机现有提取目录为 `build/host/PHB110-15.0.0.831-ota`，含 61 个 ADSP 文件及对应清单。

## 构建和验收

### 831 完整 OTA 校验

已从 OPPO 服务器取得项目号 22811 的官方完整 A/B OTA。ZIP 长 7,363,567,119 字节，SHA-256 为 `251d40f4f15f94d00b1cdde12566ad739718757384ad6a127b51e1676600fe72`。本机文件为 `build/cos15-recovery-and-ufs-20261205/PHB110_15.0.0.831_CN01.zip`，同目录的 `OTA-SHA256SUMS` 和 `full-ota-verified.txt` 记录校验结果。[官方完整包](https://component-ota-afs.coloros.com/component-ota/25/06/20/cd0afbfefd724621b19e03817d0a1f8f.zip)

使用从本机原厂 Android 读取的 OTA 信任证书验证 ZIP 整包签名、payload 元数据和完整 payload 签名。逐项检查 ZIP 成员 CRC、payload 哈希，以及构建指纹和项目号。签名清单含 47 个分区，均无旧分区依赖信息。实际按更新操作重建的 `boot`、`init_boot`、`vendor_boot`、`dtbo`、`vbmeta` 五个镜像，其官方覆盖范围与 A 槽归档逐字节一致。此次验证覆盖可从包中重建的原厂镜像；Bootloader 无法进入时的 EDL 恢复路径尚未经实测。

### 构建 ADSP 探针

在 Linux 构建主机上按 README 配置 BusyBox 和构建环境，给 `SALAMI_ADSP_FIRMWARE_DIR` 传入含 `adsp/` 和 `ADSP-SHA256SUMS` 的提取目录。

```bash
export SALAMI_ADSP_FIRMWARE_DIR="$(pwd)/build/host/PHB110-15.0.0.831-ota"
bash scripts/build.sh probe "$HOME/salami-probe-adsp"
sudo --preserve-env=SALAMI_ADSP_FIRMWARE_DIR,SALAMI_ARM64_BUSYBOX,SALAMI_PASSWORD_HASH_FILE \
    bash scripts/build.sh phosh "$HOME/salami-phosh-adsp"
```

构建逐文件比对固件清单，把 ADSP 镜像、ADSP DTB 和两组分段放进 initramfs 中设备树指定的固件目录。内核内置 PAS、GLINK、QRTR、PD Mapper、UCSI 和 Type-C 驱动。Phosh 根文件系统随内核包带上同一份 ADSP 文件，供切根后的驱动请求使用。两种构建的编号和内核版本均带 `adsp` 后缀，产物清单记录固件校验值。默认仍可构建无 ADSP 固件的镜像。带原厂固件的镜像和根文件系统放在本机受控目录。

首次真机验收使用带 ADSP 的 RAM 探针，安排现场人员在旁。先核对手机型号、底包、解锁状态、A/B 槽和镜像 SHA-256，再执行 `fastboot boot`。保持 PC 线连接时，通过 NCM 读取 `build-id.txt`、`dmesg.txt` 和 `usb-state.txt`，检查 ADSP 是否进入 `running`、PMIC GLINK 通道是否出现、Type-C 端口是否注册。

在 180 秒计时内换上无外部供电的 OTG 测试盘，等手机枚举，再接回 PC。通过 `http://192.168.77.2:8080/usb-events.txt` 核对 Type-C 供电角色转为 `source`、数据角色转为 `host` 以及 USB 盘和分区出现的顺序。该日志保存在 RAM，重启前下载。确认手机从原槽进入 Android 后，再安排 Phosh 外置根测试。遇到早期卡死时，由现场人员用机身按键强制重启。回到 Fastboot 时执行普通重启，启动后通过 ADB 检查原槽和 `sys.boot_completed=1`。

换插前先保存一份 PC 侧日志。虚拟控制器在销毁并重建后复现过 NCM 重新注册失败，真机接回 PC 后能否找回 RAM 日志需要单独记录。进入完整 Ubuntu 后，关机还可从外置盘取回上一次的系统和内核日志。[离线日志验证](validation.md#复验内置盘保护和外置盘日志)

Windows 电脑可以提前启动日志采集。脚本核对探针构建编号，记录 USB 请求中断和恢复的时间，分别保留每次新连接收到的第一份日志，并随时更新 `latest`。

```powershell
pwsh -File scripts/capture-probe-logs.ps1 `
    -BuildIdFile build/probe-adsp-20261203T123112Z/build-id.txt `
    -OutputDirectory build/field-probe-cos15-01
```

带 ADSP 的 RAM 探针也可以把一次日志快照存到预先准备的诊断 U 盘。先在电脑上核实外置介质，准备一个 GPT 分区名为 `salami_probe_logs` 的 ext4 分区，在文件系统根目录创建 `.salami-probe-logs`，内容为一行 `salami-probe-logs-v1`，末尾保留换行。探针启动时先保持 PC 线连接，进入预定的供电和枚举测试时换上诊断盘。

探针只检查 USB 总线上的同名分区，先以 `ro,noload` 挂载并验证标记。通过后把构建编号、内核消息和 USB 状态写入新建的 `salami-probe.*` 目录，写完 `complete` 标记并卸载。等探针退出后，把诊断盘接到电脑即可查看文件。Phosh 的外置根仍用单独的 `salami_phosh_usb` 分区名。

也可以用一支 U 盘依次测试两版探针和完整 Ubuntu。已验证的合并镜像在同一 GPT 中包含这两个分区，探针写入第二个分区，完整系统从第一个分区启动。两轮探针日志以各自目录里的 `build-id.txt` 区分。[合并盘的镜像位置和验证记录](validation.md#已准备的上机测试盘)

## 下一轮临时启动

12 月 4 日的 UCSI 真机复测已确认 DWC3 主机初始化成功，未见下游设备枚举。接续使用 [OTG VBUS 对照探针](#otg-vbus-对照探针)。

1. 先用带 ColorOS 15 固件的 RAM 探针，记录电脑线接着时的 ADSP 状态。换上由手机供电的 OTG 诊断盘，再接回电脑线并检查 USB 日志是否恢复。通过电脑取回或从诊断盘读取 USB 事件日志，以测试盘和分区出现作为枚举通过的依据。回到 Android 后核对槽位和开机状态。
2. 比较 ColorOS 16 固件时，用已校验的 `build/probe-adsp-cos16-20261203T124813Z/boot-ramprobe.img` 临时启动。Windows 采集脚本对应使用该目录的 `build-id.txt` 和新的日志输出目录。使用同一套内核配置、线材和测试盘，记录 ADSP 能否启动、能否供电认盘，以及 Android 回退结果。复建时给 `SALAMI_ADSP_FIRMWARE_DIR` 传入 `build/host/PHB110-16.0.5.1301-ota`，使用 `probe` 配置。
3. 用[无线 RAM 探针](#无线-ram-探针)单独检查 Wi-Fi 和蓝牙。保持电脑线连接，通过 USB NCM 取回 `radio-state.txt` 和 `dmesg.txt`，在这轮结束后确认 Android 从原槽启动。
4. 认盘通过后，用匹配 ColorOS 15 固件的 Phosh 镜像和同构建 rootfs 测试外置盘启动。现场检查 Phrog 登录界面、亮度、触摸和软键盘输入。会话能登录后，用测试热点确认 Wi-Fi 扫描、连接和数据传输，用蓝牙外设确认发现、配对和实际使用。接着检查外放和充电，再关机拔盘并从原槽启动 Android。

## USB 运行时电源管理对照探针

ColorOS 15 的真机对照中，同一个 OTG 转接头和 U 盘在原厂系统能枚举。在 Linux RAM 探针中，带盘换接的一轮注册了 xHCI 根总线，未记录到 U 盘枚举。先接空转接头的一轮出现 `HS-PHY not in L2`。该警告来自 Qualcomm DWC3 驱动的低功耗路径，单凭这条消息无法判定认盘失败的原因。[真机日志记录](validation.md#12-月-4-日-coloros-15-adsp-与-otg-首轮真机验收)

在现有 ColorOS 15 ADSP 构建环境中，设置 `SALAMI_PROBE_USB_KEEP_AWAKE=1`，通过 `scripts/build.sh probe` 构建到新输出目录。构建编号带 `usb-keep-awake`。该版探针在 Salami 的 DWC3 控制器绑定后写入 `power/control=on`，读回策略和运行状态，并在原有 USB 日志中记录累计挂起时间、Type-C 插入方向、USB 设备 ID 和速率。

用同一个转接头和 U 盘，保持与首轮相同的连接方式。先通过电脑取证，确认 DWC3 报告 `control=on status=active`，再将带 U 盘的 OTG 转接头一次插入手机。检查手机是否切到 `host/source`、USB 设备是否枚举，以及两个 GPT 分区是否出现。接回电脑后核对日志，并在探针退出后确认原槽 ColorOS 完成开机。

## UCSI 日志探针

在 ColorOS 15 ADSP 构建环境中，设置 `SALAMI_PROBE_UCSI_LOG=1` 并使用 `scripts/build.sh probe`。本轮复测沿用默认运行时电源策略，使用同一转接头和 U 盘。构建标记包含 `ucsi-log`，相关内核消息以 `salami-ucsi:` 开头。

1. 保持电脑线连接，先保存探针构建编号、PMIC GLINK 的 UCSI 注册日志和初始连接器状态。
2. 将带 U 盘的 OTG 转接头一次接入手机，随后接回电脑。从日志核对 GLINK 通知及 CCI 连接器编号、连接变化是否进入 UCSI、`GET_CONNECTOR_STATUS` 的连接和供电方向，以及 USB 主机请求和 DWC3 主机初始化的返回结果。
3. 如果日志显示 USB 大容量存储设备和两个 GPT 分区出现，核对诊断分区的日志和原槽 ColorOS 回退，再进行 Ubuntu 外置启动。

## OTG VBUS 对照探针

在 ColorOS 15 ADSP 构建环境中设置 `SALAMI_PROBE_OTG_VBUS_LOG=1`，用 `scripts/build.sh probe` 在新目录构建。该选项将 `qcom_battmgr` 内置并启用 UCSI 日志。PMIC GLINK 上的一加 SM8550 OTG 通知继续驱动原有供电路径，`salami-otg-vbus:` 日志记录电源通知订阅、AP 控制请求、OTG 启停通知和对应的 VBUS 请求结果。

1. 保持电脑线连接，先核对 UCSI、`SM8550 battery manager bound`、`power notifications result=0` 和 `AP control enable=1 result=0`。
2. 用同一个转接头和 U 盘，按原来的插头方向接入手机。换回电脑线后，核对 `OTG notification enable=1`、`VBUS request enable=1 result=0`、主机初始化、USB 设备枚举和两个 GPT 分区。请求返回值反映固件响应，端口实际供电还需结合枚举结果或实测。
3. 核对拔出时的关闭请求和原槽 ColorOS 回退。用通过实机认盘的启动配置准备匹配的 Phosh 启动镜像，再验证外置根和登录。

## 无线 RAM 探针

可以单独构建带 WCN7850 无线驱动的探针。设置 `SALAMI_PROBE_RADIO_FIRMWARE_DIR` 指向已准备好的同一套 Phosh 根文件系统的 `usr/lib/firmware`，并沿用本机 ColorOS 15 的 `SALAMI_ADSP_FIRMWARE_DIR`。然后用 `scripts/build.sh probe` 和新的输出目录构建。在 x86-64 Ubuntu 构建主机还需安装 `libc6-dev-arm64-cross`，用于静态链接蓝牙检查程序。

构建内置 ath12k、PCIe PHY、MHI、无线供电和 Qualcomm 蓝牙 UART 驱动。initramfs 使用 Phosh 已选定的 Wi-Fi 和蓝牙固件，以及为 Salami 准备的 Wi-Fi 板级文件。`RADIO-SHA256SUMS` 记录这些文件的校验值。构建编号和内核版本带 `adsp-radio` 后缀。

首次上机沿用临时启动和回退流程。无线初始化测试可以独立进行，只需保持电脑线连接，通过探针 HTTP 端口或采集脚本取回 `radio-state.txt` 与 `dmesg.txt`。前者区分 Wi-Fi PCI 枚举、驱动绑定和无线网卡注册，也记录蓝牙控制器是否完成上电。后者可核对固件加载、板型和错误。探针使用 180 秒回退计时。Wi-Fi 扫描、联网和蓝牙配对仍在后续功能测试中确认。

## 复现提取

从这台设备的安卓系统执行 `adb pull /system/etc/security/otacerts.zip`，将证书放到 Linux 或 WSL 的工作目录中，命名为 `phone-otacerts.zip`。需要 `curl`、`openssl`、`protobuf-compiler`、`python3-protobuf` 和 `mtools`。

在仓库根目录执行。

```bash
work="$(pwd)/build/firmware-cos15"
mkdir -p "$work"
test -s "$work/phone-otacerts.zip"
set -o pipefail
curl -fsSL 'https://android.googlesource.com/platform/system/update_engine/+/dc84c2552b2d4cf00d2a843cb1c091d99d0499f1/update_metadata.proto?format=TEXT' |
    base64 -d > "$work/update_metadata.proto"
(
    cd "$work"
    printf '%s  %s\n' 09da1556e3edb9197ca88103b22ea07230a634c004605d4aa1efee6a6ed6e60d update_metadata.proto |
        sha256sum -c -
    protoc --python_out=. update_metadata.proto
)
PYTHONPATH="$work" python3 -B scripts/extract-stock-modem.py "$work"
mkdir "$work/adsp"
mcopy -i "$work/modem.img" \
    '::/image/adsp.mdt' '::/image/adsp.b*' \
    '::/image/adsp_dtb.mdt' '::/image/adsp_dtb.b*' "$work/adsp/"
(cd "$work" && sha256sum adsp/* > ADSP-SHA256SUMS)
```

## CDSP 固件

PHB110 的设备树为 CDSP PAS 指定 `qcom/sm8550/oneplus/salami/cdsp.mdt` 和同目录的 `cdsp_dtb.mdt`。现用样机可枚举 `cdsp`，初始读取为 `offline`，固件搜索路径下缺少这组文件。

从同一已验签 OTA 重建 `modem.img` 后，在 Linux 构建主机用 `mtools` 提取这两组固件。脚本校验原厂镜像 SHA-256，将两个描述文件与 18 个分段写入指定的新目录，并生成可独立校验的文件清单。

```bash
bash scripts/stage-salami-cdsp-firmware.sh "$work/modem.img" "$work/cdsp-firmware"
(cd "$work/cdsp-firmware" && sha256sum -c CDSP-SHA256SUMS)
```

外置启动候选通过仓库中的打包脚本生成新的早期启动归档。该脚本核对固定版本的 CDSP 清单及全部载荷，保留原归档，并在完成校验后生成新文件。

```bash
bash scripts/pack-salami-cdsp-initramfs.sh "$work/cdsp-firmware" "$work/initramfs/firstboot.cpio" "$work/firstboot-with-cdsp.cpio"
```

已用该脚本重建候选内核，再用配套 USB 根通过 Phosh 拨杆和 NFC 识卡回归。另行核对了已存在的输出、重复固件、损坏载荷、篡改清单和错误归档格式的拒绝行为。[打包检查](../build/peripheral-goal-20261210/pack-salami-cdsp-initramfs-test.log) · [重建内核](../build/peripheral-goal-20261210/cdsp-pack-cli-kernel-build.log) · [ARM64 QEMU 回归](../build/peripheral-goal-20261210/qemu-cdsp-pack-cli-boot-mxm1120.log)

试验镜像将清单中的文件放入 initramfs 的 `lib/firmware/`，保持原有相对目录。实机验收读取 `/sys/class/remoteproc/remoteproc*/{name,firmware,state}` 和内核日志。要求 `cdsp` 进入并保持 `running`，并核对同一次启动中的 ADSP 和 USB 维护连接。ARM64 QEMU 可验证固件打包和通用机器的回退路径，PAS 鉴权和 CDSP 上电需由 PHB110 验证。

候选 `probe-cos15-cdsp-20261210T160038Z` 已通过 Android v4 镜像 SHA-256 和 AVB 哈希核对。ARM64 QEMU 启动后确认通用设备树跳过 CDSP 观察，约 180 秒后自动重启。独立虚拟机夹具读回并逐个校验了 initramfs 中的 20 个固件文件。实机 CDSP 状态仍待验收。[镜像校验](../build/peripheral-goal-20261210/cdsp-probe/SHA256SUMS) · [启动回退日志](../build/peripheral-goal-20261210/cdsp-probe/qemu.log) · [固件回归](../build/peripheral-goal-20261210/peripheral-regression-qemu.log)

按候选内核的 MDT 加载规则核对实际设备树。CDSP 的 14 个可加载段占用的地址跨度正好是 `0x2000000` 字节，与主保留区相同，其中 13 个有分段文件并已核对长度。CDSP DTB 的单个可加载段占用 `0x200` 字节，位于其独立的 `0x80000` 字节保留区内。[加载范围检查](../build/peripheral-goal-20261210/cdsp-probe/carveout-validation.log)

已启动的 PHB110 也可运行 [CDSP 临时启停探针](../scripts/probe-salami-cdsp-runtime.sh)。把上一步生成的固件目录和探针传到设备上的 `/run`，在独占实机的试验窗口用 `sudo bash /run/probe-salami-cdsp-runtime.sh /run/cdsp-firmware` 运行。探针仅接受匹配的固件清单和初始 `offline` 的 CDSP。观察连续 10 秒后停止 CDSP 并恢复临时固件搜索路径。实体 DSP 是否通过 PAS 鉴权、进入 `running` 仍需实测。

该探针已在 ARM64 QEMU 使用内核真实的固件加载器和 remoteproc sysfs 通过测试。模拟处理器读入候选 `cdsp.mdt` 后维持 `running` 10 秒。退出和模拟启动失败均恢复原固件搜索路径，处理器回到 `offline`。已占用的固件搜索路径和篡改过的固件清单均被拒绝。[已校验的探针包](../build/peripheral-goal-20261210/cdsp-runtime-bundle.tar.gz) · [CDSP 启停回归](../build/peripheral-goal-20261210/cdsp-probe/runtime-qemu.log)

进一步在与样机内核版本相同的 ARM64 QEMU 中，用内核的 `qcom_mdt_read_metadata()` 和 `qcom_mdt_load_no_init()` 验证原厂载荷。两套固件的 PAS 元数据和整个预留区缓冲区均与独立计算的 SHA-256 一致，覆盖拆分文件、重定位地址、零填充和未写区域。主预留区缩短一个字节，或分别缺失 `cdsp.b01`、`cdsp_dtb.b01` 时，加载器都会拒绝启动。恢复原文件后可重新加载，探针退出时恢复搜索路径和 `offline`。QEMU 使用模拟远程处理器，实机 PAS 鉴权和就绪中断仍待验证。[预期哈希](../build/peripheral-goal-20261210/cdsp-probe/mdt-expected.log) · [内核加载回归](../build/peripheral-goal-20261210/cdsp-probe/mdt-kernel-qemu.log)

夜测期间的只读核对显示，样机 CDSP 已绑定 `qcom_q6v5_pas`，仍为 `offline`；ADSP 和基带均为 `running`。样机的两条固件名及主预留区 `0x9c900000 + 0x2000000`、设备树预留区 `0x9e900000 + 0x80000` 与 MDT 回归一致。[样机 PAS 基线](../build/peripheral-goal-20261210/cdsp-live-pas-baseline.log)

实机启动试验可追加 `--require-fastrpc`。样机设备树已为 CDSP 配置 GLINK 和 FastRPC。CDSP 维持 `running` 后，探针要求 CDSP 自己的 RPMsg 端点绑定 FastRPC 驱动，并出现 `/dev/fastrpc-cdsp`。停机后检查端点与设备节点撤下。ARM64 QEMU 使用真实 remoteproc 和模拟 FastRPC 端点，验证了正常出现与撤下、只有 ADSP 端点、停机后仍残留端点三种情况。[设备树基线](../build/peripheral-goal-20261210/cdsp-fastrpc-device-tree.log) · [FastRPC 启停试验包](../build/peripheral-goal-20261210/cdsp-fastrpc-runtime-bundle.tar.gz) · [QEMU 日志](../build/peripheral-goal-20261210/cdsp-probe/mdt-kernel-qemu.log)

12 月 11 日夜测结束后，PHB110 在内置 Ubuntu 中通过 CDSP 实机启停。内核报告 CDSP 上电就绪，`/dev/fastrpc-cdsp` 出现，8 个计算上下文设备加入 IOMMU 组。CDSP 持续运行 10 秒，关停后回到 `offline`，FastRPC 端点撤下，临时固件搜索路径恢复为空。ADSP 和基带在试验前后均为 `running`。随后 08:05 的 USB 断线来自另一会话发出的正常重启请求。FastRPC 任务执行尚未测试。[CDSP 实机日志](../build/peripheral-goal-20261210/cdsp-fastrpc-live-20261211.log) · [正常重启请求](../build/peripheral-goal-20261210/post-cdsp-reboot-request.log)

外置候选 `phosh-hall-nfc-cdsp-usb-20261211T013506Z` 把实机验签并成功启动过的两组 CDSP 固件放入内置 initramfs 和 USB 根文件系统。设备树为现有 PAS 驱动指定 `cdsp.mdt` 和 `cdsp_dtb.mdt`，驱动在启动期间自动请求这两组文件。打包检查逐字节比对了原有 82 个 initramfs 条目，核对了新增 20 个固件项，并确认 Android v4 镜像含该内核、initramfs 和手机设备树。[候选校验清单](../build/peripheral-goal-20261210/hall-nfc-cdsp-phosh-usb/SHA256SUMS) · [早期固件检查](../build/peripheral-goal-20261210/hall-nfc-cdsp-early-firmware-audit.log) · [打包校验](../build/peripheral-goal-20261210/hall-nfc-cdsp-phosh-usb/verify/cdsp-firmware.txt)

ARM64 QEMU 用此候选内核和归档启动到登录入口，并通过拒绝未标记 USB 根和不选用非 USB 根的对照。用同一内核及文件系统测试，MXM1120 和 IST8801 均使 Phosh 显示 `Silent → Quiet → On → Silent`，配套 NFC 命令识别了模拟 ISO 14443-A 卡。组合镜像的实机自动启动仍待验收，验收时核对 CDSP 持续为 `running` 并出现 `/dev/fastrpc-cdsp`。[USB 启动日志](../build/peripheral-goal-20261210/hall-nfc-cdsp-phosh-usb/verify/qemu-systemd.txt) · [MXM1120 回归](../build/peripheral-goal-20261210/qemu-hall-nfc-cdsp-phosh-usb-mxm1120.log) · [IST8801 回归](../build/peripheral-goal-20261210/qemu-hall-nfc-cdsp-phosh-usb-ist8801.log)

### Ubuntu 宿主 HTP 推理

PHB110 的内核报告 SoC ID `519`，QAIRT 识别为 `SM8550`，QNN 型号为 `43`，Hexagon HTP 为 `v73`。高通列出的 SM8550 运行目标为 `aarch64-android`。同为 v73 的 QCS/QCM8550 使用独立型号 `66`，列有 `aarch64-oe-linux-gcc11.2` 和 Android 两种目标。[高通 QAIRT 支持表](https://docs.qualcomm.com/nav/home/QNN_general_overview.html?product=924033590759186372)

12 月 11 日 12:32（北京时间）在内置 Ubuntu 上，用 QAIRT `v2.51.0.260929181845` 的 Linux 后端及同一 SDK 的 AArch64 Stub、Hexagon v73 Skel 做了直接调用。试验使用 COS15 831 的 CDSP 固件和从 `dsp_a` 只读提取的配套 FastRPC shells，CDSP 已运行且 `/dev/fastrpc-cdsp` 已出现。`QnnLog_create` 报 `Unsupported SoC model (SnapdragonModel): 43`，返回 `4000`。省略日志创建后，指定真实型号、v73 和 unsigned PD 的 `QnnDevice_create` 仍返回 `14002`。系统调用日志显示两次均加载了 `libcdsprpc.so.1` 和 `/dev/dma_heap/system`，到失败时尚未打开 CDSP 节点、读取 v73 Skel 或创建用户 PD。此前独立的 CDSP FastRPC 算术测试已通过。试验退出后 CDSP 回到 `offline`，固件搜索路径为空，端点及临时目录已撤下，ADSP、基带和 USB SSH 保持可用。[宿主日志](../build/htp-diagnostic-20261211/host-live.log) · [系统调用记录](../build/htp-diagnostic-20261211/host-live-traces.tgz) · [退出确认](../build/htp-diagnostic-20261211/host-live-cleanup.log)

[宿主 ReLU 探针](../scripts/probe-salami-htp.c)在 ARM64 上从指定的 QNN HTP 库加载 API，要求图执行完成并逐一核对 32 个量化输出。用相同版本的 QAIRT SDK 编译后，可从临时目录调用。`--no-log` 用于单独采集设备创建阶段的错误。

```bash
aarch64-linux-gnu-gcc -std=gnu11 -Wall -Wextra -Werror -O2 \
    -I "$QAIRT_SDK_ROOT/include/QNN" scripts/probe-salami-htp.c -ldl -o probe-salami-htp

sudo bash probe-salami-cdsp-runtime.sh cdsp-firmware --require-fastrpc -- \
    timeout --kill-after=3s 15s env \
    "LD_LIBRARY_PATH=$qairt_libs:$fastrpc_libs" \
    "DSP_LIBRARY_PATH=$v73_skels;$stock_shells" \
    ./probe-salami-htp "$qairt_libs/libQnnHtp.so" htp
```

设备仍由协调窗口安排临时验证。宿主 HTP 通过后，用 [Immich 验收脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/htp-diagnostic-20261211/verify-immich-htp.py)在测试容器中向 `/predict` 提交同一张脸部样图，分别核对 `buffalo_l` 检测和特征提取的 QNN 图分配、实际执行事件、检测结果和 512 维向量。离线 ARM64 容器 CPU 对照返回 HTTP 200、1 张脸和 512 维向量，两个模型各有 125 和 182 条 CPU 执行事件。现有实机结果是两个模型均分配 0 个 QNN 节点，完成的请求由 CPU 执行。[CPU 对照日志](../build/htp-diagnostic-20261211/immich-cpu-control.log)

### Android QAIRT 兼容性试验

官方 `aarch64-android` 的 QAIRT 2.51 `qnn-net-run` 已在隔离的 ARM64 Android 15 Bionic 容器中返回 `v2.51.0.260929181845`。容器从固定摘要的 Android 镜像提取原始 Bionic 和配套系统库，单独执行测试程序，未启动 Android 系统服务。这次离线验证使用只读容器、关闭网络，未映射任何手机设备。[Bionic 装载日志](../build/htp-diagnostic-20261211/android-compat/android-loader.log) · [Android 源镜像](https://github.com/remote-android/redroid-doc/blob/master/README.md)

Android v73 Stub 链接 Bionic 的 `libc.so`、`liblog.so` 和 `libcdsprpc.so`。把原 Ubuntu 用户库放入 Bionic 后，动态装载第一个失败是找不到 glibc 的 `libm.so.6`。以高通 FastRPC `v1.0.10` 针对 Android API 34 重建 `libcdsprpc.so`，保留上游的 `ENABLE_UPSTREAM_DRIVER_INTERFACE` 和 `/dev/fastrpc-cdsp`。在隔离容器中成功装载该库、Android v73 Stub 和 HTP 后端。Bionic 样例、Linux FastRPC 头文件和现用内核 UAPI 的 20 项 ARM64 调用号及字段偏移一致，涵盖 `INVOKE`、`INIT_CREATE`、`GET_DSP_INFO` 和内存映射。[FastRPC 上游 Android 构建说明](https://github.com/qualcomm/fastrpc/blob/development/README.md#steps-to-generate-android-binaries-on-ubuntu-build-machine) · [glibc 对照](../build/htp-diagnostic-20261211/android-compat/glibc-in-android-negative.log) · [Bionic 装载与 ABI 日志](../build/htp-diagnostic-20261211/android-compat/android-offline-verified.log)

同一个量化 ReLU 已编成 Android ARM64 单图探针。无 Snapdragon 硬件的离线容器在读取设备信息时报告 `UNKNOWN_SDM`，HTP 未执行，直接 QAIRT CPU 对照在 `backendCreate` 返回 `1006`。候选保留同版 Android QAIRT 和 v73 Skel，待协调分配约 2 分钟窗口后，在实机暂存目录解包并运行下列命令。入口校验样机、原厂 shell 摘要和测试镜像身份。Docker 只向探针提供非安全 CDSP 节点和系统 DMA heap。退出后释放测试容器、清理临时 shell 和本次导入的镜像，再核对 CDSP、ADSP、基带和固件路径。通过标记为 `PASS htp ReLU, 32 exact outputs`。[Android 真机候选包](../build/htp-diagnostic-20261211/android-compat/android-htp-window.tgz) · [候选 SHA-256](../build/htp-diagnostic-20261211/android-compat/android-htp-window.tgz.sha256)

```bash
stage=$(mktemp -d /tmp/salami-htp.XXXXXXXX)
tar -xzf android-htp-window.tgz -C "$stage"
sudo timeout --kill-after=15s 110s bash "$stage/android-live-window.sh"
```

若 USB 中断，恢复连接后先检查 `remoteproc*/{name,state}` 和 `/sys/module/firmware_class/parameters/path`。只有确认仍在运行的是本轮探针启动的 CDSP 时，才向它的 `state` 写入 `stop`。固件路径仅在仍指向本轮 `/run/salami-cdsp-runtime.*` 目录时用 NUL 清空。最后复核 CDSP 节点撤下、ADSP 和基带 `running`，清理本轮确认归属的暂存目录。

12 月 11 日 12:58，原内置 Ubuntu 上的 Android 兼容候选已在真实 SM8550 识别成功，`QnnLog_create` 返回 0，v73 Stub 动态装载通过。尝试打开 v73 Skel 的 FastRPC 传输时返回 `0x80000580`，`QnnDevice_create` 两次返回 `14001`。单图未执行。所用 FastRPC 头文件将 `0x80000580` 定义为 `AEE_DEFAULT_PROCESS`。随后清理测试镜像和暂存文件，复核 CDSP 回到 `offline`、固件路径恢复、基带和 ADSP 仍运行。下一轮对照使用上游 `cdsprpcd rootpd cdsp` 启动默认监听器，并保留相同的手机固件及 Android QAIRT 单图探针。[QNN 输出](../build/htp-diagnostic-20261211/android-compat/android-live-20261211/probe-stderr.log) · [运行及回退](../build/htp-diagnostic-20261211/android-compat/android-live-20261211/probe.log) · [FastRPC 错误定义](../build/htp-diagnostic-20261211/fastrpc-v1.0.6/inc/AEEStdErr.h) · [上游相邻案例](https://github.com/qualcomm/fastrpc/issues/400)

Root PD 对照包会记录 `cdsprpcd` 是否打开 CDSP 设备描述符，并采集监听器退出前的日志。实机需同时核对监听器日志、Skel 传输结果和 32 个 ReLU 输出。若单图通过，再分别验收 Immich 的人脸检测和特征提取。[对照包](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-htp-rootpd-window.tgz) · [包校验](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-htp-rootpd-window.tgz.sha256)

19:05 到 19:08，冷启动验收后通过固定主机密钥的 LAN SSH 运行对照。默认监听器成功打开 CDSP 节点并完成 `attachguestos`。冷启动缺少系统 DMA heap，首次对照在 Android 探针前停止。加载内核配套 `system_heap` 后，Bionic HTP 到达 v73 Skel 会话，返回 `0x80000416`，对应 `AEE_ERESOURCENOTFOUND`，`QnnDevice_create` 仍返回 `14001`。本次启动期间系统 heap 保持可用。临时容器、镜像和暂存目录已清理，CDSP 回到离线，ADSP、基带和基础服务仍正常。[Root PD 初次运行](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-rootpd-lan73-20261211-190528/probe.log) · [Skel 返回值](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-rootpd-heap-lan73-20261211-190759/probe-stderr.log) · [清理复核](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-rootpd-heap-lan73-20261211-190759/kernel-and-cleanup.log)

19:12 的对照为监听器同时设置两种 SDK 搜索路径变量，并跟踪其文件打开调用。确实看到它读取原厂 `fastrpc_shell_unsigned_3`，此次监听器的跟踪中未观察到对 QNN Skel 的打开，推理进程仍返回 `0x80000416`。已核对 SDK 和 ColorOS 831 的两份 v73 Skel 均声明依赖 `libc++.so.1` 与 `libc++abi.so.1`。下一次取证需观察推理进程的文件请求及 DSP 动态依赖解析，才能区分缺失资源和固件 ABI 问题。[监听器文件跟踪](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-rootpd-trace-lan73-20261211-191209/probe.log) · [本轮 QNN 返回值](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-rootpd-trace-lan73-20261211-191209/probe-stderr.log)

19:21 从该机原厂 `dsp_a` 的 `/cdsp` 目录只读提取上述两份库，以当天固定 SHA-256 校验后放入监听器及 Android 探针的现有查找路径。两份库均校验通过，Skel 会话仍返回 `0x80000416`，单图没有进入执行。试验退出时 CDSP 离线、FastRPC 节点销毁，设备原 boot ID 和服务状态已核对。[原厂运行库对照](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-rootpd-stock-runtime-lan73-20261211-192118/probe.log) · [Skel 会话错误](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-rootpd-stock-runtime-lan73-20261211-192118/probe-stderr.log)

19:33 对 Android 推理进程进行跟踪。`GET_DSP_INFO` 成功，但 `INIT_CREATE` 返回 `0x80000416`。进程按 Android 的标准位置查找 `fastrpc_shell_unsigned_3`，没有访问当时容器中的 `/probe/stock-shells`。19:35 将已核验的原厂文件只读挂载到 `/vendor/dsp/cdsp` 后，QAIRT 2.51 成功创建 v73 unsigned PD、完成图编译并执行，32 个量化 ReLU 输出全部匹配。测试容器退出后，CDSP 恢复离线，固件路径为空，基带、ADSP 和基础服务仍在运行，系统 DMA heap 在本次开机期间保持加载。Immich 的检测和特征提取须另行验收。[失败时的 Android 文件查找](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-client-io-usb-20261211-193305/probe.log) · [真实 HTP 执行](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-vendor-layout-usb-20261211-193455/probe-stderr.log) · [32 个输出与清理结果](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-vendor-layout-usb-20261211-193455/probe.log) · [退出后复核](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-live-vendor-layout-usb-20261211-193455/postflight.log) · [通过的试验包](../build/htp-diagnostic-20261211/android-compat/rootpd-test/android-htp-rootpd-vendor-layout.tgz)

20:04 在恢复健康的内置系统上，经同一个 Bionic/FastRPC 窗口运行 Immich 两个原始 `buffalo_l` v2 模型。ORT Android `1.29.0` 与 Qualcomm QNN EP `2.7.0` 将检测的 121 个节点、识别的 134 个节点全部分配至 HTP，两个模型各有三条 ORT 执行事件和三条 QNN 硬件计时。检测的加速器执行约 20–21 ms，识别约 6.4–7.6 ms。[检测计时](../build/htp-diagnostic-20261211/android-compat/immich-ort/live-usb-20261211-200358/results/detection/qnn.csv) · [识别计时](../build/htp-diagnostic-20261211/android-compat/immich-ort/live-usb-20261211-200358/results/recognition/qnn.csv)

实机输出未通过 CPU 参考门槛。检测原始分数头的最大绝对差为 0.8589，正常阈值下 CPU 找到一张脸，HTP 输出没有保留人脸。识别向量为 512 维，余弦相似度仅 0.03049，低于门槛 0.99。此版只证实两个原始模型均可提交到实际 HTP。生产 Immich 继续使用 CPU。原验收脚本没有匹配本版 CSV 的 `Accelerator (execute) time`，硬件计时取自原始 CSV，数值失败以独立比较及后处理复现为准。退出后内置启动 ID 保持一致，ADSP、基带和基础服务仍在运行，CDSP 回到离线。[数值验收](../build/htp-diagnostic-20261211/android-compat/immich-ort/live-usb-20261211-200358/acceptance.log) · [检测后处理](../build/htp-diagnostic-20261211/android-compat/immich-ort/live-usb-20261211-200358/face-replay.log) · [设备复核](../build/htp-diagnostic-20261211/android-compat/immich-ort/live-usb-20261211-200358/postflight.log)

20:15 的子图对照把偏差定位到包含 `Cast → Transpose → Sub(127.5)` 的 HTP 预处理。该子图对检测及识别的最大绝对差分别约为 232 和 219。CPU 按原始模型的顺序将 uint8 NHWC 转为 float32 NCHW，再按原语义中心化。由此输入的首卷积在 NCHW、NHWC 及等价 MatMul 三种 HTP 对照均吻合 CPU。完整检测及识别的 HTP 分区分别包含 120 和 133 个节点，各记录三条 ORT 与硬件执行事件。检测分数头的最大绝对差为 0.00075445，后处理保留一张脸，框与 CPU 相同，分数差为 0.00003165。用固定裁剪的 512 维识别向量余弦相似度为 0.99999914。以上通过独立模型门槛，Immich 的 `/predict` 仍待接入并用检测后裁剪完成实机端到端验收。设备清理后回到同一启动 ID 和原服务状态。[完整模型和子图对照](../build/htp-diagnostic-20261211/android-compat/immich-ort/diagnostic-usb-20261211-201443/acceptance.log) · [人脸后处理](../build/htp-diagnostic-20261211/android-compat/immich-ort/diagnostic-usb-20261211-201443/face-replay.log) · [测试后复核](../build/htp-diagnostic-20261211/android-compat/immich-ort/diagnostic-usb-20261211-201443/postflight.log) · [诊断包](../build/htp-diagnostic-20261211/android-compat/immich-ort/buffalo-l-v2-qnn-diagnostic/HANDOFF.md)

## 拨杆和 NFC 的 RAM 探针

2026 年 12 月 13 日内置启动镜像的拨杆安装、验证和回退见[内置 Ubuntu 三段拨杆](hall-slider.md)。下面的 RAM 探针和外置系统记录保留各自的测试范围。

`probe-cos15-hall-nfc-20261210T170621Z` 包含 PHB110 的 Hall 与 SN110T 设备树、配套内核模块，以及通过 SHA-256 核对的 ARM64 `neard`。进入 RAM 环境后，探针先观察拨杆，再开始 NFC 轮询。USB 维护端点的 `/hall-nfc.txt` 记录当前阶段，`/hall-slider.txt` 与 `/nfc.txt` 记录各自结果。实物验收需要在拨杆观察窗内操作三档，并在 NFC 观察窗内把 NDEF 标签靠近手机背面。[ARM64 neard 软件包](https://packages.debian.org/sid/arm64/neard/download) · [镜像校验](../build/peripheral-goal-20261210/hall-nfc-probe-checked/SHA256SUMS)

使用候选镜像内的驱动和用户空间文件，在 ARM64 QEMU 对两类模拟 Hall 芯片验证了配对、三档、30/31 阈值和供电引用恢复。SN110T 模拟链路通过了无标签和连续两轮 Type 4 NDEF 读取，各轮均关电、释放标签并卸载模块。原样候选在通用虚拟机跳过 Salami 外设采集，从 `/init` 起约 180 秒后重启。[驱动与 NDEF 回归](../build/peripheral-goal-20261210/hall-nfc-probe-checked/full-transport-qemu.log) · [原样镜像回退](../build/peripheral-goal-20261210/hall-nfc-probe-checked/qemu.log)

原厂 DTBO 的 `qupv3_se9_i2c` 对应上游的 `/soc@0/geniqup@8c0000/i2c@884000`。当前样机已绑定父节点驱动，子控制器仍为 `disabled`，已绑定的 RPMh 稳压器缺少 L1B 和 L2B 的拨杆供电定义。RAM 候选的构建检查核对了父子节点状态、两路供电电压，以及识别节点和四个候选从设备的 phandle。验证方向时从实体上档开始，在观察窗内依次切到中档和下档，再核对记录的 `0 → 1 → 2` 与桌面反馈。[样机只读检查](../build/peripheral-goal-20261210/hall-live-topology-stock-verified.log) · [候选设备树校验](../build/peripheral-goal-20261210/peripheral-dtb-check.log)

完整 Phosh 试验根可通过 `stage-salami-hall-slider.sh` 安装拨杆 service。它在写入前核对三个模块的内核版本。配套设备树含 `hall-identify/hall-clients` 时，service 识别完整的霍尔芯片对，只加载对应的驱动，并检查注册的输入设备确实来自该对芯片。关停 service 会卸载它启用的驱动。候选包对应 `7.3.5-salami-phosh-adsp`，与经验证的试验内核、设备树配套使用。[分发包及设备树](../build/peripheral-goal-20261210/hall-slider-phosh-bundle.tar.gz) · [安装脚本](../scripts/stage-salami-hall-slider.sh)

```bash
sh hall-slider/scripts/stage-salami-hall-slider.sh "$phosh_rootfs" \
    "$(cat hall-slider/kernel-release)" hall-slider/modules
```

在 ARM64 QEMU 的完整 Ubuntu 26.04 Phosh 根文件系统中，分别用 IST8801 和 MXM1120 夹具验证了该 service。两轮都拒绝了错误内核版本，恢复版本后成功识别、启动、停止并再次启动。`fbd-alert-slider` 从已标记的 evdev 读到初始静音档，Phosh 随后显示 `Silent → Quiet → On → Silent`。实机的芯片型号和物理档位方向仍待验收。[IST8801 桌面回归](../build/peripheral-goal-20261210/qemu-hall-service-ist8801-profile.log) · [MXM1120 桌面回归](../build/peripheral-goal-20261210/qemu-hall-service-mxm1120.log)

外置候选 `phosh-hall-usb-20261210T173948Z` 由配套的 Android v4 启动镜像、内核包和外置根文件系统组成，默认启用拨杆服务。该候选的设备树限定到拨杆所需的控制器和供电。标准外置启动回归核对了 USB 根标记、拒绝非 USB 根、启动到 Ubuntu 登录入口，以及归档内的内核包和启动镜像一致。直接解出同一根文件系统再次测试，IST8801 和 MXM1120 均在 Phosh 显示 `Silent → Quiet → On → Silent`。[启动镜像](../build/peripheral-goal-20261210/hall-phosh-usb/boot-phosh-usb.img) · [外置根归档](../build/peripheral-goal-20261210/hall-phosh-usb/rootfs.tar.xz) · [产物校验](../build/peripheral-goal-20261210/hall-phosh-usb/SHA256SUMS) · [外置启动记录](../build/peripheral-goal-20261210/hall-phosh-usb/verify/qemu-systemd.txt) · [IST8801 成品回归](../build/peripheral-goal-20261210/qemu-hall-phosh-usb-ist8801-profile.log) · [MXM1120 成品回归](../build/peripheral-goal-20261210/qemu-hall-phosh-usb-mxm1120.log)

另有适配当前样机内核 `7.3.5-salami-phosh-adsp-rpmh-trial` 的在线拨杆候选。固件命令数据库在样机上列出 `ldob1` 和 `ldob2`。新覆盖在同一个 RSC 下新增只含这两路的独立 RPMh 稳压器节点，由现有驱动注册它们，并在原供应节点已管理其中任一路时拒绝启用。现机的拨杆 I²C 节点缺少 phandle，识别器可通过候选客户端找到总线，原 `i2c-bus` phandle 入口继续兼容。覆盖合并校验确认原供电节点和其他基础设备树节点保持一致。[固件资源实测](../build/peripheral-goal-20261210/hall-runtime-cmd-db.log) · [设备树校验](../build/peripheral-goal-20261210/hall-runtime-build.log) · [在线候选包](../build/peripheral-goal-20261210/hall-runtime-bundle.tar.gz)

ARM64 QEMU 使用同版内核的 RPMh 稳压器代码，模拟固件读写和 I²C 芯片，验证了 IST8801 与 MXM1120 的三档事件、临时 LDO 的启停、探测失败后的恢复和重复 LDO 的拒绝。原供电驱动在这些试验中保持绑定。撤销覆盖时，内核对目标总线的 `status` 和 `clock-frequency` 报告内存保留警告，在线候选用于一次性的诊断。独占样机后可采集一次芯片识别和初始档位。实体档位方向仍需移动拨杆验证。[在线拨杆回归](../build/peripheral-goal-20261210/hall-runtime-hall-qemu.log) · [重复 LDO 对照](../build/peripheral-goal-20261210/hall-runtime-duplicate-qemu.log)

12 月 11 日 PHB110 实机验证了两路 LDO、两个地址的 `0x9c` 识别码、MXM1120 驱动绑定和输入设备。24 秒内始终读到初始 `ABS_SND_PROFILE=1`。撤下驱动后总线恢复为 `disabled`。另外两档的物理位置和切换仍需拨动验证。[拨杆实机日志](../build/peripheral-goal-20261210/hall-nfc-live-20261211.log)

当前 NFC 父节点和 L15B 供电已经注册。针对运行中的 `7.3.5-salami-phosh-adsp-rpmh-trial` 已构建 NFC 在线探针。在独占实机的验证窗口，将候选包解压到 `/run/nfc-runtime`，用 `sudo bash /run/nfc-runtime/probe-salami-nfc-runtime.sh /run/nfc-runtime` 临时启用并观察控制器。设备树覆盖使用绝对目标路径和本地 phandle 修正，编译时省略 `-@`，适配样机没有 `__symbols__` 的设备树。[探针源码](../scripts/probe-salami-nfc-runtime.sh) · [已校验的候选包](../build/peripheral-goal-20261210/nfc-runtime-bundle.tar.gz)

QEMU 已验证覆盖的启用、撤销、绑定期间拒绝卸载、错误供电 phandle 的拒绝、控制器缺席时的回退，以及两轮 SN110T 模拟读卡。内核在撤销覆盖时对原有 `status` 和 `clock-frequency` 属性报告内存保留警告，在线探针用于一次性诊断。真机枚举和实体标签仍待验收。[在线覆盖回归](../build/peripheral-goal-20261210/nfc-runtime-good-qemu.log) · [错误设备树对照](../build/peripheral-goal-20261210/nfc-runtime-bad-qemu.log)

夜测的首次热重启后，USB SSH 只读复核确认样机内核版本和 NFC 三个设备树引用仍匹配候选。NFC 目标总线仍禁用、没有子设备。CDSP 仍为 `offline`，固件名和空的搜索路径覆盖仍符合启停探针的前置条件。[热重启后兼容性检查](../build/peripheral-goal-20261210/runtime-reboot-compatibility.log)

NFC 与拨杆的在线候选共用覆盖启停逻辑。重编 NFC 后复测了正常设备树的启用和撤销、拒绝错误供电引用、控制器缺席后的回退和两轮模拟 Type 4 NDEF 读取。[重编候选包](../build/peripheral-goal-20261210/nfc-runtime-shared-bundle.tar.gz) · [正常回归](../build/peripheral-goal-20261210/nfc-runtime-shared-good-qemu.log) · [错误引用对照](../build/peripheral-goal-20261210/nfc-runtime-shared-bad-qemu.log)

基础识卡可在独占样机时运行 `sudo bash /run/nfc-runtime/probe-salami-nfc-runtime.sh /run/nfc-runtime --identify 20`。该模式启动只面向卡片的轮询，读取 Linux NFC 发现事件，退出时关闭控制器。它可显示 NFC-A 的 NFCID1、NFC-B 的 NFCID0（PUPI）、FeliCa 的 NFCID2（IDm）和 ISO 15693 的 UID。对长度不足的 NFC-B 或 NFC-F 发现信息仍显示协议。识卡阶段不发送 APDU，默认模式仍可使用 `neard` 读取 NDEF。[NFC 内核接口](https://kernel.googlesource.com/pub/scm/linux/kernel/git/stable/linux-stable/+/master/Documentation/networking/nfc.rst) · [NCI 发现信息格式](https://android.googlesource.com/platform/system/nfc/%2B/30545c7bc987336854d040a9be2442b037da7e79/src/nfc/nfc/nfc_ncif.cc#680)

ARM64 QEMU 用实际的 NXP NCI 驱动和模拟控制器，验证了四种标签标识、信息不全的 NFC-B 标签、无卡、并发占用、退出后关闭控制器，以及原 NDEF 读取。现场仍需用实体卡验收天线和收发。[多协议基础识卡试验包](../build/peripheral-goal-20261210/nfc-identify-technologies-runtime-bundle.tar.gz) · [NXP NCI 回归](../build/peripheral-goal-20261210/nfc-identify-technologies-good-qemu.log)

同次 PHB110 实机试验成功注册 `nfc0` 并开始轮询。25 秒内未发现标签，退出后控制器关闭，总线恢复为 `disabled`。[NFC 实机日志](../build/peripheral-goal-20261210/hall-nfc-live-20261211.log)

外置候选 `phosh-hall-nfc-usb-20261211T011256Z` 将拨杆和 SN110T 节点一同编入手机设备树，同时提供配套内核包、USB 根文件系统和 NFC 识卡命令。通过该候选启动后，拨杆服务默认启用，基础识卡可运行 `sudo /usr/local/bin/salami-nfc-identify nfc0 20`。ARM64 QEMU 启动到了候选的登录入口，也验证了根文件系统标记和非 USB 根拒绝行为。在解出的同一根文件系统中，MXM1120 和 IST8801 夹具均驱动 Phosh 显示 `Silent → Quiet → On → Silent`。已安装的 NFC 命令先确认无卡窗口，随后读取模拟 ISO 14443-A 卡的 NFCID1，并关闭控制器。该组合镜像的实体 USB 启动、拨动和读卡仍待验收。[启动镜像](../build/peripheral-goal-20261210/hall-nfc-phosh-usb/boot-phosh-usb.img) · [USB 根归档](../build/peripheral-goal-20261210/hall-nfc-phosh-usb/rootfs.tar.xz) · [产物校验](../build/peripheral-goal-20261210/hall-nfc-phosh-usb/SHA256SUMS) · [MXM1120 回归](../build/peripheral-goal-20261210/qemu-hall-nfc-phosh-usb-final-mxm1120.log) · [IST8801 回归](../build/peripheral-goal-20261210/qemu-hall-nfc-phosh-usb-final-ist8801.log)

ARM64 QEMU 使用真实 NCI 驱动和模拟的 ISO 14443-A 标签，对没有 NDEF 应用和 NDEF 文件为空的两类标签均读到了同一模拟 NFCID1，识卡阶段的 APDU 计数保持不变。无卡超时和中断均确认控制器已关停，第二个进程发现控制器在使用中会退出。已有的默认 NDEF 读取和覆盖回退也通过了回归。样机当前允许加载模块，`neard` 未运行，NFC 总线仍为禁用状态，实体卡验证待交接后进行。[识卡和 NDEF 回归](../build/peripheral-goal-20261210/nfc-identify-qemu.log) · [样机只读基线](../build/peripheral-goal-20261210/nfc-identify-live-baseline.log)

外置候选 `phosh-hall-nfc-cdsp-ndef-usb-20261211T020538Z` 同时包含 CDSP 早期固件、三段拨杆服务和 NFC 读取工具。已保留的 `sudo salami-nfc-identify nfc0 20` 报告卡片标识，`sudo salami-nfc-read-tag nfc0 20` 报告 NDEF 解码状态。两个命令按控制器共用锁，NDEF 读取通过私有 D-Bus 运行，并在退出时释放标签和关停射频。[启动镜像](../build/peripheral-goal-20261210/hall-nfc-cdsp-ndef-phosh-usb/boot-phosh-usb.img) · [USB 根归档](../build/peripheral-goal-20261210/hall-nfc-cdsp-ndef-phosh-usb/rootfs.tar.xz) · [校验清单](../build/peripheral-goal-20261210/hall-nfc-cdsp-ndef-phosh-usb/SHA256SUMS)

ARM64 QEMU 用最终内核和归档完成标准 USB 启动及两种霍尔夹具回归。两轮均验证了并发命令被同一把锁拦住、无卡窗口正常退出、ISO 14443-A 卡标识读回、Type 4 NDEF 读请求与解码，以及两种读取路径退出后射频关闭。组合镜像的实机自动启动、实体三档和实体卡仍待核验。[USB 启动](../build/peripheral-goal-20261210/hall-nfc-cdsp-ndef-phosh-usb/verify/qemu-systemd.txt) · [MXM1120 回归](../build/peripheral-goal-20261210/qemu-hall-nfc-cdsp-ndef-phosh-usb-mxm1120.log) · [IST8801 回归](../build/peripheral-goal-20261210/qemu-hall-nfc-cdsp-ndef-phosh-usb-ist8801.log)

### 保存和重建外置候选

[模块构建](../scripts/peripherals/build-peripheral-modules.sh)从已完成的 Phosh 构建读取内核和模块 ABI。[镜像组装](../scripts/peripherals/build-hall-phosh-usb.sh)在独立挂载命名空间内编译设备树与内核，并生成 Android v4 启动镜像、对应的内核包、USB 根归档和 QEMU 记录。工作目录和输出目录使用 Linux 文件系统。默认组合包含 CDSP、拨杆、NFC 识卡和 NDEF。

在已存在的输入目录中准备这三组本机构建归档及其对应的 SHA-256 清单。

- `cdsp-fastrpc-runtime-bundle.tar.gz` 与 `cdsp-fastrpc-runtime-bundle.tar.gz.sha256` 包含来自已验签 COS15 831 的 CDSP 固件树。
- `nfc-identify-technologies-runtime-bundle.tar.gz` 与 `nfc-identify-technologies-runtime-bundle.tar.gz.sha256` 包含由仓库中的 [NFC 识卡源码](../scripts/probes/nfc-identify.c)构建的 ARM64 工具。
- `nfc-runtime-shared-bundle.tar.gz` 与 `nfc-runtime-shared-bundle.sha256` 包含 NDEF 读取所需的 ARM64 `neard`、私有 D-Bus 配置和运行库。

```bash
sudo bash scripts/peripherals/build-peripheral-modules.sh "$phosh_build" "$inputs/modules"
sudo bash scripts/peripherals/build-hall-phosh-usb.sh "$phosh_build" "$inputs" "$output"
(cd "$output" && sha256sum -c --strict SHA256SUMS)
```

MXM1120 模块源自一加 10 Pro 参考工程的 GPL-2.0-only 文件对象 `3e133216241d887bded566e28b07fc4d74c15c04`。IST8801 模块使用仓库固定的 Salami 参考补丁，并叠加安全解绑和档位映射补丁。

12 月 11 日已完成双夹具回归的候选 `phosh-hall-nfc-cdsp-ndef-usb-20261211T020538Z` 保存在本机 `build/peripheral-goal-20261210/hall-nfc-cdsp-ndef-phosh-usb/`。其关键产物校验如下。

```text
49b23c8da2bb18412c1c72452b897feb9248ce97b847c53bff6fc2310d13adda  boot-phosh-usb.img
3ebee38578f4e5164117fd26a1c32c24e60eefe80f54fa36e084ea2012497c8d  rootfs.tar.xz
699d7b1331f25226aebf4638c9cf7d45c436593ddadffde7693baeae7e43e403  linux-image-7.3.5-salami-phosh-adsp.deb
74f93320df75a5ac905858710b2d438827c236d6832de1572742801f04da8526  salami-peripherals-trial.dtb
```
