#!/usr/bin/env python3
"""Resolve ICC endpoints from the packaged DTB and enumerate SM8550 BCM overlap."""
from collections import defaultdict, deque
from pathlib import Path
import os
import re
import subprocess
import sys

src, dtb, command_db = map(Path, sys.argv[1:])
dts = subprocess.check_output([os.environ.get("DTC", "dtc"), "-q", "-I", "dtb", "-O", "dts", dtb], text=True)
sm = (src / "drivers/interconnect/qcom/sm8550.c").read_text()
header = (src / "include/dt-bindings/interconnect/qcom,sm8550-rpmh.h").read_text()
ids = {name: int(number) for name, number in re.findall(r"^#define\s+(\w+)\s+(\d+)\s*$", header, re.M)}
addresses = {name: int(addr, 16) for addr, name in
             re.findall(r"^(0x[0-9a-f]+): (\w+)\s", command_db.read_text(), re.M)}
links = {}
for name, node in re.findall(r"^static struct qcom_icc_node (\w+) = {\n(.*?)^\};", sm, re.M | re.S):
    neighbors = re.search(r"\.link_nodes\s*=\s*{([^}]*)}", node, re.S)
    links[name] = re.findall(r"&(\w+)", neighbors[1]) if neighbors else []
bcms = defaultdict(set)
for bcm in re.findall(r"^static struct qcom_icc_bcm \w+ = {\n(.*?)^\};", sm, re.M | re.S):
    name = re.search(r'\.name\s*=\s*"(\w+)"', bcm)[1]
    payload = re.search(r"\.nodes\s*=\s*{([^}]*)}", bcm, re.S)[1]
    for link in re.findall(r"&(\w+)", payload):
        bcms[link].add(name)

descriptors = dict(re.findall(r'"(qcom,sm8550-[\w-]+)",\s*\.data = &(\w+)', sm))
assert len(descriptors) == 14
nodes_by_compat = {}
for compat, symbol in descriptors.items():
    descriptor = re.search(rf"^static const struct qcom_icc_desc {symbol} = {{\n(.*?)^\}};",
                           sm, re.M | re.S)[1]
    array = re.search(r"\.nodes\s*=\s*(\w+)", descriptor)[1]
    members = re.search(rf"^static struct qcom_icc_node \* const {array}\[\] = {{\n(.*?)^\}};",
                        sm, re.M | re.S)[1]
    nodes_by_compat[compat] = {ids[symbol]: node for symbol, node in
                               re.findall(r"\[(\w+)\]\s*=\s*&(\w+)", members)}

properties = {}
names = []
key = None
for line in dts.splitlines():
    line = line.strip()
    if line.endswith(" {"):
        names.append(line[:-2])
        key = "/".join(names).replace("//", "/")
        properties[key] = {}
    elif line == "};":
        names.pop()
        key = "/".join(names).replace("//", "/")
    elif line.endswith(";") and "=" in line:
        name, value = line[:-1].split("=", 1)
        properties[key][name.strip()] = value.strip()

def cells(prop):
    return [int(value, 0) for value in re.findall(r"0x[0-9a-f]+|\b\d+\b", prop)]

phandles = {cells(props["phandle"])[0]: (path, props)
            for path, props in properties.items() if "phandle" in props}

def endpoints(entry):
    at = 0
    while at < len(entry):
        path, props = phandles[entry[at]]
        size = cells(props["#interconnect-cells"])[0]
        compatibles = re.findall(r'"([^"]+)"', props["compatible"])
        compat = next((name for name in compatibles if name in descriptors), None)
        node = nodes_by_compat[compat][entry[at + 1]] if compat else None
        yield node, path, entry[at + 2] if size > 1 else 0
        at += 1 + size

def route(start, end):
    todo = deque([(start,)])
    seen = {start}
    while todo:
        steps = todo.popleft()
        if steps[-1] == end:
            return steps
        for link in links[steps[-1]]:
            if link not in seen:
                seen.add(link)
                todo.append((*steps, link))
    raise ValueError(f"No route from {start} to {end}")

target = re.compile(r"/(?:display-subsystem@ae00000|display-controller@ae01000|"
                    r"gpu@3d00000|video-codec@aa00000|ufshc@1d84000|usb@a600000|"
                    r"pcie@[^/]+|ipa@[^/]+|gmu@[^/]+|cpu@0|cpu@100|cpu@700)$")
blocked = {"MC0", "SH0", "SH1", "ACV"}
for path, props in properties.items():
    if "interconnects" not in props or not target.search(path):
        continue
    if props.get("status") == '"disabled"':
        continue
    print(path, props.get("compatible", ""))
    endpoints_for_node = list(endpoints(cells(props["interconnects"])))
    assert len(endpoints_for_node) % 2 == 0
    labels = re.findall(r'"([^"]+)"', props.get("interconnect-names", ""))
    assert not labels or len(labels) == len(endpoints_for_node) // 2
    for idx, (start, end) in enumerate(zip(endpoints_for_node[::2], endpoints_for_node[1::2])):
        if not start[0] or not end[0]:
            assert not start[0] and not end[0]
            print(f"  {labels[idx] if labels else idx}: other provider {start[1]} -> {end[1]}")
            continue
        steps = route(start[0], end[0])
        votes = set().union(*(bcms[step] for step in steps))
        print(f"  {labels[idx] if labels else idx}: tag={start[2]:#x}/{end[2]:#x}; "
              + " -> ".join(steps))
        print("    BCM: " + " ".join(f"{item}={addresses[item]:#x}" for item in sorted(votes)))
        for label in ("MM0", "MM1"):
            print(f"    {label} stall overlap: " + " ".join(sorted(votes & (blocked | {label}))))
