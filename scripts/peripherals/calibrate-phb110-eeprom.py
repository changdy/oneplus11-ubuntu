#!/usr/bin/env python3
"""Read PHB110 per-module factory camera EEPROM calibration data over CCI I2C (read-only).

Privacy/Security:
  - Reads ONLY numeric calibration blocks (AWB 0x0020..0x0056, AF 0x0090..0x009A,
    and 17x13x4 packed 10-bit LSC 0x00D0..0x0526).
  - Explicitly SKIPS module serial block 0x00A0..0x00CD; never writes raw EEPROM
    dumps or serial strings to disk or stdout.

Outputs (when run as root on PHB110):
  - /etc/salami/camera-eeprom/<sensor>.lsc   (17x13 RGBA8 normalized gain table; byte 64 = 1.00x)
  - /etc/salami/camera-eeprom/summary.json   (sanitized numeric calibration summary)
  - /usr/share/libcamera/ipa/simple/<sensor>.yaml (per-unit Awb/Af tuning updated cleanly)
"""
import argparse
import ctypes
import fcntl
import json
import os
import pathlib
import struct
import subprocess
import sys
import time

I2C_RDWR = 0x0707
I2C_M_RD = 0x0001
LSC_COLS = 17
LSC_ROWS = 13
LSC_CELLS = LSC_COLS * LSC_ROWS  # 221
LSC_BYTES = LSC_CELLS * 5        # 1105 packed 10-bit bytes
LSC_STRENGTH = 0.30              # Starting natural vignette lift (verified live against corner/center ratio)
LSC_MAX_GAIN = 1.65              # Cap corner gain to avoid over-brightening or dark-corner noise boost
LSC_SCALE_MAX = 4.0              # RGBA8 byte = round(clamp(gain / 4.0, 0.25, 1.0) * 255) -> 64 == 1.00x

CAMERAS = [
    {
        "name": "imx890",
        "bus": 3,
        "addr": 0x50,
        "cam_id": "/base/soc@0/cci@ac15000/i2c-bus@0/camera@10",
        "has_af": True,
        "af_step": (64, 16),
    },
    {
        "name": "imx581",
        "bus": 4,
        "addr": 0x50,
        "cam_id": "/base/soc@0/cci@ac15000/i2c-bus@1/camera@1a",
        "has_af": True,
        "af_step": (68, 16),
    },
    {
        "name": "imx709",
        "bus": 5,
        "addr": 0x50,
        "cam_id": "/base/soc@0/cci@ac16000/i2c-bus@0/camera@1a",
        "has_af": True,
        "af_step": (66, 16),
    },
    {
        "name": "s5k3p9",
        "bus": 6,
        "addr": 0x54,
        "cam_id": "/base/soc@0/cci@ac16000/i2c-bus@1/camera@10",
        "has_af": False,
        "af_step": None,
    },
]


class i2c_msg(ctypes.Structure):
    _fields_ = [
        ("addr", ctypes.c_uint16),
        ("flags", ctypes.c_uint16),
        ("len", ctypes.c_uint16),
        ("buf", ctypes.c_void_p),
    ]


class i2c_rdwr_ioctl_data(ctypes.Structure):
    _fields_ = [
        ("msgs", ctypes.POINTER(i2c_msg)),
        ("nmsgs", ctypes.c_uint32),
    ]


def read_i2c_range(bus: int, addr: int, start: int, length: int) -> bytes:
    fd = os.open(f"/dev/i2c-{bus}", os.O_RDWR)
    out = bytearray()
    try:
        for off in range(start, start + length, 8):
            n = min(8, start + length - off)
            ab = (ctypes.c_uint8 * 2)((off >> 8) & 0xFF, off & 0xFF)
            rb = (ctypes.c_uint8 * n)()
            msgs = (i2c_msg * 2)()
            msgs[0].addr = addr
            msgs[0].flags = 0
            msgs[0].len = 2
            msgs[0].buf = ctypes.cast(ab, ctypes.c_void_p)
            msgs[1].addr = addr
            msgs[1].flags = I2C_M_RD
            msgs[1].len = n
            msgs[1].buf = ctypes.cast(rb, ctypes.c_void_p)
            fcntl.ioctl(fd, I2C_RDWR, i2c_rdwr_ioctl_data(msgs=msgs, nmsgs=2))
            out.extend(bytes(rb))
        return bytes(out)
    finally:
        os.close(fd)


def read_eeprom_blocks(cam: dict) -> tuple[bytes, bytes, bytes]:
    """Power the camera briefly and read ONLY non-serial calibration blocks."""
    proc = subprocess.Popen(
        [
            "gst-launch-1.0",
            "libcamerasrc",
            f"camera-name={cam['cam_id']}",
            "!",
            "video/x-raw,width=640,height=480",
            "!",
            "fakesink",
        ],
        env={**os.environ, "LIBCAMERA_SOFTISP_MODE": "gpu", "LIBCAMERA_LOG_LEVELS": "*:ERROR"},
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    time.sleep(1.4)
    try:
        awb = read_i2c_range(cam["bus"], cam["addr"], 0x0020, 0x36)    # 0x0020..0x0055
        af = read_i2c_range(cam["bus"], cam["addr"], 0x0090, 0x0A)     # 0x0090..0x0099
        # Read 0x00D0..0x0526 (1105 payload bytes + 4 0xFF 256B-page markers at 0x1CF..0x4CF + tail)
        lsc_raw = read_i2c_range(cam["bus"], cam["addr"], 0x00D0, 1110)
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=2)
    return awb, af, lsc_raw


def decode_awb_pair(blk: bytes, off: int) -> dict | None:
    ru, gru, gbu, bu, rg, grg, gbg, bg, flag = struct.unpack_from("<8HB", blk, off)
    if flag != 0x01 or min(ru, gru, gbu, bu, rg, grg, gbg, bg) < 64:
        return None
    gu = 0.5 * (gru + gbu)
    gg = 0.5 * (grg + gbg)
    return {
        "unitGainR": round(gu / ru, 4),
        "unitGainB": round(gu / bu, 4),
        "goldenGainR": round(gg / rg, 4),
        "goldenGainB": round(gg / bg, 4),
        "goldenRatioR": round((rg / gg) / (ru / gu), 4),
        "goldenRatioB": round((bg / gg) / (bu / gu), 4),
    }


def decode_lsc(lsc_raw: bytes) -> tuple[bytes, dict]:
    """Decode 17x13x4 packed 10-bit LSC grid stripping 0xFF markers at 0x1CF, 0x2CF, 0x3CF, 0x4CF."""
    # Relative offsets inside lsc_raw (base 0x00D0):
    marker_rel = [0x1CF - 0x0D0, 0x2CF - 0x0D0, 0x3CF - 0x0D0, 0x4CF - 0x0D0]
    markers_ok = all(lsc_raw[m] == 0xFF for m in marker_rel)
    if not markers_ok:
        # Fallback if a variant has contiguous packed 1105 bytes without 0xFF markers
        packed = lsc_raw[:LSC_BYTES]
        mode = "contiguous"
    else:
        buf = bytearray()
        prev = 0
        for m in marker_rel:
            buf.extend(lsc_raw[prev:m])
            prev = m + 1
        buf.extend(lsc_raw[prev:])
        packed = bytes(buf[:LSC_BYTES])
        mode = "paged-255"

    assert len(packed) == LSC_BYTES
    cells = []
    for k in range(LSC_CELLS):
        c5 = packed[k * 5 : (k + 1) * 5]
        hi = c5[4]
        r = (((hi >> 6) & 3) << 8) | c5[0]
        gr = (((hi >> 4) & 3) << 8) | c5[1]
        gb = (((hi >> 2) & 3) << 8) | c5[2]
        b = (((hi >> 0) & 3) << 8) | c5[3]
        g = 0.5 * (gr + gb)
        cells.append((r, g, b))

    # Center reference = max across central 3x3 cells so gains are >= 1.0
    ctr_cells = [cells[r * LSC_COLS + c] for r in (5, 6, 7) for c in (7, 8, 9)]
    ref_r = max(p[0] for p in ctr_cells)
    ref_g = max(p[1] for p in ctr_cells)
    ref_b = max(p[2] for p in ctr_cells)

    rgba = bytearray()
    gains_g = []
    for r, g, b in cells:
        out_rgb = []
        for ref, val in ((ref_r, r), (ref_g, g), (ref_b, b)):
            raw_gain = ref / max(64.0, val)
            gain = 1.0 + LSC_STRENGTH * (raw_gain - 1.0)
            gain = min(LSC_MAX_GAIN, max(1.0, gain))
            byte_val = int(round(min(1.0, max(0.25, gain / LSC_SCALE_MAX)) * 255.0))
            out_rgb.append(byte_val)
            if val is g:
                gains_g.append(gain)
        rgba.extend((*out_rgb, 255))

    def cell_g(row: int, col: int) -> float:
        return round(gains_g[row * LSC_COLS + col], 3)

    # Raw corner illumination ratio (for symmetry sanity check)
    tl = cells[0][1]
    tr = cells[LSC_COLS - 1][1]
    bl = cells[(LSC_ROWS - 1) * LSC_COLS][1]
    br = cells[LSC_CELLS - 1][1]
    ctr = cells[6 * LSC_COLS + 8][1]
    stats = {
        "mode": mode,
        "valid_markers": markers_ok,
        "grid": f"{LSC_COLS}x{LSC_ROWS}",
        "strength": LSC_STRENGTH,
        "max_gain": LSC_MAX_GAIN,
        "raw_center_g": round(ctr, 1),
        "raw_corners_g": [round(tl, 1), round(tr, 1), round(bl, 1), round(br, 1)],
        "applied_corner_gain_g": [
            cell_g(0, 0),
            cell_g(0, LSC_COLS - 1),
            cell_g(LSC_ROWS - 1, 0),
            cell_g(LSC_ROWS - 1, LSC_COLS - 1),
        ],
    }
    return bytes(rgba), stats


def write_ipa_yaml(path: pathlib.Path, entry: dict, af_step: tuple[int, int] | None) -> None:
    lines = [
        "# SPDX-License-Identifier: CC0-1.0",
        "# Generated from per-module factory EEPROM OTP calibration on PHB110.",
        "%YAML 1.1",
        "---",
        "version: 1",
        "algorithms:",
        "  - BlackLevel:",
        "      blackLevel: 4096",
        "  - Awb:",
    ]
    if entry.get("awb_5100k"):
        lines.append(f"      d50GainR: {entry['awb_5100k']['unitGainR']:.4f}")
        lines.append(f"      d50GainB: {entry['awb_5100k']['unitGainB']:.4f}")
    if entry.get("awb_3100k"):
        lines.append(f"      aGainR: {entry['awb_3100k']['unitGainR']:.4f}")
        lines.append(f"      aGainB: {entry['awb_3100k']['unitGainB']:.4f}")
    lines += [
        "  - Adjust:",
        "  - Agc:",
    ]
    if af_step and entry.get("af"):
        af = entry["af"]
        lines += [
            "  - Af:",
            f"      hyperfocal: {af['hyperfocal']}",
            f"      coarseMin: {af['coarseMin']}",
            f"      coarseMax: {af['coarseMax']}",
            f"      coarseStep: {af_step[0]}",
            f"      fineStep: {af_step[1]}",
            "      minContrast: 0.15",
        ]
    lines.append("...")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true", help="read and print summary without writing /etc or /usr/share")
    args = ap.parse_args()

    out_dir = pathlib.Path("/etc/salami/camera-eeprom")
    ipa_dir = pathlib.Path("/usr/share/libcamera/ipa/simple")
    if not args.dry_run:
        out_dir.mkdir(parents=True, exist_ok=True)
        os.chmod(out_dir, 0o755)

    summary = {"device": "PHB110", "source": "factory_eeprom_otp", "cameras": {}}
    for cam in CAMERAS:
        name = cam["name"]
        awb_blk, af_blk, lsc_raw = read_eeprom_blocks(cam)
        entry: dict = {
            "bus": f"i2c-{cam['bus']}",
            "addr": hex(cam["addr"]),
            "awb_5100k": decode_awb_pair(awb_blk, 0x00),        # 0x0020..0x0030
            "awb_3100k": decode_awb_pair(awb_blk, 0x24),        # 0x0044..0x0054
        }
        if cam["has_af"]:
            macro, inf, mid, flag = struct.unpack_from("<3HB", af_blk, 0x02)  # 0x0092..0x0098
            if flag == 0x01 and macro != 0xFFFF and inf != 0xFFFF:
                raw_bits = 12 if macro > 1023 else 10
                shift = 2 if raw_bits == 12 else 0
                m10 = macro >> shift
                i10 = inf >> shift
                h10 = (mid >> shift) if mid != 0xFFFF else ((i10 + m10) // 3)
                cmin = max(0, i10 - 40)
                cmax = min(1023, m10 + 36)
                hyp = max(cmin, min(cmax, h10))
                entry["af"] = {
                    "raw_bits": raw_bits,
                    "raw_macro_inf_mid": [macro, inf, mid],
                    "macro_10b": m10,
                    "infinity_10b": i10,
                    "mid_10b": h10,
                    "coarseMin": cmin,
                    "coarseMax": cmax,
                    "hyperfocal": hyp,
                }
        rgba, lsc_stats = decode_lsc(lsc_raw)
        entry["lsc"] = lsc_stats
        summary["cameras"][name] = entry

        if not args.dry_run:
            lsc_path = out_dir / f"{name}.lsc"
            lsc_path.write_bytes(rgba)
            os.chmod(lsc_path, 0o644)
            write_ipa_yaml(ipa_dir / f"{name}.yaml", entry, cam["af_step"])

    text = json.dumps(summary, indent=2) + "\n"
    if not args.dry_run:
        sp = out_dir / "summary.json"
        sp.write_text(text, encoding="utf-8")
        os.chmod(sp, 0o644)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
