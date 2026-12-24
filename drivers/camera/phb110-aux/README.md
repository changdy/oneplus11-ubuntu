# PHB110 副摄驱动（S5K3P9 / IMX581 / IMX709）

对应国行一加 11 `PHB110`（项目号 `22811`）、ColorOS 15 `PHB110_15.0.0.831(CN01)` 的三颗副摄单模式 RAW10 驱动：

- 前摄 `samsung,s5k3p9`（CCI1.1 / `0x10`，2304×1728）
- 超广角 `sony,imx581`（CCI0.1 / `0x1a`，4000×3000）
- 长焦 `sony,imx709`（CCI1.0 / `0x1a`，3136×2352）

## 固件边界与构建

出于再分发合规考虑，本目录**不存放**原厂 `com.qti.sensormodule.*.bin` 或从中抽取的 `phb110-modes.h`。构建前需通过 `modes.py` 从本机校验过的原厂文件生成 private `phb110-modes.h`：

```sh
python3 drivers/camera/phb110-aux/modes.py "$SALAMI_CAMERA_ODM_DIR" "$KERNEL_SRC" "$BUILD_DIR/phb110-modes.h"
cp drivers/camera/phb110-aux/Kbuild drivers/camera/phb110-aux/phb110-aux.c "$BUILD_DIR/"
make -C "$BUILD_DIR" -f "$PWD/drivers/camera/phb110-aux/Makefile" KDIR="$KERNEL_SRC" O="$KERNEL_OBJ" modules
```

`scripts/build.sh phosh`（设置 `SALAMI_CAMERA=1` 且 `SALAMI_CAMERA_ODM_DIR` 指向本机目录）及 `scripts/build.sh camera ... --ram-aux|--ram-perf|--ram-latency|--ram-fast|--ram-still` 会自动完成提取、编译与校验。

主机供电故障注入测试见 `scripts/probes/test-salami-aux.py`。
