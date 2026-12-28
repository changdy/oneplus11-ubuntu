# PHB110 国行底包对 Ubuntu 的影响

2026-12-26 离线对比 PHB110_15.0.0.831(CN01) 与 PHB110_16.0.5.1301(CN01)。保留 831 基线。本轮没有启动手机、构建或刷写。未用相同 Ubuntu 在两个完整底包上做真机对照。

## 复核方法

本机 build/host/PHB110-15.0.0.831-ota/ 与 build/gh-cos16-20261226-01/ 下各取 payload-metadata.bin 和 metadata.sig，以前者 phone-ota-public.pem 分别做 SHA-256 验签，均通过。跳过 CrAU v2 的 24 字节头，按 update_metadata.proto 读取 DeltaArchiveManifest.partitions 的 partition_name 和 new_partition_info.size/hash。两边各 47 项，名称相同，44 项目标 SHA-256 不同。下表为目标镜像字节数，不代表 GPT 容量。未重新下载整包或逐分区提取。差异可能只涉及签名、填充或封装。

## 实际影响与验证边界

- xbl、xbl_config、abl、uefi、tz 等随底包变化。优先观察冷启动、正常重启和引导阶段交接。不能认定能修复 [Fastboot 返回时卡住](reboot-stress-2026-12-26.md)。aop、aop_config、cpucp、devcfg、shrm 有差异，需回归休眠、唤醒、空闲功耗与持续负载。未证实调度或功耗策略改变。
- modem 内的 [ADSP 组](validation.md#coloros-16-兼容性复验) 61 文件中 48 个不同，单独的 dsp 分区相同。按 [构建方式](firmware.md)，Ubuntu 自带固件，需要单独核实实际加载版本。优先用同配置成套 RAM 探针对比认证、音频、PMIC GLINK、Type-C 角色切换和 OTG 枚举。QEMU 结果仅覆盖探针流程。
- modem 和 bluetooth 有差异。核对 Linux 实际使用的 MPSS、运营商配置、蓝牙及 Wi-Fi 文件来源，避免混用。对比同卡同地 LTE/NR 绑定 HTTPS、通话双方接通和短信送达。[历史结果](cellular.md)。不能将第三方 A15 固件对比计数套到本次两版。
- [hyp 深入比对](kvm-el2-2026-12-11.md) 显示差异仅在签名区域，两个版本均无 pvmfw。未发现新的虚拟化能力。
- Android boot、dtbo、vendor、odm、*_dlkm 等发生变化，不会自动更新本项目内核、设备树或用户态相机栈。屏幕、GPU、相机、触控、指纹需独立验证。整包包含 boot，直接覆盖当前 Ubuntu 启动镜像会影响开机。整包测试需另行授权和恢复计划。

## 签名清单对比

分区 | COS15 字节 | COS16 字节 | SHA-256
--- | ---: | ---: | ---
abl | 270336 | 270336 | 不同
aop | 282624 | 282624 | 不同
aop_config | 16384 | 16384 | 不同
bluetooth | 1175552 | 1175552 | 不同
boot | 201326592 | 201326592 | 不同
cpucp | 192512 | 192512 | 不同
devcfg | 57344 | 57344 | 不同
dsp | 67108864 | 67108864 | 相同
dtbo | 25165824 | 25165824 | 不同
engineering_cdt | 1048576 | 1048576 | 不同
featenabler | 98304 | 98304 | 不同
hyp | 1654784 | 1654784 | 不同
imagefv | 77824 | 77824 | 不同
init_boot | 8388608 | 8388608 | 不同
keymaster | 413696 | 413696 | 不同
modem | 307261440 | 310325248 | 不同
my_bigball | 335872 | 335872 | 不同
my_carrier | 335872 | 335872 | 不同
my_engineering | 335872 | 335872 | 不同
my_heytap | 335872 | 335872 | 不同
my_manifest | 610304 | 737280 | 不同
my_product | 1289572352 | 1426010112 | 不同
my_region | 2154496 | 3321856 | 不同
my_stock | 3850440704 | 4505309184 | 不同
odm | 1486577664 | 1577885696 | 不同
oplus_sec | 851968 | 851968 | 相同
oplusstanvbk | 860160 | 860160 | 不同
product | 8130560 | 9203712 | 不同
qupfw | 57344 | 57344 | 不同
recovery | 104857600 | 104857600 | 不同
shrm | 65536 | 65536 | 不同
splash | 331776 | 331776 | 相同
system | 818487296 | 989229056 | 不同
system_dlkm | 425984 | 425984 | 不同
system_ext | 920190976 | 918540288 | 不同
tz | 3973120 | 3973120 | 不同
uefi | 3153920 | 3153920 | 不同
uefisecapp | 180224 | 180224 | 不同
vbmeta | 12288 | 12288 | 不同
vbmeta_system | 8192 | 8192 | 不同
vbmeta_vendor | 4096 | 4096 | 不同
vendor | 708861952 | 710836224 | 不同
vendor_boot | 201326592 | 201326592 | 不同
vendor_dlkm | 168951808 | 173043712 | 不同
xbl | 1208320 | 1208320 | 不同
xbl_config | 192512 | 196608 | 不同
xbl_ramdump | 868352 | 872448 | 不同
