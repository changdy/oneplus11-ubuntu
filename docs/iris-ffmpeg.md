# PHB110 Iris 视频硬编解码 FFmpeg 修复包

截至 2026-12-24，已在国行一加 11 `PHB110`（`7.3.5-salami-phosh-adsp-rpmh-trial`）上完成 Ubuntu 26.04（`resolute`）ARM64 官方 `ffmpeg 7:8.0.1-3ubuntu2` 的根因定位、补丁构建、ABI 校验、ASan/UBSan 单元测试、QEMU 离线回归及**真机全矩阵硬件验证**。当前手机已安装 `7:8.0.1-3ubuntu2+salami1` 四包组。

## 原版缺陷与根因

| 路径 | 原版 `7:8.0.1-3ubuntu2` 实测 | 根因定位 |
| --- | --- | --- |
| `h264_v4l2m2m` / `hevc_v4l2m2m` / `vp9_v4l2m2m` 硬解 | ✅ 1280×720 分别 60/60（28.0×）、60/60（28.1×）、30/30（17.3×） | 正常 |
| `AV01` 硬解 | ❌ 报 `Unknown decoder 'av1_v4l2m2m'` | 内核 `/dev/video0` 与 GStreamer `v4l2av1dec` 已支持 `AV01`，FFmpeg 8.0.1 未注册 |
| `h264_v4l2m2m` / `hevc_v4l2m2m` 硬编（`1280×720` 等） | ❌ 反复段错误（`rc=139`，`1280×720` 仅 2/5 通过；对齐的 `1280×736` 5/5 全过） | 驱动将高度按 32 像素对齐（`720 → 736`），`libavcodec/v4l2_buffers.c` 按对齐高度 `736` 读取 720 行 `AVFrame` 越界读；且平面拷贝未按 `bytesperline` 与 `fmt_height` 排布 UV 偏移 |
| 输出裁剪与序列头 | ❌ `1280×720` 首次成功出现 `missing picture in access unit with size 36`（59/60 帧）且硬解回环仅 1 帧 | `v4l2_m2m.c` 未在 `REQBUFS` 前发送 `VIDIOC_S_SELECTION`（`V4L2_SEL_TGT_CROP`）；`v4l2_m2m_enc.c` 强制 `HEADER_MODE_SEPARATE` 发出无画面 SPS/PPS 独立包 |

## 补丁与打包方案

补丁位于 [`patches/ffmpeg-salami-iris-v4l2m2m.patch`](../patches/ffmpeg-salami-iris-v4l2m2m.patch)，通过 [`scripts/build-salami-ffmpeg.sh`](../scripts/build-salami-ffmpeg.sh) 在纯净 ARM64 `resolute` chroot（`gcc 15.2.0`）中按 Ubuntu 官方 `standard` 配置编译 `libavcodec.so.62`，并按精确版本依赖闭包（`libavformat62`、`libavfilter11`、`libavdevice62` 对 `libavcodec62`/`libavformat62` 有 `=` 锁定）成套输出 `7:8.0.1-3ubuntu2+salami1`（同时保留 `orig/` 原版回退组）：

1. `libavcodec/v4l2_buffers.c`：为单平面 `NV12`/`NV21`/`YUV420P` 增加逐行拷贝辅助 `v4l2_copy_plane_rows()`，按 `FFMIN(frame->height, height)` 拷贝有效像素、按 `bytesperline * fmt_height` 放置 UV 平面并对尾部对齐行填 `0x00`/`0x80`；其余非平面格式同样钳制拷贝行数。
2. `libavcodec/v4l2_m2m.c`：编码器完成 `OUTPUT` `VIDIOC_S_FMT` 后、`CAPTURE` 与 `REQBUFS` 前，若驱动尺寸与 `avctx->width/height` 不同，发送 `VIDIOC_S_SELECTION`（`V4L2_BUF_TYPE_VIDEO_OUTPUT` / `V4L2_SEL_TGT_CROP`）。
3. `libavcodec/v4l2_m2m_enc.c`：H.264/HEVC 改用 `V4L2_MPEG_VIDEO_HEADER_MODE_JOINED_WITH_1ST_FRAME`（与 `qcom-iris` 默认值一致）。
4. `libavcodec/v4l2_fmt.c`、`v4l2_m2m_dec.c`、`allcodecs.c`、`Makefile`、`configure`：注册 stateful `av1_v4l2m2m` 解码器（`v4l2_fourcc('A','V','0','1')`）。

## 离线校验

- 构建产物留存于本机 `build/ffmpeg-iris-20261224/`（不入 Git），含 4 个 `+salami1` deb、`orig/` 原版回退包、`SOURCES.txt`、`SHA256SUMS` 与全部日志。
- `SONAME` / `NEEDED` 与原版 Ubuntu `libavcodec62` **零差异**；导出 `@LIBAVCODEC_*` 版本符号**零差异**；strip 后体积均为 `23M`。
- ARM64 `resolute` chroot（QEMU）完成：原版安装 → 4 包升级 → `dpkg --audit` / `apt-get check` / `dpkg --verify` 全绿 → `ffmpeg -codecs` 确认列出 `av1_v4l2m2m` → `libx264`/`libx265` 软件编解码回归（`15/15` 帧）→ `orig/` 降级回退 → 再次升级（`qemu-verify.log`）。
- `AddressSanitizer + UBSan` 单元测试（[`scripts/probes/test-ffmpeg-iris-v4l2.c`](../scripts/probes/test-ffmpeg-iris-v4l2.c)，`asan-unit-test.log`）：未修补版 `v4l2_buffers.c` 在 `1280×720 → 1280×736` 直接触发 `heap-buffer-overflow`（`READ of size 942080`）；修补版在 `-Wall -Wextra -Werror` 下通过全部 10 组用例，Y/UV 偏移、像素值与 `0x00`/`0x80` 填充逐字节一致，零告警。

## PHB110 真机验证结果（2026-12-24，`+salami1`）

### 1. 分辨率矩阵与画质（硬编 + 硬解回环 + PSNR/SSIM）

| 场景 | 编码器 | 输出流（帧数） | 速度 | 硬解回环 | PSNR 平均 | SSIM All |
| --- | --- | --- | ---: | --- | ---: | ---: |
| 720p (`1280×720`, 60f, 2M) | `h264_v4l2m2m` | `h264,1280,720,60` | 18.2× | 60/60 | 40.13 dB | 0.989 |
| 720p (`1280×720`, 60f, 2M) | `hevc_v4l2m2m` | `hevc,1280,720,60` | 18.7× | 见下方注 | 40.01 dB | 0.990 |
| 1080p (`1920×1080`, 60f, 4M) | `h264_v4l2m2m` | `h264,1920,1080,59` | 17.5× | 59/59 | 38.64 dB | 0.989 |
| 1080p (`1920×1080`, 60f, 4M) | `hevc_v4l2m2m` | `hevc,1920,1080,60` | 17.6× | 60/60 | 40.63 dB | 0.990 |
| 竖屏 (`1080×1920`, 60f, 4M) | `h264_v4l2m2m` | `h264,1080,1920,60` | 17.4× | 60/60 | 40.11 dB | 0.989 |
| 竖屏 (`1080×1920`, 60f, 4M) | `hevc_v4l2m2m` | `hevc,1080,1920,60` | 15.5× | 60/60 | 40.55 dB | 0.990 |
| 480p 非 16 宽 (`854×480`, 60f) | `h264_v4l2m2m` | `h264,854,480,60` | 35.1× | 60/60 | 41.56 dB | 0.992 |
| 480p 非 16 宽 (`854×480`, 60f) | `hevc_v4l2m2m` | `hevc,854,480,60` | — | 60/60 | 41.27 dB | 0.991 |
| 4K (`3840×2160`, 30f, 12M) | `h264_v4l2m2m` | `h264,3840,2160,30` | 4.68× | 30/30 | 39.63 dB | 0.988 |
| 4K (`3840×2160`, 30f, 12M) | `hevc_v4l2m2m` | `hevc,3840,2160,30` | 4.97× | 30/30 | 40.21 dB | 0.990 |
| 对齐对照 (`1280×736`, 60f, 2M) | `h264_v4l2m2m` | `h264,1280,736,60` | — | 60/60 | 40.13 dB | 0.989 |
| 对齐对照 (`1280×736`, 60f, 2M) | `hevc_v4l2m2m` | `hevc,1280,736,60` | 17.9× | 60/60 | 40.21 dB | 0.989 |

全部用例**零段错误、零 `missing picture in access unit` 告警、零色度错位**。

### 2. 40 次连续稳定性压测

- `1280×720` `h264_v4l2m2m`：**10/10**（零崩溃，1 次 59 帧）
- `1280×720` `hevc_v4l2m2m`：**10/10**（零崩溃，10/10 均为 60 帧）
- `1920×1080` `h264_v4l2m2m`：**10/10**（零崩溃，1 次 59 帧）
- `1920×1080` `hevc_v4l2m2m`：**10/10**（零崩溃，10/10 均为 60 帧）

### 3. 全硬件转码流水线（Immich / Jellyfin 场景）

- `1920×1080` 60 帧 HEVC → H.264（`hevc_v4l2m2m` 硬解 → `h264_v4l2m2m` 硬编，4M）：**60/60 帧，13.3×，PSNR 41.75 dB / SSIM 0.988**。

### 4. AV1 硬解对照（`av1_v4l2m2m` vs `libdav1d` & GStreamer）

- `av1.mp4`（1280×720，30 帧）：**30/30 帧，13.9×，PSNR `inf` / SSIM `1.000000`**（与 `libdav1d` 逐像素完全一致）
- `av1.webm`（1280×720，30 帧）：**30/30 帧，12.7×，PSNR `inf` / SSIM `1.000000`**（与 `libdav1d` 逐像素完全一致，无漏首帧）
- GStreamer `v4l2av1dec` MP4 / WebM：均正常。

### 5. 温控、内核健康与已知边界

- `video-thermal`：32.9°C → 43.6°C；`dmesg` **零新增** `qcom_iris` / `smmu` / `fault` / `err` / `warn` 记录。
- 已知上游小边界：`hevc_v4l2m2m` 硬解在 3 次连续 720p 回环复测中，前 2 次 `60/60` 正常，第 3 次偶发 `Assertion pkt failed at src/fftools/ffmpeg_dec.c:755`（`rc=134`）；`h264_v4l2m2m` 硬编在 20 次压测中偶发 2 次 59/60 帧（尾帧 drain）。不影响 Immich/Jellyfin 主体转码；后续可单独评估 `fftools` / `v4l2_m2m_dec.c` EOF drain 行为及长片带音轨同步。
- 原始日志：`build/ffmpeg-iris-20261224/{device-verify.log,device-verify-part2.log,qemu-verify.log,asan-unit-test.log}`。

## 重建与一键回退

```bash
# 重建（SalamiBuild-Ubuntu WSL）
SALAMI_FFMPEG_WORK="$CHROOT/tmp/salami-ffmpeg-work" \
SALAMI_FFMPEG_KEEP_WORK=1 \
bash scripts/build-salami-ffmpeg.sh "$FFMPEG_SRC" "$CHROOT" "$NEW_OUT"

# 回退至 Ubuntu 原版 7:8.0.1-3ubuntu2（传入 build/ffmpeg-iris-20261224/orig/）
sudo dpkg -i --force-downgrade orig/libav*_arm64.deb
```
