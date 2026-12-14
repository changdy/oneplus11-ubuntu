# PHB110 试验源码存档

本目录随分支 `archive/phb110-lab-20261214` 保存。目录结构沿用建档机 `build/` 下的相对路径，便于找到同轮测试输入。主线构建未引用这些副本。试机结果按[项目档案](../docs/archive.md)和专题记录核对。

| 目录 | 内容 |
| --- | --- |
| `htp-diagnostic-20261211/android-compat/immich-ort/` | HTP 模型变体、数值对照、常驻服务和离线接口测试。需要另备模型、SDK 和兼容环境。 |
| `mm-recovery-20261212/`、`mm-recovery-20261213/`、`mm-lab-20261213/` | GPU 与 USB 错误处理候选、重启和亮灭屏日志检查。 |
| `phb110-boot-review-20261213/`、`phb110-mm-research-20261213/`、`phb110-stock831-crosscheck-20261213/` | 互连驱动函数回放、原厂代码对照及核验。依赖本机日志、`sources.tsv` 和 Linux 编译目录。 |
| `voice-*`、`sms-*` | IMS 拨号与试机打包、D-Bus 和音频回归、Chatty 超时补丁及收件测试。 |
| `coordination-20261211/`、`iris-udev-d2-20261212/`、`kvm-el2-20261211/` | Docker 网桥与防火墙验证、Iris 事件和 KVM 测试环境。 |
| `hardware-peripherals-20261205/`、`hall-check-20261214/` | 相机、传感器、手电筒、拨杆、振动和 NFC 的测试代码。MXM1120 源码可按提取脚本从参考仓库恢复。 |
| `antigravity-monitor-*`、`freeze-*`、`rpmh-*`、`regression-*`、`mm-display-*` | 启动监测、面板、供电和互连、模块回归及故障注入。 |
| `f11-usb-*`、`usb-diag-*` | F1.1 加 USB 的安装模板、策略检查、枚举和回传试验。 |
| `phb110-*-20261214/` | 定位板级核对、光感、蜂窝重连、VoLTE、短信和限充的试验版本。 |

本分支的 `scripts/`、`patches/`、`config/` 还包含当时工作树中的定位、短信、通话、Iris 与 RAM 试机改动。不同日期的候选依赖不同内核和 ModemManager 包，不能作为一套交付物安装。

离线单元测试可从仓库根目录运行，不接手机。

```bash
python3 -B scripts/probes/test-salami-gnss.py
python3 -B scripts/probes/test-compare-salami-gnss.py
python3 -B scripts/probes/test-salami-smsc.py
python3 -B scripts/probes/test-watch-salami-call.py
```

部分历史脚本按自身所在目录查找日志和二进制文件，部分会生成新产物。复跑前在独立工作目录中按原目录结构放入所需输入，核对脚本的工作目录和输出位置。不得把模型、厂商库、设备备份或个人日志加入本目录。

## 离线复核与使用限制

2026-12-14 新增 283 个文件。按需在隔离副本的 `build/` 对应路径放好当轮材料。先检查会写入的文件、设备操作和绝对路径。部分脚本能使手机重启、改变运行状态、拨号或发短信，请勿批量执行。

- 双批次重启检查已解除对现场控制程序的导入。用独立验证过的起始开机标识设置 `SALAMI_AUDIT_ENTRY_ID`，单批次脚本写出 `verified.csv`，汇总脚本写出 `all-15.csv`。原始 `SHA256SUMS` 校验的是当轮文件，须单独保留这些原件。
- 现场鉴权、USB IPv6 地址、上次开机标识、解密身份路径改由环境提供，分别使用 `SALAMI_SSH_PASS`、`SALAMI_USB_IPV6`、`SALAMI_TRIAL_PREVIOUS_BOOT_ID`、`SALAMI_RECOVERY_IDENTITY`。测试标识和测试号码使用示例值。
- `f11-usb-20261214-1031/policy-test.py` 的合并内核摘要以 `6e8c5b38` 开头。12 月 13 日的系列实测属于摘要以 `40bb91da` 开头的版本，请用[主线策略测试](../scripts/probes/test-phb110-mdss-idle.py)回放。保留两份测试各自的版本检查。
