#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';

const distDir = process.argv[2] ?? '/usr/src/app/server/dist';

function replaceExact(filePath, target, replacement, label) {
  const content = fs.readFileSync(filePath, 'utf8');
  if (content.includes(replacement)) {
    console.log(`[skip] ${label} already applied in ${filePath}`);
    return;
  }
  const idx = content.indexOf(target);
  if (idx === -1) {
    throw new Error(`Patch target not found for "${label}" in ${filePath}`);
  }
  if (content.indexOf(target, idx + 1) !== -1) {
    throw new Error(`Patch target matched multiple times for "${label}" in ${filePath}`);
  }
  const updated = content.slice(0, idx) + replacement + content.slice(idx + target.length);
  fs.writeFileSync(filePath, updated, 'utf8');
  console.log(`[ok] ${label} -> ${filePath}`);
}

const enumFile = path.join(distDir, 'enum.js');
const constantsFile = path.join(distDir, 'constants.js');
const mediaFile = path.join(distDir, 'utils', 'media.js');

replaceExact(
  enumFile,
  `    TranscodeHardwareAcceleration["Rkmpp"] = "rkmpp";\n    TranscodeHardwareAcceleration["Disabled"] = "disabled";`,
  `    TranscodeHardwareAcceleration["Rkmpp"] = "rkmpp";\n    TranscodeHardwareAcceleration["V4l2m2m"] = "v4l2m2m";\n    TranscodeHardwareAcceleration["Disabled"] = "disabled";`,
  'enum.TranscodeHardwareAcceleration.V4l2m2m',
);

replaceExact(
  constantsFile,
  `    [TranscodeHardwareAcceleration.Rkmpp]: [VideoCodec.H264, VideoCodec.Hevc],\n    [TranscodeHardwareAcceleration.Disabled]:`,
  `    [TranscodeHardwareAcceleration.Rkmpp]: [VideoCodec.H264, VideoCodec.Hevc],\n    [TranscodeHardwareAcceleration.V4l2m2m]: [VideoCodec.H264, VideoCodec.Hevc],\n    [TranscodeHardwareAcceleration.Disabled]:`,
  'constants.SUPPORTED_HWA_CODECS.V4l2m2m',
);

replaceExact(
  mediaFile,
  `            case TranscodeHardwareAcceleration.Rkmpp: {\n                handler = config.accelDecode\n                    ? new RkmppHwDecodeConfig(config, interfaces, tune)\n                    : new RkmppSwDecodeConfig(config, interfaces, tune);\n                break;\n            }`,
  `            case TranscodeHardwareAcceleration.Rkmpp: {\n                handler = config.accelDecode\n                    ? new RkmppHwDecodeConfig(config, interfaces, tune)\n                    : new RkmppSwDecodeConfig(config, interfaces, tune);\n                break;\n            }\n            case TranscodeHardwareAcceleration.V4l2m2m: {\n                handler = config.accelDecode\n                    ? new V4l2m2mHwDecodeConfig(config, interfaces, tune)\n                    : new V4l2m2mSwDecodeConfig(config, interfaces, tune);\n                break;\n            }`,
  'media.getHWCodecConfig.V4l2m2m',
);

replaceExact(
  mediaFile,
  `        const options = {\n            inputOptions: this.getBaseInputOptions(video, format),`,
  `        const options = {\n            inputOptions: this.getBaseInputOptions(video, format, target),`,
  'media.BaseConfig.getCommand.target',
);

replaceExact(
  mediaFile,
  `    getBaseInputOptions(videoStream, format) {\n        return this.getInputThreadOptions();\n    }`,
  `    getBaseInputOptions(videoStream, format, target) {\n        return this.getInputThreadOptions();\n    }`,
  'media.BaseConfig.getBaseInputOptions.target',
);

replaceExact(
  mediaFile,
  `    getToneMapping(videoStream, format = 'yuv420p') {\n        if (!this.shouldToneMap(videoStream)) {\n            return [];\n        }\n        const { primaries, transfer, matrix } = this.getColors();\n        const options = \`tonemapx=tonemap=\${this.config.tonemap}:desat=0:p=\${primaries}:t=\${transfer}:m=\${matrix}:r=pc:peak=100:format=\${format}\`;\n        return [options];\n    }`,
  `    getToneMapping(videoStream, format = 'yuv420p') {\n        if (!this.shouldToneMap(videoStream)) {\n            return [];\n        }\n        const { primaries, transfer, matrix } = this.getColors();\n        return [\n            'zscale=t=linear:npl=100',\n            'format=gbrpf32le',\n            \`zscale=p=\${primaries}\`,\n            \`tonemap=tonemap=\${this.config.tonemap}:desat=0\`,\n            \`zscale=t=\${transfer}:m=\${matrix}:r=tv\`,\n            \`format=\${format}\`,\n        ];\n    }`,
  'media.BaseConfig.getToneMapping.zscaleFallback',
);

replaceExact(
  mediaFile,
  `        if (videoStream.dvBlSignalCompatibilityId === DvSignalCompatibility.None) {\n            filters.push('tonemapx=tonemap=none:p=bt2020:t=smpte2084:m=bt2020:r=pc:format=yuv420p10le');\n        }`,
  `        if (videoStream.dvBlSignalCompatibilityId === DvSignalCompatibility.None) {\n            filters.push('zscale=p=bt2020:t=smpte2084:m=bt2020nc:r=pc');\n        }`,
  'media.ThumbnailConfig.getFilterOptions.dvFallback',
);

replaceExact(
  mediaFile,
  `        if (this.shouldScale(videoStream)) {\n            return [\`scale_rkrga=\${this.getScaling(videoStream)}:format=nv12:afbc=1:async_depth=4\`];\n        }\n        return [];\n    }\n}`,
  `        if (this.shouldScale(videoStream)) {\n            return [\`scale_rkrga=\${this.getScaling(videoStream)}:format=nv12:afbc=1:async_depth=4\`];\n        }\n        return [];\n    }\n}\n\nconst V4L2M2M_DECODERS = {\n    h264: 'h264_v4l2m2m',\n    hevc: 'hevc_v4l2m2m',\n    vp9: 'vp9_v4l2m2m',\n    av1: 'av1_v4l2m2m',\n    vp8: 'vp8_v4l2m2m',\n    mpeg4: 'mpeg4_v4l2m2m',\n    mpeg2video: 'mpeg2_v4l2m2m',\n};\n\nconst isEightBitYuv420 = (pixelFormat) =>\n    pixelFormat === 'yuv420p' || pixelFormat === 'nv12' || pixelFormat === 'nv21' || pixelFormat === 'yuvj420p';\n\nconst getV4l2Decoder = (videoStream) => {\n    const decoder = V4L2M2M_DECODERS[videoStream.codecName ?? ''];\n    if (!decoder) {\n        return null;\n    }\n    if (!isEightBitYuv420(videoStream.pixelFormat)) {\n        return null;\n    }\n    if (videoStream.dvBlSignalCompatibilityId === DvSignalCompatibility.None) {\n        return null;\n    }\n    if (\n        videoStream.width < 64 ||\n        videoStream.height < 64 ||\n        videoStream.width % 2 !== 0 ||\n        videoStream.height % 2 !== 0\n    ) {\n        return null;\n    }\n    return decoder;\n};\n\nconst getDefaultV4l2BitrateKbps = (targetRes, codec) => {\n    let base = 4000;\n    if (targetRes <= 480) {\n        base = 2000;\n    }\n    else if (targetRes <= 720) {\n        base = 4000;\n    }\n    else if (targetRes <= 1080) {\n        base = 8000;\n    }\n    else if (targetRes <= 1440) {\n        base = 12000;\n    }\n    else {\n        base = 20000;\n    }\n    return codec === VideoCodec.Hevc ? Math.round(base * 0.75) : base;\n};\n\nexport class V4l2m2mSwDecodeConfig extends BaseHWConfig {\n    lastTargetRes = 720;\n    getDevice({ dri }) {\n        const renderDevices = dri.filter((device) => device.startsWith('renderD') || device.startsWith('card'));\n        if (renderDevices.length === 0) {\n            return '';\n        }\n        if (this.config.preferredHwDevice === 'auto') {\n            const renderNode = renderDevices.find((device) => device.startsWith('renderD')) ?? renderDevices[0];\n            return \`/dev/dri/\${renderNode}\`;\n        }\n        const deviceName = this.config.preferredHwDevice.replace('/dev/dri/', '');\n        return renderDevices.includes(deviceName) ? \`/dev/dri/\${deviceName}\` : '';\n    }\n    hasVulkan() {\n        return this.interfaces.dri.some((device) => device.startsWith('renderD'));\n    }\n    shouldUseVulkan(_videoStream) {\n        return this.hasVulkan();\n    }\n    eligibleForTwoPass() {\n        return false;\n    }\n    getBFrames() {\n        return -1;\n    }\n    getRefs() {\n        return 0;\n    }\n    getPresetOptions() {\n        return [];\n    }\n    getEncoderOptions() {\n        return [];\n    }\n    getBitrateOptions() {\n        const bitrates = this.getBitrateDistribution();\n        if (bitrates.max > 0) {\n            return [\n                '-b:v',\n                \`\${bitrates.target}\${bitrates.unit}\`,\n                '-maxrate',\n                \`\${bitrates.max}\${bitrates.unit}\`,\n                '-bufsize',\n                \`\${bitrates.max * 2}\${bitrates.unit}\`,\n            ];\n        }\n        const defaultKbps = getDefaultV4l2BitrateKbps(this.lastTargetRes, this.config.targetVideoCodec);\n        return ['-b:v', \`\${defaultKbps}k\`, '-maxrate', \`\${Math.round(defaultKbps * 1.45)}k\`, '-bufsize', \`\${defaultKbps * 2}k\`];\n    }\n    getBaseInputOptions(videoStream, _format, target) {\n        this.lastTargetRes = this.getTargetResolution(videoStream);\n        if (target === TranscodeTarget.Audio) {\n            return [];\n        }\n        if (this.shouldUseVulkan(videoStream) && (this.shouldScale(videoStream) || this.shouldToneMap(videoStream))) {\n            return ['-init_hw_device', 'vulkan=vk:0', '-filter_hw_device', 'vk'];\n        }\n        return [];\n    }\n    getVulkanScaleArgs(videoStream) {\n        const targetRes = this.getTargetResolution(videoStream);\n        if (Math.min(videoStream.height, videoStream.width) > targetRes) {\n            return this.isFrameVertical(videoStream) ? \`w=\${targetRes}:h=-2\` : \`w=-2:h=\${targetRes}\`;\n        }\n        const evenW = videoStream.width - (videoStream.width % 2);\n        const evenH = videoStream.height - (videoStream.height % 2);\n        return this.isFrameVertical(videoStream)\n            ? \`w=\${Math.min(evenW, evenH)}:h=\${Math.max(evenW, evenH)}\`\n            : \`w=\${Math.max(evenW, evenH)}:h=\${Math.min(evenW, evenH)}\`;\n    }\n    getFilterOptions(videoStream) {\n        const needsToneMap = this.shouldToneMap(videoStream);\n        const needsScale = this.shouldScale(videoStream);\n        const useVulkan = this.shouldUseVulkan(videoStream);\n        if (needsToneMap && useVulkan) {\n            const cacheDir = process.env.SALAMI_LIBPLACEBO_CACHE;\n            const cacheOpt = cacheDir ? \`:shader_cache=\${cacheDir}\` : '';\n            return [\n                \`libplacebo=\${this.getVulkanScaleArgs(videoStream)}:tonemapping=\${this.config.tonemap}:colorspace=bt709:color_primaries=bt709:color_trc=bt709:range=tv:format=nv12\${cacheOpt}\`,\n            ];\n        }\n        if (needsToneMap) {\n            const filters = [];\n            if (needsScale) {\n                filters.push(\`scale=\${this.getScaling(videoStream)}\`);\n            }\n            filters.push(...this.getToneMapping(videoStream, 'nv12'));\n            return filters;\n        }\n        if (needsScale && useVulkan) {\n            return [\n                'format=nv12',\n                'hwupload',\n                \`scale_vulkan=\${this.getVulkanScaleArgs(videoStream)}:format=nv12\`,\n                'hwdownload',\n                'format=nv12',\n            ];\n        }\n        if (needsScale) {\n            return [\`scale=\${this.getScaling(videoStream)}\`, 'format=nv12'];\n        }\n        return ['format=nv12'];\n    }\n}\n\nexport class V4l2m2mHwDecodeConfig extends V4l2m2mSwDecodeConfig {\n    shouldUseHwDecode(videoStream) {\n        return !this.shouldToneMap(videoStream) && getV4l2Decoder(videoStream) !== null;\n    }\n    shouldUseVulkan(videoStream) {\n        return this.hasVulkan() && !this.shouldUseHwDecode(videoStream);\n    }\n    getBaseInputOptions(videoStream, format, target) {\n        const options = super.getBaseInputOptions(videoStream, format, target);\n        if (target === TranscodeTarget.Audio) {\n            return options;\n        }\n        if (this.shouldUseHwDecode(videoStream)) {\n            const decoder = getV4l2Decoder(videoStream);\n            if (decoder) {\n                options.push('-c:v', decoder);\n            }\n        }\n        return options;\n    }\n}`,
  'media.V4l2m2mClasses',
);
