"""Check the built-in PHB110 DTB independently of the virtual test machine."""
from pathlib import Path
import runpy
import struct
import sys


def cells(*values):
    return struct.pack(f">{len(values)}I", *values)


def tree(blob):
    magic, size, cursor, strings = struct.unpack_from(">4I", blob)
    if magic != 0xd00dfeed or size != len(blob):
        raise ValueError("bad DTB header")
    nodes, path = {}, []
    while cursor < size:
        tag, = struct.unpack_from(">I", blob, cursor)
        cursor += 4
        if tag == 1:
            end = blob.index(0, cursor)
            path.append(blob[cursor:end].decode())
            nodes["/".join(path)] = {}
            cursor = end + 1
        elif tag == 2:
            path.pop()
        elif tag == 3:
            length, key = struct.unpack_from(">II", blob, cursor)
            cursor += 8
            name = blob[strings + key:blob.index(0, strings + key)].decode()
            nodes["/".join(path)][name] = blob[cursor:cursor + length]
            cursor += length
        elif tag == 9 and not path:
            return nodes
        elif tag != 4:
            raise ValueError(f"bad DTB token {tag}")
        cursor = (cursor + 3) & ~3
    raise ValueError("incomplete DTB")


def verify(out):
    pair = runpy.run_path(str(Path(__file__).resolve().parents[2] / "peripherals/phb110-voice-pair.py"))
    blob = (out / "salami.dtb").read_bytes()
    pair["builtin"]((out / "Image").read_bytes(), out / "System.map", blob)
    dt = tree(blob)
    providers = {n["phandle"]: p for p, n in dt.items() if "phandle" in n}
    cci = "/soc@0/cci@ac15000"
    isp = "/soc@0/isp@acb7000"
    cam = cci + "/i2c-bus@0/camera@10"
    sensor = dt[cam]
    for path in (cci, isp, cam):
        assert dt[path]["status"] == b"okay\0", path
    aux = next((s[4:].split() for s in (out / "SOURCES.txt").read_text().splitlines() if s.startswith("aux=")), [])
    assert dt[cci + "/i2c-bus@1"]["status"] == (b"okay\0" if "imx581" in aux else b"disabled\0")
    for model in aux:
        bus, master, addr, clock, reset, phy, link, expected = {
            "s5k3p9": (16, 1, 0x10, 103, 120, 4, 563200000,
                       [("n4", 2800000), ("n2", 1056000), ("n5", 1800000)]),
            "imx581": (15, 1, 0x1a, 97, 118, 1, 421200000,
                       [("n3", 2896000), ("n1", 1104000), ("n5", 1800000),
                        ("n6", 2800000), ("aux", 1824000)]),
            "imx709": (16, 0, 0x1a, 95, 119, 3, 379800000,
                       [("n7", 2904000), ("m2", 816000), ("n5", 1800000)]),
        }[model]
        controller = f"/soc@0/cci@ac{bus}000"
        path = f"{controller}/i2c-bus@{master}/camera@{addr:x}"
        n = dt[path]
        assert dt[controller]["status"] == b"okay\0" and n["reg"] == cells(addr)
        assert n["compatible"].endswith(b"," + model.encode() + b"\0")
        assert n["clocks"] == n["assigned-clocks"] and n["clocks"][4:] == cells(clock)
        assert n["assigned-clock-rates"] == cells(19200000) and n["reset-gpios"][4:] == cells(reset, 1)
        pin = {4: 104, 1: 101, 3: 100}[phy]
        assert dt[providers[n["pinctrl-0"]] + "/mclk-pins"]["pins"] == f"gpio{pin}\0".encode()
        for key, (ldo, uv) in zip(("vana", "vdig", "vio", "vaf", "v_custom1"), expected):
            path_rail = providers[n[f"cam_{key}-supply"]]
            rail = dt[path_rail]
            if ldo == "aux":
                assert rail["gpio"][4:] == cells(4, 0) and "enable-active-high" in rail
                assert providers[rail["gpio"][:4]].endswith("/pmic@2/gpio@8800")
            else:
                parent, index = path_rail.rsplit("/", 1)
                assert index == "ldo"+ldo[1] and dt[parent]["qcom,pmic-id"] == ldo[0].encode()+b"\0"
                assert rail["regulator-initial-mode"] == cells(3)
            assert rail["regulator-min-microvolt"] == cells(uv)
            assert rail["regulator-max-microvolt"] == cells(2904000 if ldo == "n3" else uv)
        x, y = dt[path+"/port/endpoint"], dt[isp+f"/ports/port@{phy}/endpoint"]
        assert x["link-frequencies"] == cells(0, link)
        for ep, other in ((x, y), (y, x)):
            assert ep["remote-endpoint"] == other["phandle"]
            assert ep["bus-type"] == cells(1 if phy == 1 else 4)
            assert ep["data-lanes"] == cells(*range(3 if phy == 1 else 4))
            if phy != 1:
                assert ep["clock-lanes"] == cells(4)
        print(f"PASS {model} CCI{bus-15}.{master} CSIPHY{phy}, rails, clock and reset")
    assert sensor["reg"] == cells(0x10) and sensor["compatible"] == b"sony,imx890\0"
    assert sensor["clocks"] == sensor["assigned-clocks"]
    assert dt[providers[sensor["clocks"][:4]]]["compatible"] == b"qcom,sm8550-camcc\0"
    assert sensor["clocks"][4:] == cells(99) and sensor["assigned-clock-rates"] == cells(19200000)
    assert b"qcom,sm8550-tlmm\0" in dt[providers[sensor["reset-gpios"][:4]]]["compatible"]
    assert sensor["reset-gpios"][4:] == cells(117, 1)
    assert dt[providers[sensor["pinctrl-0"]] + "/mclk2-pins"]["pins"] == b"gpio102\0"
    rails = {
        "cam_vana": ("m", 3, 2800000), "cam_v_custom1": ("m", 5, 1800000),
        "cam_vdig": ("m", 1, 1104000), "cam_vio": ("n", 5, 1800000),
        "cam_vaf": ("m", 6, 2800000), "cam_v_custom2": ("m", 4, 2800000),
    }
    for name, (pmic, index, uv) in rails.items():
        provider = providers[sensor[name + "-supply"]]
        parent, ldo = provider.rsplit("/", 1)
        assert dt[parent]["compatible"] == b"qcom,pm8010-rpmh-regulators\0"
        assert dt[parent]["qcom,pmic-id"] == pmic.encode() + b"\0" and ldo == f"ldo{index}"
        assert dt[provider]["regulator-initial-mode"] == cells(3), name
        for limit in ("min", "max"):
            assert dt[provider][f"regulator-{limit}-microvolt"] == cells(uv), name
    for supply, ldo, low, high in (("phy", "ldo1", 880000, 912000), ("pll", "ldo3", 1200000, 1200000)):
        provider = providers[dt[isp][f"vdda-{supply}-supply"]]
        parent, name = provider.rsplit("/", 1)
        assert dt[parent]["qcom,pmic-id"] == b"e\0" and name == ldo
        assert dt[provider]["regulator-min-microvolt"] == cells(low)
        assert dt[provider]["regulator-max-microvolt"] == cells(high)
    a, b = dt[cam + "/port/endpoint"], dt[isp + "/ports/port@2/endpoint"]
    assert dt[isp + "/ports/port@2"]["reg"] == cells(2)
    for ep, remote in ((a, b), (b, a)):
        assert ep["remote-endpoint"] == remote["phandle"]
        assert ep["bus-type"] == cells(1) and ep["data-lanes"] == cells(0, 1, 2)
    salami = "mode=salami" in (out / "SOURCES.txt").read_text().splitlines()
    assert a["link-frequencies"] == cells(0, 537600000 if salami else 708000000)
    print("PASS embedded PHB110 DTB, CCI0 0x10, six PM8010 rails, MCLK2/reset, CSIPHY2 L1E/L3E and three trios")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("assertions required")
    verify(Path(sys.argv[1]))
