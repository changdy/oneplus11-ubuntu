# PHB110 四摄拍照与 RAW10 解码工具

本目录收纳从 `cam28` 实拍流程整理出的可复用工具（不包含任何单次场测环境脚本、本机接入信息或原始照片）：

- `still.c`：四摄单帧 RAW10 自动测光与采集工具（通过 `-DPHB110_AUX_FRONT` / `-DPHB110_AUX_WIDE` / `-DPHB110_AUX_TELE` 或默认主摄 `IMX890` + `-DPHB110_SALAMI_MODE` 编译），支持四摄全部真实 16× 模拟增益测光（`s5k3p9` `32..512`、`imx581` `0..960`、`imx709` `0..15360`、`imx890` `128..15360`）以及三颗后摄 VCM（`ak7377 2-000c` / `3-0074`、`dw9800s 4-000c`）粗→细对比度自动对焦扫焦，由 `scripts/peripherals/build-phb110-camera.sh --ram-still` 集成。
- `raw.cpp`：MIPI RAW10 解包、黑电平扣除、简易自动白平衡、色调曲线、Bayer 去马赛克与旋转工具，输出 `<lens>.rgb` 和 `<lens>.dim`。
- `encode-rgb.py`：跨平台转换工具，默认写出标准 PPM（无额外依赖）；加 `--jpeg` 在安装了 Pillow 时写出 JPEG 与 960 px 预览图。
- `encode.ps1`：Windows 下直接调用 `PresentationCore` 将 `.rgb` / `.dim` 编码为 JPEG 与 960 px 预览图（需显式传入 `-Dir`）。

## 主机构建与自测

```sh
make -C tools/camera test
```

解码已从设备取回的 RAW10 帧：

```sh
tools/camera/raw /path/to/frames imx890
python3 -B tools/camera/encode-rgb.py /path/to/frames --lenses imx890
# Windows 可改用：
# pwsh tools/camera/encode.ps1 -Dir C:\path\to\frames -Lenses imx890
```

## libcamera 用户态增益补丁

仓库保留了 [libcamera-imx890-gain.patch](../../patches/libcamera-imx890-gain.patch)，用于向 libcamera 的 `src/ipa/libipa/camera_sensor_helper.cpp` 注册 `CameraSensorHelperImx890`（线性模拟增益公式 `G = 16384 / (16384 - reg)`）。当前 Ubuntu 软件源自带的 libcamera 尚未包含此补丁；后续在 Phosh 接入 Software ISP / PipeWire 时，需针对目标 libcamera 版本评估并打补丁重编对应 IPA 组件。
