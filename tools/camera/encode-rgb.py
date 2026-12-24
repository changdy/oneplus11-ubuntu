#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Cross-platform encoder for raw.cpp (.dim + .rgb) output."""
import argparse
from pathlib import Path
import sys
import tempfile

DEFAULT_LENSES = ("imx890", "imx581", "imx709", "s5k3p9")


def read_frame(stem: Path):
    dims = (stem.with_suffix(".dim")).read_text(encoding="ascii").strip().split()
    if len(dims) != 2:
        raise ValueError(f"Invalid dimension file: {stem.with_suffix('.dim')}")
    width, height = int(dims[0]), int(dims[1])
    if width <= 0 or height <= 0:
        raise ValueError(f"Non-positive dimensions: {width}x{height}")
    data = stem.with_suffix(".rgb").read_bytes()
    expected = width * height * 3
    if len(data) != expected:
        raise ValueError(f"Buffer mismatch for {stem}: got {len(data)}, expected {expected}")
    return width, height, data


def write_ppm(width: int, height: int, data: bytes, dest: Path):
    header = f"P6\n{width} {height}\n255\n".encode("ascii")
    dest.write_bytes(header + data)


def write_jpeg(width: int, height: int, data: bytes, stem: Path):
    try:
        from PIL import Image
    except ImportError as exc:
        raise SystemExit(
            "Pillow is required for --jpeg output. Install pillow or omit --jpeg to emit PPM."
        ) from exc
    image = Image.frombytes("RGB", (width, height), data)
    full = stem.with_suffix(".jpg")
    image.save(full, format="JPEG", quality=96)
    scale = 960.0 / max(width, height)
    if scale < 1.0:
        preview_size = (max(1, round(width * scale)), max(1, round(height * scale)))
        preview = image.resize(preview_size, Image.Resampling.LANCZOS)
    else:
        preview = image.copy()
    preview_path = stem.with_name(stem.name + "-preview.jpg")
    preview.save(preview_path, format="JPEG", quality=92)
    return full, preview_path


def self_test():
    with tempfile.TemporaryDirectory() as tmp:
        stem = Path(tmp) / "sample"
        width, height = 4, 3
        rgb = bytes((x * 60 + y * 20) % 256 for y in range(height) for x in range(width) for _ in range(3))
        stem.with_suffix(".dim").write_text(f"{width} {height}\n", encoding="ascii")
        stem.with_suffix(".rgb").write_bytes(rgb)
        w, h, data = read_frame(stem)
        assert (w, h, data) == (width, height, rgb)
        ppm = stem.with_suffix(".ppm")
        write_ppm(w, h, data, ppm)
        expected_header = b"P6\n4 3\n255\n"
        blob = ppm.read_bytes()
        assert blob == expected_header + rgb
        stem.with_suffix(".rgb").write_bytes(rgb[:-1])
        try:
            read_frame(stem)
        except ValueError:
            pass
        else:
            raise AssertionError("Expected buffer mismatch rejection")
    print("PASS encode-rgb PPM and bounds self-test")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Encode raw.cpp RGB24 output to PPM or JPEG.")
    parser.add_argument("directory", nargs="?", type=Path, help="Directory holding <lens>.dim/.rgb")
    parser.add_argument("--lenses", nargs="+", default=list(DEFAULT_LENSES))
    parser.add_argument("--jpeg", action="store_true", help="Write JPEG + 960px preview (needs Pillow)")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args(argv)
    if args.self_test:
        self_test()
        return 0
    if args.directory is None:
        parser.error("directory is required unless --self-test is given")
    for lens in args.lenses:
        stem = args.directory / lens
        width, height, data = read_frame(stem)
        if args.jpeg:
            full, preview = write_jpeg(width, height, data, stem)
            print(f"{full.name} {width}x{height} -> {preview.name}")
        else:
            ppm = stem.with_suffix(".ppm")
            write_ppm(width, height, data, ppm)
            print(f"{ppm.name} {width}x{height}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
