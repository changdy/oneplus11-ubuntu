#!/usr/bin/env python3
"""Render the single-boot overlay from the exact inspected vendor inputs."""
import argparse
import hashlib
from pathlib import Path

RULE_PATH = Path("usr/lib/udev/rules.d/60-persistent-v4l.rules")
HELPER_PATH = Path("usr/lib/udev/v4l_id")
RULE_SHA = "d5a6c72c7c3a50e251f74c15672a47f63674aa12eda64086a7daffa49c4c55f8"
HELPER_SHA = "40796ee432632840b77c592c64f1c2fc9d4f961bc4072b95056b405edebc60bf"
IMPORT = b'IMPORT{program}="v4l_id $devnode"\n'
# The greeter can cause a second round of device events. Keep the same
# identity checks on both paths and record the last successful action in udev.
MATCH = (
    'ACTION=="add|change", KERNEL=="video[0-9]*", ENV{MAJOR}=="81", '
    'DEVPATH=="/devices/platform/soc@0/aa00000.video-codec/video4linux/video[0-9]*", '
    'SUBSYSTEMS=="platform", KERNELS=="aa00000.video-codec", DRIVERS=="qcom-iris", '
    'ATTRS{modalias}=="of:Nvideo-codecT(null)Cqcom,sm8550-iris", '
    'ATTR{name}=="qcom-iris-decoder|qcom-iris-encoder", '
    'TEST=="/run/salami-iris-udev/boot-id", '
    'IMPORT{program}="/run/salami-iris-udev/identify $attr{name} $attr{index}", '
    'ENV{SALAMI_IRIS_IDENTIFIED}="$env{ACTION}", '
    'GOTO="salami_iris_v4l_identified"\n'
).encode("ascii")
LABEL = b'LABEL="salami_iris_v4l_identified"\n'


def verified_file(root, relative, expected):
    path = root / relative
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != expected:
        raise ValueError(f"{relative}: SHA-256 differs from recorded trial")
    return data


TEMPLATES = Path(__file__).resolve().parent / "initramfs"
WP_FILES = {
    "usr/bin/wireplumber": "62a01dd422e4556f6502babadc71fdb408ae5d3ae6b14375c09642e2715cdf40",
    "usr/lib/systemd/user/wireplumber.service": "30d32b5ec8de2af65d60016dba5b8d6633704e4a969576bb1622ea4dc0b5a056",
    "usr/share/wireplumber/wireplumber.conf": "f031e5ddb6058609948c1d896c96f94b8959df96a00c89d688f11a0ff583b590",
    "usr/share/wireplumber/scripts/monitors/v4l2/create-device.lua":
        "454921be4bde96c08be0fc8befb6713d94f4eda17c13ce905c77e907fef77d82",
    "usr/lib/aarch64-linux-gnu/spa-0.2/v4l2/libspa-v4l2.so":
        "4e617bc37c09baf0fe42e715c738986451acd74f477e277e05ec642ee06d6c24",
}
# Only the inspected PHB110 module pairs have a known QUERYCAP projection.
# Each entry pins the handoff script, module bytes and the running module ID.
INPUTS = {
    # Internal #4 with the working Dec 10 display module.
    "4bc4ffcfc6d9abd3b9055b106fcd9765344a96fc386882a39767a84476794b60": (
        "74696e0d25f17466517da183bd96b29c14a9ce78480843b8b7d4462647693116",
        "43fa93b6dabc318ebbe6bd7aedb79b1548ed4072",
        b"for m in dev proc sys run; do mount --move",
    ),
    # Same driver, with the root marker and init rechecked after journal replay.
    "b60e95cfe045936e6b35e0b7d33f1aa43f74da72b56b03078ff5f33ea9eb4f85": (
        "74696e0d25f17466517da183bd96b29c14a9ce78480843b8b7d4462647693116",
        "43fa93b6dabc318ebbe6bd7aedb79b1548ed4072",
        b"for m in dev proc sys run; do mount --move",
    ),
    # In D, stage only after both tmpfs modules have been verified.
    "15de26bb1c0a1b28a1d03b24edf71cbb32ce6695754ebcc2e3dea315ea70c7c8": (
        "1a3ad23d3f0d7970b74ac41515b7bc014b1dfa8614d7b407c6546a3b582fc7f9",
        "f0c1abadf105880c86b6f8813c4bc38fd5aefa31",
        b'    report "MM pair active, read-only module views from tmpfs"\n',
    ),
}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def camera_filter(root, *, filter_greeter=False):
    checks = []
    for path, expected in WP_FILES.items():
        verified_file(root, path, expected)
        checks.append(f"        salami_match /newroot/{path} {expected} || exit 1")
    script = (TEMPLATES / "salami-iris-wireplumber.sh.in").read_bytes()
    if filter_greeter:
        marker = b"    if salami_camera_filter; then\n"
        extra = (TEMPLATES / "salami-iris-greeter.sh.in").read_bytes()
        if script.count(marker) != 1 or b"\r" in extra:
            raise ValueError("invalid greeter template")
        unit = extra.split(b"<<'END_SALAMI_GST'\n")[1].split(b"END_SALAMI_GST\n")[0]
        script = script.replace(marker, marker + extra.replace(b"__GST_UNIT_SHA__", digest(unit).encode()))
    rule = (TEMPLATES / "salami-iris-wireplumber.conf").read_bytes()
    if not rule.endswith(b"\n") or b"END_SALAMI_WP" in rule or b"\r" in rule:
        raise ValueError("invalid camera rule")
    unit = script.split(b"<<'END_SALAMI_UNIT'\n")[1].split(b"END_SALAMI_UNIT\n")[0]
    return (script.replace(b"__WP_CHECKS__", "\n".join(checks).encode())
            .replace(b"__WP_RULE_SHA__", digest(rule).encode())
            .replace(b"__WP_UNIT_SHA__", digest(unit).encode())
            .replace(b"__WP_RULE__", rule))


def render(root, module, handoff, *, filter_cameras=False, filter_greeter=False):
    config = INPUTS.get(digest(handoff))
    if config is None:
        raise ValueError("unrecognized userdata handoff script")
    module_sha, build_id, anchor = config
    note = bytes.fromhex("040000001400000003000000474e5500" + build_id)
    if digest(module) != module_sha or module.count(note) != 1:
        raise ValueError("unverified Iris module for this handoff")
    vendor = verified_file(root, RULE_PATH, RULE_SHA)
    verified_file(root, HELPER_PATH, HELPER_SHA)
    if vendor.count(IMPORT) != 1 or handoff.count(anchor) != 1:
        raise ValueError("unexpected import or handoff layout")
    rule = vendor.replace(IMPORT, MATCH + IMPORT + LABEL)
    helper = (TEMPLATES / "salami-iris-identify.sh").read_bytes()
    helper = helper.replace(b"__IRIS_BUILD_ID__", build_id.encode("ascii"))
    stage = (TEMPLATES / "salami-iris-stage.sh.in").read_text(encoding="ascii").encode("ascii")
    if filter_cameras or filter_greeter:
        marker = b"if salami_stage; then\n"
        if stage.count(marker) != 1:
            raise ValueError("missing udev success branch")
        stage = stage.replace(marker, marker + camera_filter(root, filter_greeter=filter_greeter))
    for key, value in {
        "VENDOR": RULE_SHA.encode(), "HELPER": HELPER_SHA.encode(),
        "MODULE": module_sha.encode(), "IDENTIFY_HASH": digest(helper).encode(),
        "DIGEST": digest(rule).encode(), "RULE": rule, "IDENTIFY": helper,
    }.items():
        stage = stage.replace(f"__{key}__".encode(), value)
    if not helper.endswith(b"\n") or b"END_SALAMI_HELPER" in helper or b"\r" in stage:
        raise ValueError("invalid initramfs text")
    # The ordinary handoff ends in switch_root. The paired handoff has
    # a conditional success branch, which must enclose the whole stage.
    offset = handoff.index(anchor)
    if anchor.startswith(b"    report"):
        offset += len(anchor)
    return handoff[:offset] + stage + handoff[offset:]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path, help="read-only reference Ubuntu root")
    parser.add_argument("module", type=Path, help="exact qcom-iris.ko visible after switch_root")
    parser.add_argument("handoff", type=Path, help="original userdata-root.sh")
    parser.add_argument("output", type=Path, help="new initramfs script, never a device path")
    parser.add_argument("--filter-cameras", action="store_true",
                        help="skip the two Iris codecs in WirePlumber camera discovery for this boot")
    parser.add_argument("--filter-greeter", action="store_true",
                        help="also exclude the V4L2 discovery plugin for the verified greeter only (includes --filter-cameras)")
    args = parser.parse_args()
    try:
        result = render(args.root, args.module.read_bytes(), args.handoff.read_bytes(),
                        filter_cameras=args.filter_cameras, filter_greeter=args.filter_greeter)
        with args.output.open("xb") as out:
            out.write(result)
    except (ValueError, OSError) as exc:
        parser.exit(1, f"{exc}\n")
    print(f"{digest(result)}  {args.output}")


if __name__ == "__main__":
    main()
