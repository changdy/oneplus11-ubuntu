"""Import only the pinned Salami mode data into the 7.3.5 sensor driver."""
import hashlib
import re
import sys
from pathlib import Path


def convert(source, target):
    blob = source.read_bytes()
    if hashlib.sha256(blob).hexdigest() != "3c1c8f52ef5f15eb5bc69e9d97fffe9640f7e0708c98b0e2d5a7e5949adbfde8":
        raise ValueError("unknown salami-camera-cphy driver")
    mode = blob.decode().split("mode_8192x6144_regs[] = {", 1)[1].split("};", 1)[0]
    regs = [(int(a, 16), int(v, 16)) for a, v in re.findall(r"CCI_REG8\((0x\w+)\), (0x\w+)", mode)]
    # The mainline driver owns the final stream-enable write and its error path.
    if len(regs) != 184 or regs.pop() != (0x0100, 1) or 0x0100 in dict(regs):
        raise ValueError("unexpected mode select sequence")
    split = regs.index((0x0112, 10))

    def array(name, entries):
        code = "".join(f"\t{{ CCI_REG8(0x{addr:04x}), 0x{val:02x} }},\n" for addr, val in entries)
        return f"static const struct cci_reg_sequence {name}[] = {{\n" + code + "};\n\n"

    sensor = target.read_text()
    a = sensor.index("/*\n * Global init.")
    b = sensor.index("static const struct imx890_mode imx890_supported_modes[]")
    sensor = (sensor[:a] + "/* salami-camera-cphy 37cf951 imx890.c, GPL-2.0-only */\n" +
              array("imx890_init", regs[:split]) + array("imx890_4096x3072_mode", regs[split:]) +
              sensor[b:])
    target.write_text(sensor)
    print(f"Salami mode: {split} global, {len(regs)-split} mode, separate STREAMON")


if __name__ == "__main__":
    convert(*map(Path, sys.argv[1:]))
