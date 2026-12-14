#!/usr/bin/env python3
"""Resolve AArch64 PLT calls through relocations and verify the SMS timeout."""

import functools
import re
import subprocess
import sys


def command(*args):
    return subprocess.check_output(args, encoding="utf-8", errors="replace")


def verify(path):
    relocations = command("aarch64-linux-gnu-readelf", "-Wr", path)
    imports = {
        int(address, 16): symbol
        for address, symbol in re.findall(
            r"(?m)^([a-fA-F0-9]+)\s+\S+\s+R_AARCH64_JUMP_SLOT\s+\S+\s+(\S+)", relocations
        )
    }
    disassembly = command("aarch64-linux-gnu-objdump", "-d", path)
    instructions = [
        (int(address, 16), int(word, 16), text.strip())
        for address, word, text in re.findall(
            r"(?m)^\s*([a-fA-F0-9]+):\s*([a-fA-F0-9]{8})\s+([^\n]+)", disassembly
        )
    ]
    code = {address: word for address, word, _ in instructions}

    @functools.lru_cache(maxsize=None)
    def called_import(target):
        if code.get(target) == 0xD503245F:
            target += 4
        adrp, ldr = code.get(target, 0), code.get(target + 4, 0)
        if adrp & 0x9F00001F != 0x90000010 or ldr & 0xFFC003FF != 0xF9400211:
            return None
        pages = ((adrp >> 5 & 0x7FFFF) << 2) | (adrp >> 29 & 3)
        if pages & (1 << 20):
            pages -= 1 << 21
        got = (target & ~0xFFF) + (pages << 12) + ((ldr >> 10 & 0xFFF) << 3)
        return imports.get(got)

    calls = {}
    for index, (address, word, _) in enumerate(instructions):
        if word & 0x7C000000 != 0x14000000:
            continue
        offset = word & 0x3FFFFFF
        if offset & (1 << 25):
            offset -= 1 << 26
        symbol = called_import(address + offset * 4)
        if symbol:
            calls[index] = symbol

    sends = [index for index, symbol in calls.items() if symbol == "mm_sms_send"]
    assert len(sends) == 1, f"expected one SMS send call, found {len(sends)}"
    send = sends[0]
    setters = [
        index for index in range(max(0, send - 30), send)
        if calls.get(index) == "g_dbus_proxy_set_default_timeout"
    ]
    assert len(setters) == 1, "SMS send path lacks the expected timeout setter"
    setter = setters[0]
    constant = [
        index for index in range(max(0, setter - 8), setter)
        if re.search(r"\bw1,\s*#(?:0x7fffffff|2147483647)\b", instructions[index][2], re.I)
    ]
    assert constant, "SMS proxy timeout setter did not receive G_MAXINT"
    print("ARM64 SMS call path verified by dynamic relocations:")
    print(f"  {instructions[constant[-1]][0]:#x}: {instructions[constant[-1]][2]}")
    print(f"  {instructions[setter][0]:#x}: g_dbus_proxy_set_default_timeout")
    print(f"  {instructions[send][0]:#x}: mm_sms_send")


if __name__ == "__main__":
    verify(sys.argv[1])
