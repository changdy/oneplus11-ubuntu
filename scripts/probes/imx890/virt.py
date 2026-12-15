"""Feed the actual DTB's address, clock, voltages and C-PHY endpoint to virt."""
from pathlib import Path
import sys

from verify import tree


build, virt, scenario = sys.argv[1:]
dt = tree((Path(build) / "salami.dtb").read_bytes())
providers = {n["phandle"]: n for n in dt.values() if "phandle" in n}
path = "/soc@0/cci@ac15000/i2c-bus@0/camera@10"
if scenario in ("s5k3p9", "imx581", "imx709"):
    path, = [p for p, n in dt.items() if n.get("compatible", b"").endswith(b"," + scenario.encode() + b"\0")]
sensor = dt[path]
ep = dt[path + "/port/endpoint"]
start, tail = Path(virt).read_text().rsplit("};", 1)
assert not tail.strip()
print(start)
supplies = []
for key, value in sensor.items():
    if not key.endswith("-supply") or (key == "cam_vaf-supply" and scenario == "no-vaf"):
        continue
    uv = int.from_bytes(providers[value]["regulator-min-microvolt"])
    rail = key.removesuffix("-supply")
    print(f'''{rail}: regulator-{rail} {{
        compatible = "regulator-fixed";
        regulator-name = "{rail}";
        regulator-min-microvolt = <{uv}>;
        regulator-max-microvolt = <{uv}>;
    }};''')
    supplies.append(f"{key} = <&{rail}>;")
lanes = "0 1" if scenario == "wrong-trios" else " ".join(str(x) for x in ep["data-lanes"][3::4])
clock = "clock-lanes = <4>;" if "clock-lanes" in ep else ""
compatible = sensor["compatible"][:-1].decode()
print(f'''
    mclk: camera-clock {{
        compatible = "fixed-clock";
        #clock-cells = <0>;
        clock-frequency = <{int.from_bytes(sensor["assigned-clock-rates"])}>;
    }};
    salami-virtual-camera {{
        compatible = "salami,test-imx890-i2c";
        #address-cells = <1>;
        #size-cells = <0>;
        camera@{int.from_bytes(sensor["reg"]):x} {{
            compatible = "{compatible}";
            reg = <{int.from_bytes(sensor["reg"])}>;
            clocks = <&mclk>;
            {" ".join(supplies)}
            port {{
                endpoint {{
                    bus-type = <{int.from_bytes(ep["bus-type"])}>;
                    {clock}
                    data-lanes = <{lanes}>;
                    link-frequencies = /bits/ 64 <{int.from_bytes(ep["link-frequencies"])}>;
                }};
            }};
        }};
    }};
}};
''')
