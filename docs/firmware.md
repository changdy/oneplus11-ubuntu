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
