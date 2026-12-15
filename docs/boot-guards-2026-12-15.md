# PHB110 启动和备份保护的离线验证

2026-12-15，目标为 PHB110（22811）、COS15 831、Ubuntu 26.04.1 ARM64 和 Linux 7.3.5。全部操作在电脑端完成，未连接手机。保留 [12 月 13 日内置回退组](boot-a-2026-12-13.md)，未更新默认镜像或个人备份。

**暂不安排无人值守试启动。** 旧代码在 QEMU 上会把有搜索权限的 `/sbin/init` 目录当成可执行程序。切根后执行失败，PID 1 退出导致内核崩溃。修复后的内外置测试都在只读检查时拒绝这个目录。尚无证据表明这就是 [12 月 14 日返回内置系统时连接异常](ambient-light.md#回到内置系统时连接异常)的原因。initramfs 的恢复计时器依赖内核和用户态继续运行，无法覆盖早期卡死、硬件无响应或切根后的故障。

## 构建与配套

内置候选 `phb110-boot-checks-20261215/trial2` 基于 12 月 13 日版本。保留原内核补丁、DTB、配置和显示、视频模块，只在独立的 `--guard-trial` 路径替换 initramfs 的启动脚本、根交接脚本和诊断 USB 助手。默认精确重建和已有实验仍从已校验的原始归档取旧模板。旧内置镜像及 F1.1 + NCM 的 initramfs 均与归档逐字节一致。

| 本机产物 | SHA-256 |
| --- | --- |
| 已复现的 12 月 13 日内置启动镜像 | `cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071` |
| 内置候选 `guard-trial/boot.img` | `a45fb2252021014ac32046b615aae788dbb70f6f7211bfb37464c1d44dd11a1a` |
| 内置候选 `guard.cpio` | `5ace25ba0d5d194ed97d67ce2e451f174189577b3bc6dc7f4e4098273f646481` |
| 外置验证镜像 `ext2/artifacts/boot-phosh-usb.img` | `e0c2dff1cb5a383d21233037140d7bf23658479312878f2b8eaeb034410019ac` |
| 外置验证根 `ext2/artifacts/rootfs.tar.xz` | `33f0b8688b63a6abdb75e3676b38e3ada21575708fdc8052e7c482a1a0ee7cdb` |

两份候选的 AVB 哈希校验通过。**现有通话包不能直接配用内置候选。** 12 月 14 日和 15 日的通话包要求 `/sys/kernel/notes` 摘要以 `27ffc442` 开头，候选为 `8ecb83f2`。保留原检查。将来试机前需重新核对内核身份、通话包、拨杆等配套项及回退路径。没有将音频 DSP、NCM 发送逻辑或以下中继器补丁加入内置候选。

外置验证批次为 `phosh-root-checks-20261215T020322Z`。在独立目录用 12 月 10 日归档的 Phosh 构建树及开发根文件系统重打启动包和内核 deb，再将 deb 装入根副本。内核补丁集、配置、导出符号和 DTB 与该归档一致。只验证此次外置根改动，未从软件源全量重建当前工作区的发行镜像。

## 观测结果

| 检查 | 对照与结果 |
| --- | --- |
| [备份](../scripts/capture-userdata-root.sh) | 在独立挂载命名空间使用非递归只读绑定。合成根上交替使用同文件系统及 tmpfs 覆盖，解包后 7 份底层原件一致，运行时挂载未改变。损坏拓扑或显示模块均在输出前拒绝。没有验证个人备份或整机恢复。 |
| [六盘校验](../scripts/initramfs/ufs-trial-init.sh) | 11 组构建与 ARM64 BusyBox 输入检查通过。构建时统一行尾。启动时要求六条完整有序记录，校验六份主表和六份备表。仅在 QEMU 副本移除末行 LF，第六盘正常或备表损坏时均拒绝并关机，六盘覆盖层无写入。 |
| [内置启动](../scripts/probes/test-phb110-lab-boot.py) | 从候选启动镜像提取内核，在六块模拟盘及合成 ext4 根上连续两次通过，写入限于 userdata。第六盘备表损坏、缺 Iris v3 的 `identify`、init 目录及空文件四例均拒绝并正常关机，六盘均无写入。 |
| [外置启动](../scripts/verify-phosh.sh) | 同名非 USB 分区、USB 缺标记、USB 的 init 为目录三例均未切根，测试盘 SHA-256 不变。正常 USB 根与同名非 USB 盘并存时，后者只读且摘要不变，前者进入 `salami-phosh login:`。未验证实屏、触控或图形会话。 |
| 重新挂载 | ARM64 BusyBox 下模拟挂载及设备信息变化，共 10 例。可写挂载后移除根标记、将 init 换成目录或指向根外均卸载退出。外置盘序列在重新挂载前变化时不进入可写挂载，挂载后变化时拒绝切根。未模拟真实断电、日志回放和物理热插拔。 |
| [USB 初始化](../patches/salami-usb-gadget-retry.patch) | QEMU 实际 configfs 无控制器时不链接功能。提供不存在的控制器名称后，连续两次均到达 UDC 写入，未卡在已链接功能的地址写入。未验证实体控制器枚举或 USB 链路恢复。 |
| [打包](../scripts/build.sh) | 旧命令在父目录为 Git 仓库时可成功退出却跳过手电筒补丁。新命令在普通目录及嵌套仓库中均生成匹配的 DTB。检查镜像内 `white:flash` 及通道 1、2，另核对 probe、Phosh 的 USB 补丁摘要分别为 2、5 项。 |
| [独立 eUSB2 初始化补丁](../patches/salami-usb-repeater-init-unwind.patch) | 在 831 设备补丁之后单独应用，交叉编译驱动对象通过。ARM64 模拟八次超时、重试成功再退出，未释放的使能引用从 8 降至 0。若关闭供电本身失败，保留原错误并记录清理失败。未加入默认构建，未验证实际供电和角色切换。 |

## 复验入口与边界

按[精确重建说明](boot-a-2026-12-13.md#精确重建)准备 `base`、`deps`，使用新 Linux 输出目录、已有本地模拟盘资料和匹配的编译器。在本机，交叉编译器从 Ubuntu 修订版 `24.04.1` 升至 `24.04.2` 会改变模块摘要。精确重建会提前报告不匹配。可使用已校验缓存的[隔离工具](../scripts/probes/with-phb110-gcc.sh)，无需降级系统编译器。

```bash
bash scripts/probes/with-phb110-gcc.sh bash scripts/rebuild-phb110-boot.sh "$base" "$deps" "$out" --guard-trial
python3 scripts/probes/test-phb110-layout.py "$out/guard.cpio"
python3 scripts/probes/test-phb110-lab-boot.py "$out" GUARD "$new_logs" --extra
bash scripts/probes/test-phb110-capture.sh
python3 scripts/probes/test-phb110-repeater-init.py "$f11_ncm_boot"
bash scripts/verify-phosh.sh "$phosh_build" "$existing_log_dir"
```

本机摘要和专项脚本在 `build/phb110-boot-checks-20261215/`。WSL 原始构建和日志在 `/opt/salami-build/phb110-boot-checks-20261215/` 下的 `trial2`、`guard-qemu3`、`no-lf1`、`ext2/logs` 与 `repeater/build1`。模拟结果只覆盖所列故障。init 文件属性检查无法保证任意可执行文件或依赖完整，重新检查设备身份也不能使热插拔与挂载成为原子操作。真机结果全部待验。
