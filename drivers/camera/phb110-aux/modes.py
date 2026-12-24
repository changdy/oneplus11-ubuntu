"""Extract only the verified PHB110 .831 RAW10 modes into a private build."""
import hashlib
from pathlib import Path
import re
import runpy
import struct
import sys

PARSER = Path("references/oneplus-negroni-arch-linux/scripts/inspect-camera-sensormodule.py")
FILES = {
    "s5k3p9": ("sunny", "b0c3427a39c25938927800dd5abae2cd2d2454ad47593228b5b87726f4dfeea3",
               0x10, 0x3109, 1152, 1524, 326, 72, 2304, 1728, 6144, 3008, 4),
    "imx581": ("qtech", "d02eabed78540bb2ebd818630aa3bce1b06c06302b52a59e0ea923990689707b",
               0x1a, 0x0581, 2160, 171, 391, 94, 4000, 3000, 7872, 3706, 3),
    "imx709": ("qtech", "49fce789a8d466b8b2949e759b8007a3600719b184ffca0f8f65c8df77aa37ab",
               0x1a, 0x0709, 3741, 1503, 504, 130, 3136, 2352, 11760, 2432, 4),
}
# 0..8 are the COS15 sensor power enums. The regulator values are flags.
POWER = {
    "s5k3p9": ([1, 2, 3, 8, 0], [0, 8, 3, 2, 1]),
    "imx581": ([1, 6, 2, 3, 4, 0, 8], [8, 0, 3, 2, 4, 6, 1]),
    "imx709": ([8, 1, 2, 3, 8, 0], [0, 8, 3, 2, 1]),
}


def decode(root, kernel, sensor, name):
    vendor, digest, addr, chip, init, ni, mode, nm, w, h, hts, vts, lanes = FILES[name]
    bin_path = root / f"com.qti.sensormodule.{vendor}_{name}.bin"
    if not bin_path.is_file():
        raise FileNotFoundError(
            f"Missing stock sensor module {bin_path}. "
            "Set SALAMI_CAMERA_ODM_DIR to the local directory containing the three verified "
            "COS15 PHB110_15.0.0.831(CN01) com.qti.sensormodule.*.bin files."
        )
    data = bin_path.read_bytes()
    assert hashlib.sha256(data).hexdigest() == digest
    obj = sensor(data)
    hdr = obj.words(obj.by_id[1])
    samsung = name == "s5k3p9"
    assert hdr[11:16] == [addr * 2, 2, 2, 0 if samsung else 0x16, chip]
    assert obj.payload(obj.by_id[hdr[4]]).rstrip(b"\0") == name.encode()
    entry = next(n for n in obj.nodes if n["name"] == "resolutionData")
    # Fixed 332-byte per-mode descriptor. Index 1 is the 30 fps binned mode.
    fields = obj.words(entry)[83:166]
    assert fields[12:14] == [hts, vts] and fields[23] == lanes
    assert fields[30:32] == [nm, mode] and fields[27] == (lanes == 3)
    assert obj.leaf(fields[9], "streamConfiguration")[2:8] == [43, 0, 0, w, h, 10] or (
        name == "imx709" and obj.leaf(fields[9], "streamConfiguration")[2:8] == [43, 0, 112, w, h, 10])
    assert struct.unpack_from("<d", obj.payload(entry), 332+76)[0] == 30
    assert obj.by_id[init-1]["name"] == "initSettings"
    lines = []
    for seq, expected, direction in zip(obj.inspect()["power_sequences"], POWER[name], ("up", "down"), strict=True):
        steps = seq["steps"]
        assert [s["type_raw"] for s in steps] == expected
        lines.append(f"static const struct step {name}_{direction}[] = {{")
        for step in steps:
            kind, val, delay = (step[k] for k in ("type_raw", "value_raw", "delay_raw"))
            assert delay in (0, 1) and val in (0, 1, 19200000)
            if kind == 0:
                assert val == (19200000 if direction == "up" else 0)
            lines.append(f"    {{ {kind}, {int(bool(val))}, {delay} }},")
        lines.append("};")
    for index, count, label in ((init, ni, "init"), (mode, nm, "mode")):
        records = obj.registers(obj.by_id[index])
        assert len(records) == count
        pairs = []
        lines.append(f"static const struct setting {name}_{label}[] = {{")
        for i, r in enumerate(records):
            assert r["operation"] == 0 and r["address_bytes"] == 2
            assert r["data_bytes"] == (2 if samsung else 1) and not r["slave_address_raw"]
            assert len(r["values"]) == 1 and r["address"] != 0x0100
            delay = 3000 if samsung and index == init and i == 3 else 0
            assert r["delay_us"] == [delay]
            a, value = r["address"], r["values"][0]
            pairs.append((a, value))
            lines.append(f"    {{ 0x{a:04x}, 0x{value:04x}, {delay} }},")
        lines.append("};")
        if samsung:
            names = ["init_0", "init_1"] if index == init else ["2304x1728_mode"]
            source = (kernel / "drivers/media/i2c/s5k3p9.c").read_text()
            actual = [(int(a,16), int(v,16)) for part in names
                      for a, v in re.findall(r"CCI_REG16\((0x\w+)\), (0x\w+)",
                          source.split(f"s5k3p9_{part}[] = {{")[1].split("};")[0])]
            assert pairs == actual
        elif index == mode:
            regs = dict(pairs)
            def word(a):
                return (regs[a] << 8) | regs[a+1]
            assert [word(a) for a in (0x112, 0x340, 0x342, 0x34c, 0x34e)] == [0xa0a, vts, hts, w, h]
            assert regs[0x114] == lanes - 1
            freq = 19200000 * word(0x30e) // (2 * regs[0x30b] * regs[0x30d])
            assert freq == (421200000 if name == "imx581" else 379800000)
    print(f"{name} {digest} address={addr:#x} ID={chip:#06x} init={ni} mode={nm} RAW10 {w}x{h}")
    return "\n".join(lines)


if __name__ == "__main__":
    if not __debug__:
        sys.exit("run without -O")
    root, kernel, dest = map(Path, sys.argv[1:])
    assert hashlib.sha256(PARSER.read_bytes()).hexdigest() == "ec2ccaf1aaba1c63ae521ccc9316d4d8af202d2e3a2c0f79a589bd1f50470e6d"
    sensor = runpy.run_path(str(PARSER))["SensorModule"]
    body = "\n".join(decode(root, kernel, sensor, n) for n in FILES)
    with dest.open("x") as file:
        file.write(body + "\n")
