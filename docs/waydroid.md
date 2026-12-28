# 一加 11（PHB110）Waydroid 适配与 Phase 1 离线验证

更新于 2026-12-27。本阶段（Phase 1）**100% 离线完成**，未连接手机、未修改手机状态或任何分区。

## 机主确认的设计决策

- **目标用途**：日常工具与国内主流应用（微信、外卖/购物、阅读、网盘等常规界面为主）。
- **安卓镜像**：官方纯净版 **LineageOS 20（Android 13）ARM64 `VANILLA`**，不带 Google Play 服务。
- **推进节奏**：两步走——先用 `fastboot boot` 临时启动 `unified-binder` 试跑验证（不写入 `boot_a`，重启即还原），机主亲眼看过效果并确认满意后，再另行授权写入开机区。
- **运行方式**：按需手动开关（禁用 `waydroid-container.service` 开机自启，不用时零常驻内存/电量开销）。
- **界面模式**：整屏安卓桌面模式（`persist.waydroid.multi_windows = false`）。
- **数据互通**：剪贴板互通 + 共享常用个人文件夹（`Downloads`/`Pictures`/`Documents`/`Music`/`Videos`，严格排除 Immich 图库与系统目录；脚本另保留 `--share-downloads-only` 与 `--share-none` 退回选项）。
- **显卡加速**：优先实测官方镜像的 Freedreno/Turnip（`mesa` + `minigbm_gbm_mesa`）硬件加速；若官方镜像暂不兼容 Adreno 740，允许通过 `salami-waydroid set-gpu swiftshader` 先退回软渲染跑通体验，再视情况评估深度适配。
- **应用预备**：Phase 2 现场配好 F-Droid 开源应用商店和 Fcitx5-Android 中文输入法；涉及个人账号或商业 App 由机主现场自行安装。

## 内核补开与离线构建（`unified-binder-20261227-01`）

- **配置片段**：[`config/phosh-waydroid.config`](../config/phosh-waydroid.config)
  - `CONFIG_ANDROID_BINDER_IPC=y`
  - `# CONFIG_ANDROID_BINDER_IPC_RUST is not set`
  - `CONFIG_ANDROID_BINDERFS=y`
  - `CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"`
- **构建入口**：[`scripts/probes/build-unified-binder.sh`](../scripts/probes/build-unified-binder.sh)（在 WSL `SalamiBuild-Ubuntu` 中以 root 运行，只读复用 `unified-psi-20261225-r2` 与 `unified-20261225-v2` 存档对象，不改写任何存档目录）。
  - 编译环境说明：WSL 存档 APT 缓存已不含 `24.04.1` 固定 `.deb`，本轮使用同系列 `aarch64-linux-gnu-gcc (Ubuntu 13.3.0-6ubuntu2~24.04.2) 13.3.0`。`stage2` 对照链接与归档 `unified-psi` `Image` 逐字节一致（仅 20 字节 GNU build-id 不同，`STAGE2_CONTROL_MATCH_OK`）。
  - 新增编入 `drivers/android/{binder,binder_alloc,binder_netlink,binderfs}.o`（零未定义符号，`binder_init`、`init_binderfs` 已链接），并同步重编 `kernel/configs.o` 更新 `/proc/config.gz`。
  - 保留原 `guard.cpio` 逐字节不变，重新计算 `runtime.sha256` 并通过与 `unified-psi` 的自校验（`SELFCHECK_RUNTIME_OK`）。
  - 重填内置与尾部双 DTB 的 `oneplus,salami-voice-pair`，按原 AVB v4 无签名模板重算哈希并校验长度为 `201326592` 字节。
- **产物校验清单**：[`config/phb110-unified-binder-20261227.sha256`](../config/phb110-unified-binder-20261227.sha256)
  - `boot.img`: `2a5cf5ad66b6bbd5ee0209a39784091ae3d32e00e0524f139b30fa97f79ad83e`
  - `kernel.notes`: `5f41370390ecf5ed9984a5190b6b1454a9077831a895ff01d2619054ea726286`
  - `runtime.sha256`: `6de561207060468fb73a2339d2caf5518461d44e19bbba3112abe7e2e0cf97bc`
  - `pair`: `5f41370390ecf5ed9984a5190b6b1454a9077831a895ff01d2619054ea726286 6de561207060468fb73a2339d2caf5518461d44e19bbba3112abe7e2e0cf97bc`

## QEMU ARM64 离线回归结果

执行脚本：[`scripts/probes/test-phb110-binder.py`](../scripts/probes/test-phb110-binder.py)（日志保存于本机 `build/unified-binder-20261227-01/qemu-binder.log` 与 `qemu-split.log`）。

- **启动镜像本体校验**：
  - `boot.img` AVB v4 头与双 DTB `oneplus,salami-voice-pair` 校验通过。
  - 内嵌 `guard.cpio` 与 `unified-psi` 逐字节一致。
  - 静态 ARM64 测试程序 `binder_test`（`-Wall -Werror`）零告警编译通过。
- **QEMU ARM64 8 核 GICv3 实跑校验**（说明：因内核开启 `CONFIG_INITRAMFS_FORCE=y` 且旧版 `stock-gpt`/`pair-mdss-1` 夹具已不在本机，故用 `stage3/vmlinux.a` 的**完全相同对象集合**仅替换 `usr/initramfs_data.o` 为测试 initrd 实跑）：
  - `PASS PSI active (cpu/memory/io)`
  - `PASS hardlockup buddy active`
  - `PASS softdog loaded and magic-closed`
  - `PASS kheaders module active`
  - 20 个模块全部 `modprobe` 通过（零 ABI 失配）：`softdog`、`kheaders`、`gunyah_wdt`、`cifs`、`nfsd`、`wireguard`、`zram`、`rfcomm`、`uhid`、`dm_crypt`、`xfs`、`nf_tables`、`bridge`、`veth`、`overlay`、`fuse`、`nft_compat`、`br_netfilter`、`nft_nat`、`nft_masq`。
    - 备注：Linux 7.3.5 构建中未产出独立 `ip_tables.ko`，由 `nft_compat.ko` 承担兼容层，进一步印证 `waydroid-net.sh` 应启用 `LXC_USE_NFT="true"`。
  - `PASS binderfs registered`
  - `PASS proc config.gz binder`（确认 `CONFIG_ANDROID_BINDER_IPC=y`、`CONFIG_ANDROID_BINDERFS=y`、`CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"`）
  - `PASS binderfs mounted`（`/dev/binderfs/binder-control` 就绪）
  - `ALLOC_OK anbox-binder major=511 minor=4`
  - `ALLOC_OK anbox-hwbinder major=511 minor=5`
  - `PASS binder-control dynamic alloc`
  - 完整串口日志无 `Kernel panic`、`WARNING: CPU`、`BUG:`、`Oops:`、`BINDER_CTL_ADD`、`binder: ERROR`。
  - 结果：`PHB110-BINDER-QEMU-ALL-PASS`。
- **未在离线重跑项**：6-LUN `stock-gpt` GICv3 `irq-split` 夹具（`gic1`）因旧夹具不在本机未重跑；本轮未改动 `drivers/soc/qcom/rpmh-rsc.c`、`bin/phb110-irq` 及 `guard.cpio`，待 Phase 2 真机核验。

## 共存与部署配套脚本（已通过语法检查）

- [`scripts/peripherals/phb110-dockerd.sh`](../scripts/peripherals/phb110-dockerd.sh)：新增 `unified_binder` notes/runtime 配对项（保留全部既有基线）。
- [`scripts/salami-waydroid-docker-coexist.sh`](../scripts/salami-waydroid-docker-coexist.sh) 与 [`config/salami-waydroid/salami-waydroid-docker-coexist.service`](../config/salami-waydroid/salami-waydroid-docker-coexist.service)：在 `DOCKER-USER` 中幂等放行 `waydroid0` 转发与回包，不干扰 `incusbr0`、Docker 与 `salami_net_guard`。
- [`scripts/deploy-salami-waydroid.sh`](../scripts/deploy-salami-waydroid.sh)：
  - 安装前强制校验 `binder`、活跃 `dbus-daemon` 与 20 个锁定 `+salami` 包，并通过 `apt-get install -s` 拒绝 `dbus-broker` 或任何卸载/覆盖。
  - 若默认 Ubuntu `resolute` 源无 `waydroid`，自动配置官方 `repo.waydro.id`（优先匹配发行版代号，未发布时回退 `noble`）。
  - 自动禁用开机自启、切换 `LXC_USE_NFT="true"`、初始化 `VANILLA` 安卓镜像、写入 `persist.waydroid.multi_windows = false` 并配置 `dev-binderfs.mount` 与个人目录共享（使用独立 `# BEGIN`/`# END` 标记块）。
  - 安装 `/usr/local/bin/salami-waydroid` 辅助命令（`start`、`start-container`、`stop`、`status`、`set-gpu mesa|swiftshader`、`install-apk`）。
- [`scripts/probes/verify-salami-waydroid.sh`](../scripts/probes/verify-salami-waydroid.sh)：非破坏性验收脚本（校验 `binderfs`、Docker/Immich、Incus、`salami_net_guard`、按需禁用自启、`waydroid0` 与 `DOCKER-USER`、安卓内 GPU 属性与联网）。

## Phase 2 真机临时试跑结果（2026-12-27，未改启动分区）

- **临时启动与身份**：先将新版 [`phb110-dockerd.sh`](../scripts/peripherals/phb110-dockerd.sh) 同步至 `/usr/local/lib/salami/phb110-dockerd`（保留 `.bak-20261227` 备份）。经 `reboot bootloader`（9s 进入 Bootloader Fastboot，`product=kalama`、`is-userspace=no`、`unlocked=yes`、`current-slot=a`、`slot-successful:a=yes`、`slot-unbootable:a=no`），执行 **`fastboot boot build/unified-binder-20261227-01/boot.img`**（不写 `boot_a`），约 24s 恢复 USB SSH。
  - `NOTES=5f41370390ecf5ed9984a5190b6b1454a9077831a895ff01d2619054ea726286`，`oneplus,salami-voice-pair` 与 `/run/salami-usb-voice/active` 匹配。
  - `boot_a` 前后摘要均为 `e079aeade40a898312fea88c16f0093fb735c62ab7d19bfa77811247c3e5fab0`（完全未改动）。
  - `binder` 已注册、`/proc/config.gz` 含 `CONFIG_ANDROID_BINDER_IPC=y`/`CONFIG_ANDROID_BINDERFS=y`/`CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"`。
  - IRQ 分流实测生效（`IRQ 14 apps_rsc` 计数在 CPU1、`IRQ 163 ufshcd` 计数在 CPU2）；Phoc 打开 `/dev/dri/renderD128`；`salami-hall-slider` 按 `ExecCondition` 干净跳过；`salami-audio-fix` 与 `salami-ssc-display` 因静态校验表仍锁定 `unified-psi` 而在临时启动期间报失败（预期行为，正式合入时更新板级表即可）。
- **安装与镜像初始化**：
  - 通过官方 `repo.waydro.id/resolute` 安装 `waydroid 1.6.3` 与 `wl-clipboard 2.2.1-2build1`（零删除、无 `dbus-broker`、20 个锁定包与 Immich/Incus 无改动）。
  - 说明：Ubuntu `resolute` 源暂未提供 `python3-pyclip`（剪贴板双向自动同步待进入桌面后另测）；手机直连 SourceForge 极慢，故改由工作站代理拉取官方 `arm64_only` 镜像并严格校验 SHA-256 后传至 `/usr/share/waydroid-extra/images/`：
    - `lineage-20.0-20260927-VANILLA-waydroid_arm64_only-system.zip` (`a7806741...`)
    - `lineage-20.0-20261022-MAINLINE-waydroid_arm64_only-vendor.zip` (`b634f637...`)
  - `waydroid-container.service` 设为 `disabled`（按需启动）；`waydroid-net.sh` 启用 `LXC_USE_NFT="true"` 并挂接 `salami-waydroid-docker-coexist.sh --once`。
  - 修复挂载顺序：个人目录 bind 挂载由 `config_nodes` 移至独立的 `config_salami_share`（在 `config_session` 挂好 `/data` 之后引入），已同步回写 [`scripts/deploy-salami-waydroid.sh`](../scripts/deploy-salami-waydroid.sh)。
- **核心功能实测**：
  - **启动与显卡硬件加速**：在隔离的无头 `phoc` Wayland 会话下，Android 13 约 **14s** 完成启动（`sys.boot_completed=1`）。**原生 Adreno 740 硬件加速开箱即用**：`ro.hardware.egl=mesa`、`ro.hardware.gralloc=minigbm_gbm_mesa`，SurfaceFlinger 输出 **`GLES: freedreno, FD740, OpenGL ES 3.2 Mesa 26.0.8`**。实截 `waydroid-boot.png`（`1280×720`，`378,593` 字节，`unique_bytes=248`），人工目视截图确认 LineageOS 20 桌面渲染清晰。
  - **网络与共存**：[`verify-salami-waydroid.sh`](../scripts/probes/verify-salami-waydroid.sh) **`PASS=14 FAIL=0`**。Android `eth0` 获取 `192.168.240.112/24`，外网 ping `223.5.5.5` 0% 丢包（26.8 ms），DNS 解析 `connect.rom.miui.com`（39.3 ms），HTTPS 返回 **`HTTP 204`**。`DOCKER-USER` 同时保留 `waydroid0` 与 `incusbr0`；Immich 4/4 健康且 `:2283` 返回 `200`；Incus `ubuntu-demo` 运行且出站 HTTPS `200`；`salami-net-guard` 活跃。
  - **个人文件夹与隔离**：`Downloads`/`Pictures`/`Documents`/`Music`/`Videos` 五个个人目录已挂载至 `/data/media/0/{Download,Pictures,Documents,Music,Movies}`，写入 `/home/salami/Downloads/.waydroid-probe` 后安卓 `/data/media/0/Download/.waydroid-probe` 读回一致；`/var/lib/docker`/`/srv`/`/opt` 对安卓不可见（`IMMICH_ISOLATION=0`）。注：root 权限的 `waydroid shell` 命名空间下 `/sdcard/Download` 不可见，FUSE 视图待机主在安卓文件管理器内目视确认。
  - **音频、应用与输入法**：AudioFlinger 正常加载（待桌面会话实听确认）；从清华 F-Droid 镜像校验安装 `org.fdroid.fdroid`（`2.1.0-alpha1`）与 `org.fcitx.fcitx5.android`（`0.1.3`，`arm64-v8a`）并设为当前启用输入法；时区设为 `Asia/Shanghai`；已为 `salami` 添加桌面快捷方式 `Waydroid`（按需启动整屏模式）与 `Waydroid Stop`（彻底停止）。
  - **显示密度（DPI）校准（修复平板布局）**：实测 Phoc 下 Waydroid 输出分辨率为 **`1440×3075`**，默认未设置 `ro.sf.lcd_density` 导致安卓判定为平板宽度。通过 Waydroid 官方环境变量机制 `GRID_UNIT_PX=28`（`28×20 = 560` DPI，写入 `/etc/salami/waydroid-share.conf` 的 `WAYDROID_GRID_UNIT_PX=28`、`/usr/local/bin/salami-waydroid` 以及 `Waydroid.desktop`，并同步回写 [`scripts/deploy-salami-waydroid.sh`](../scripts/deploy-salami-waydroid.sh) 新增 `set-dpi` 子命令）持久化后，复测确认 `ro.sf.lcd_density=560`、`Physical density: 560`、**`sw411dp w411dp h803dp 560dpi nrml long port`**（标准一加 11 手机竖屏布局），截图 `waydroid-phone-dpi.png`（`766 KiB`）目视确认恢复正常手机比例。
  - **干净停机**：停止后 `waydroid-container.service` 为 `inactive/disabled`、无残留 LXC 进程、`waydroid0` 消失、可用内存约 `11.7 GiB`、可用空间约 `414 GiB`、Immich 4/4 健康（`200`）、Incus 正常（`200`）、`boot_a` 未变、20 个锁定包 intact、`dbus-daemon` 活跃（无 `dbus-broker`）。
- **桌面图标无 TTY `sudo` 修复与 22:24 重启回退说明**：
  - `journalctl --user` 确认此前点击 `Waydroid.desktop` 与 `salami-waydroid-stop.desktop`（`Terminal=false`）因脚本调用 `sudo` 缺少终端失败。已配置最小范围 `/etc/sudoers.d/salami-waydroid`（仅免密允许 `salami` 执行 `systemctl start/stop waydroid-container.service`，`visudo -cf` 通过），并更新 `/usr/local/bin/salami-waydroid` 与 [`scripts/deploy-salami-waydroid.sh`](../scripts/deploy-salami-waydroid.sh)（已验证 `NOPASSWD` 启停通过）。
  - 手机在 22:23:55 执行了一次正常系统重启（`systemd-reboot.service` 完成），因 `unified-binder` 仅通过 `fastboot boot` 临时加载在内存中，重启后自然回到原 `boot_a` 的 `unified-psi`（`cbe633e6...`，无 `binder`）。已禁用并清除 `dev-binderfs.mount` 失败状态，恢复宿主 `SYS=running`、`FAILED=0`、Immich `200`、Incus `200`。
## Phase 3 正式写入 `boot_a` 与冷重启验收（2026-12-27 22:48，已获机主授权选项 A）

- **用户态配套表增量更新**（均保留 `.bak-20261227` 备份与全部旧版基线，支持随时回退 `unified-psi`）：
  - `/usr/local/lib/salami-audio-fix/apply`：将 `5f41370390ec...` 加入内置音频修复白名单。
  - `/usr/lib/salami/hall-slider/boards`（7 行，含 `unified-binder` 置于首行，`SHA256SUMS` 校验通过）与 `/var/lib/salami-ssc-display/bin/boards`（同 SHA-256 `c492ca4e...`，`early.sha256` 校验通过）。
  - 启用 `dev-binderfs.mount`（随开机自动挂载 `/dev/binderfs`）。
  - `/usr/local/lib/salami/phb110-dockerd` 保留 `unified_binder` 配对项；`/etc/sudoers.d/salami-waydroid` 通过 `visudo -cf`（仅免密启停 `waydroid-container.service`）。
- **原子写入 `boot_a`**：使用 `build/unified-binder-20261227-01/flash_boot_a.py`（日志保存于 `build/unified-binder-20261227-01/field/flash-log.txt`），经 `O_DIRECT` 192 MiB 回读校验通过：
  - `boot_a`：`e079aeade40a...`（`unified-psi`，留档作优先回退） → **`2a5cf5ad66b6bbd5ee0209a39784091ae3d32e00e0524f139b30fa97f79ad83e`**（`unified-binder`）。
  - `boot_b`：`82f663277cbf149304943cebdec8f21e75c9366d906f88799950c21209d373ad`（原封未动）；6 盘主备 GPT 全部校验通过，所有分区恢复只读保护。
- **普通冷重启验收（`sudo reboot`，约 42s 恢复，日志 `permanent-boot-verify.log`）**：
  - `NOTES=5f41370390ec...`、`DT_PAIR` 与 `ACTIVE_PAIR` 一致、`boot_a`/`boot_b` 均匹配、`binder` 已注册且 `/dev/binderfs/binder-control` 就绪。
  - **`SYS=running`、`FAILED_COUNT=0`**：`salami-hall-slider`、`salami-ssc-display`、`salami-audio-fix`（`salamisnd` 声卡就绪）、`dev-binderfs.mount`、`salami-prepare-gpu` 全部成功；Phoc 打开 `/dev/dri/renderD128`；IRQ 分流正常（`IRQ 14 apps_rsc` CPU1、`IRQ 163 ufshcd` CPU2）。
  - `dbus-daemon` 活跃（无 `dbus-broker`）、20 个锁定包 intact、`salami-net-guard` 活跃、Wi-Fi 已连接、Immich HTTP `200`、Incus `ubuntu-demo` 出站 HTTPS `200`。
  - **免密无终端桌面图标模拟验收**：普通用户 `salami` 清空 `sudo` 缓存（`sudo -k`）、无 TTY（`</dev/null`）下执行 `salami-waydroid start`，约 **16s** 启动完成，零密码报错，`ro.sf.lcd_density=560`、**`GLES: freedreno, FD740, OpenGL ES 3.2 Mesa 26.0.8`**、`DOCKER-USER` 自动放行 `waydroid0`、安卓外网 HTTPS `204`；执行 `salami-waydroid stop` 干净退出（`inactive/disabled`、无残留 LXC 进程、Immich `200`、Incus `200`、`SYS=running`、`FAILED=0`）。
- **待机主现场确认**：实体屏幕观感、560 DPI 字体/图标大小、触控流畅度、外放声音、剪贴板自动同步、`/sdcard` FUSE 视图及日常商业 App 体验。

- **未确认项与后续**：
  - 机主未现场看屏，**实体屏幕显示效果、触控滑动、外放声音、FUSE `/sdcard` 视图、剪贴板自动互通、以及个人商业 App 体验均待机主现场确认**。
  - 手机当前保留在健康的 `unified-binder` 临时启动会话中（Waydroid 处于按需关闭状态），重启一次即自动退回原 `unified-psi`；若机主体验满意并授权正式写入 `boot_a`，届时同步更新 `salami-hall-slider` / `salami-ssc-display` / `salami-audio-fix` 板级表并完成冷重启回归。
  - 脱敏日志与截图留存于本机 `build/unified-binder-20261227-01/field/`（不入库）。
