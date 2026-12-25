# Immich Server Hardware Acceleration (`immich-server:salami-hw`)

Reproducible ARM64 Docker build wrapping upstream `ghcr.io/immich-app/immich-server:v4.0.1` (Debian Trixie, GLIBC 2.41, Node 26.15.1) with an **isolated** Ubuntu 26.04 (`resolute`) media runtime under `/opt/salami-media/`:

- **Qualcomm Iris VPU (`+salami1` FFmpeg `7:8.0.1-3ubuntu2+salami1`)**:
  - Hardware decode (`/dev/video0`): `h264_v4l2m2m`, `hevc_v4l2m2m`, `vp9_v4l2m2m`, `av1_v4l2m2m` (plus `vp8`, `mpeg4`, `mpeg2video`) for 8-bit even-dimension (`>=64`) SDR streams
  - Hardware encode (`/dev/video1`): `h264_v4l2m2m`, `hevc_v4l2m2m` (`-b:v`/`-maxrate`/`-bufsize`, NV12, no invalid `-crf`/`-preset`/`-bf`/`-refs`)
- **Adreno 740 Turnip Vulkan GPU (`+salami1` Mesa `26.2.4-1ubuntu1~26.04.1+salami1` + `libplacebo360`)**:
  - HDR10/HLG → SDR BT.709 tone-mapping + scaling via `libplacebo` (`vulkan=vk:0`, persistent shader cache) — **7.7× faster** than CPU `zscale+tonemap`
  - SDR scaling via `scale_vulkan` in `V4l2m2mSwDecodeConfig` (`accelDecode=false` or 10-bit/odd-dimension streams)
  - Clean fallback to `zscale + tonemap` (replacing Jellyfin-only `tonemapx`) when Vulkan render node is absent

## Critical Hardware Stability Finding

Combining dual-session `v4l2m2m` decode + encode with Vulkan `hwupload/scale_vulkan` in the **same** FFmpeg process intermittently deadlocks `qcom-iris` firmware (`skip power collapse`). `V4l2m2mHwDecodeConfig` avoids that completely:

- **8-bit SDR**: Iris V4L2M2M HW decode (`/dev/video0`) + CPU `scale` + Iris V4L2M2M HW encode (`/dev/video1`) — **45/45 passed, 0 hangs, 0 asserts** (H.264 1080p `0.811s`, HEVC 1080p `0.796s`, VP9 1080p `0.669s`, AV1 1080p `0.644s`, **4K HEVC `1.016s`**).
- **HDR10/HLG (incl. 10-bit)**: CPU decode + Adreno 740 Turnip `libplacebo` tone-mapping + Iris V4L2M2M HW encode — **10/10 passed, `1.015s` (4.56× vs CPU `7.78s`)**.
- **`accelDecode=false` / SW fallback**: CPU decode + Adreno 740 Turnip `scale_vulkan` + Iris V4L2M2M HW encode — **35/35 passed** (H.264 1080p `0.786s`, HEVC encode `0.680s`).

If `v4l2m2m` decode hits the rare FFmpeg 8.0.1 `ffmpeg_dec.c:755` EOF assert, Immich automatically retries with `V4l2m2mSwDecodeConfig` (CPU decode + Adreno Vulkan + Iris encode) and then full software (`libx264` + `zscale+tonemap`).

## Patches

- Upstream TypeScript patch: [`../../../patches/immich-server/0001-v4l2m2m-vulkan-hwaccel.patch`](../../../patches/immich-server/0001-v4l2m2m-vulkan-hwaccel.patch)
- Build-time compiled JS patcher: [`patch-immich-dist.mjs`](patch-immich-dist.mjs)

## Rebuild on PHB110

```bash
bash harvest-salami-media.sh ./salami-media.tar
sudo docker build --no-cache --network=none -t immich-server:salami-hw .
```

## Required Devices & Environment

- Devices: `/dev/video0`, `/dev/video1`, `/dev/dri/renderD128`
- Env:
  - `IMMICH_CONFIG_FFMPEG_ACCEL=v4l2m2m`
  - `IMMICH_CONFIG_FFMPEG_ACCEL_DECODE=true`
  - `IMMICH_CONFIG_FFMPEG_TARGET_VIDEO_CODEC=h264`
  - `VK_ICD_FILENAMES=/opt/salami-media/freedreno_icd.json`
  - `VK_DRIVER_FILES=/opt/salami-media/freedreno_icd.json`
  - `MESA_SHADER_CACHE_DIR=/tmp/mesa-shader-cache`
  - `SALAMI_LIBPLACEBO_CACHE=/tmp/libplacebo-cache`
- Recommended persistent cache volume: `/var/lib/immich-vk-cache:/tmp/mesa-shader-cache`

See [`docker-compose.server-hw.yml`](docker-compose.server-hw.yml) for the ready-to-merge Compose snippet.
