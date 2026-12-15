"""Compare QEMU register writes with the selected Salami tables, in order."""
import re
import subprocess
import sys
from pathlib import Path

OSS = "0241347436d48df011e2a6f6fe2d8740c26a379c"
VENDOR = Path("references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550")
PHY = "vendor/qcom/opensource/camera-kernel/drivers/cam_sensor_module/cam_csiphy"


def source(path):
    return subprocess.check_output(
        ["git", "-c", f"safe.directory={VENDOR.resolve()}", "-C", VENDOR, "show", f"{OSS}:{path}"],
        text=True,
    )


def table(header, name):
    body = header.split(name + "[] = {", 1)[1].split("};", 1)[0]
    return [(int(a, 16), int(v, 16)) for a, v in re.findall(r"\{\s*(0x\w+),\s*(0x\w+),", body)]


def verify(build, log):
    ref = (build / "camss-csiphy-v212-cphy.h").read_text()
    common = table(ref, "cphy_v212_common")
    fixed = table(ref, "cphy_v212_3ph_regs")
    start, count = map(int, re.search(r"\{ 1500, &cphy_v212_datarate_flat\[(\d+)\], (\d+) \}", ref).groups())
    rate = table(ref, "cphy_v212_datarate_flat")[start:start + count]
    assert len(common) == 4 and len(fixed) == 69 and len(rate) == 36
    # Salami uses V212_ENHANCE, distinct from MAIN_ENHANCE and CROW_ENHANCE.
    values = {0x278: 0x45, 0x26c: 0x0d, 0x28c: 0x30, 0x270: 0}
    overrides = {reg + offset: val for reg, val in values.items() for offset in (0, 0x400, 0x800)}
    stock = [(reg, overrides.get(reg, val)) for reg, val in rate]
    assert sum(a != b for a, b in zip(stock, rate)) == 12
    if (VENDOR / ".git").exists():
        dts = source("vendor/qcom/proprietary/camera-devicetree/oplus/salami_camera_overlay_common.dtsi")
        phy = dts.split("cam_csiphy2: ", 1)[1].split("};", 1)[0]
        assert all(x in phy for x in ("qcom,csiphy-v2.1.2-enhance", "<&L1E>", "<&L3E>"))
        header = source(f"{PHY}/include/cam_csiphy_2_1_2_hwreg.h")
        enhance = source(f"{PHY}/include/cam_csiphy_2_1_2_hwreg_enhance.h")
        assert common == table(header, "csiphy_common_reg_2_1_2")
        assert fixed == table(header, "csiphy_3ph_v2_1_2_reg")
        assert stock == table(enhance, "datarate_212_1p5Gsps_enhance")
        print(f"PASS OnePlusOSS {OSS[:9]} V212_ENHANCE, 4 common, 36 rate, 69 fixed values")
    else:
        print("SKIP optional OnePlusOSS checkout absent, testing the pinned reference plus Salami values")
    salami = "mode=salami" in (build / "SOURCES.txt").read_text().splitlines()
    print("Checking Salami reference 1500 preset" if salami else "Checking V212_ENHANCE 1500 preset")
    expected = common + [(0x1000, 1)] + (rate if salami else stock) + fixed + [(0x1014, 0x2a), (0x1000, 0x0e)]
    compare = "rx=compare" in (build / "SOURCES.txt").read_text().splitlines()
    if compare:
        expected += table(ref, "cphy_v212_irq_regs")
    expected += [(0x1000 + 4 * n, 0) for n in range(11, 22)] + [(0x1014, 0), (0x1018, 0)]
    cases = [expected]
    if compare:
        native = [(reg, 0x35 if reg in (0x20c, 0x60c, 0xa0c) else val) for reg, val in stock]
        cases.append(expected[:5] + native + expected[5 + len(rate):])
    text = log.read_text(errors="replace")
    aux = any(line.startswith("aux=") for line in (build / "SOURCES.txt").read_text().splitlines())
    if aux:
        assert text.count("PASS auxiliary D-PHY calibration filter and fallback") == len(cases)
        if (VENDOR / ".git").exists():
            entries = header.split("csiphy_2ph_v2_1_2_reg[] = {", 1)[1].split("};", 1)[0]
            flags = re.findall(r"CSIPHY_\w+", entries)
            assert flags[-16:] == ["CSIPHY_SKEW_CAL"] * 16 and "CSIPHY_SKEW_CAL" not in flags[:-16]
        print("PASS auxiliary D-PHY calibration filter and fallback")
        for phy, path in ((4, 0), (1, 1), (3, 2)):
            assert text.count(f"PASS auxiliary PHY{phy} -> VFE{path} RDI0 ACK, stop and reopen") == len(cases)
        print("PASS auxiliary PHY4/1/3 to VFE0/1/2")
    if "stop=quiesce" in (build / "SOURCES.txt").read_text().splitlines():
        for path in (2, 3):
            repeats = 2 if aux and path == 2 else 1
            assert text.count(f"PASS simulated VFE{path} stop, drain, late IRQ and rearm") == repeats * len(cases)
        print("PASS VFE2/VFE3 stop, late interrupt and reopen")
    if "stream=ack-first" in (build / "SOURCES.txt").read_text().splitlines():
        for path in (2, 3):
            assert text.count(f"PASS simulated VFE{path} ACK before refill") == len(cases)
        print("PASS VFE2/VFE3 interrupt acknowledgement before refill")
    if "refill=compare" in (build / "SOURCES.txt").read_text().splitlines():
        for path in (2, 3):
            assert text.count(f"PASS simulated VFE{path} refill timing modes 1,2,3") == len(cases)
        print("PASS both initial update counts and ACK timings")
    if "rup=after-rx" in (build / "SOURCES.txt").read_text().splitlines():
        assert text.count("PASS simulated RX then RUP then RDI0 start, full and Lite") == len(cases)
        for path in (2, 3):
            assert text.count(f"PASS simulated VFE{path} queue, RUP-only IRQ, two completions and refills") == len(cases)
        print("PASS VFE2/VFE3 simulated queue, IRQ and refill")
        print("PASS RX before initial RUP, then RDI0 start")
    recorded = re.findall(r"CAMRX (\d+) ([0-9a-f]+) ([0-9a-f]+)", text)
    assert "CAMRX PASS 0x2a 0x210 0x01302102 disabled" in text
    assert len(recorded) == sum(map(len, cases)), len(recorded)
    for case in cases:
        for idx, ((n, reg, val), target) in enumerate(zip(recorded, case)):
            assert idx == int(n) and (int(reg, 16), int(val, 16)) == target, (n, reg, val, target)
        recorded = recorded[len(case):]
    print(f"PASS CSIPHY2 {len(expected)} simulated writes including shutdown, CSID2 rx_cfg0=0x01302102, profiles={len(cases)}")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("assertions required")
    verify(*map(Path, sys.argv[1:]))
