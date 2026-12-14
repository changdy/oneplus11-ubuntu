# The outer observer has checked the exact boot, RAM root, timer and six disks.
python3 -u - <<'SALAMI_DCS' &
import errno
import time
from contextlib import contextmanager
from pathlib import Path
from threading import Timer


def uptime():
    return time.clock_gettime(time.CLOCK_BOOTTIME)


def report(message):
    line = f"PANEL_DCS_STATE up={uptime():.2f} {message}"
    print(line, flush=True)
    try:
        with open("/dev/kmsg", "wb", buffering=0) as kernel_log:
            kernel_log.write(("<6>" + line + "\n").encode())
    except OSError:
        pass


@contextmanager
def trace_reply(sysfs):
    # This kernel's DRM_DEBUG_DRIVER prints the DSI receive register. Limit
    # the driver log to this read, even if the sysfs read blocks in the kernel.
    mask = sysfs / "module/drm/parameters/debug"
    driver_bit = 0x02
    try:
        original = int(mask.read_text().strip(), 0)
        if not original & driver_bit:
            mask.write_text(f"{original | driver_bit:#x}\n")
    except (OSError, ValueError) as error:
        report(f"rx-log unavailable={type(error).__name__}")
        yield
        return
    if original & driver_bit:
        report("rx-log already-active")
        yield
        return

    def restore():
        try:
            current = int(mask.read_text().strip(), 0)
            if current & driver_bit:
                mask.write_text(f"{current & ~driver_bit:#x}\n")
        except (OSError, ValueError) as error:
            report(f"rx-log restore={type(error).__name__}")

    cutoff = Timer(2.0, restore)
    cutoff.daemon = True
    try:
        cutoff.start()
        report("rx-log enabled")
        yield
    finally:
        cutoff.cancel()
        if cutoff.is_alive():
            cutoff.join()
        restore()


sysfs = Path("/sys")
time.sleep(max(0.0, 60.0 - uptime()))
while uptime() < 140:
    outputs = list((sysfs / "class/drm").glob("card*-DSI-*"))
    status_files = list((sysfs / "bus/mipi-dsi/devices").glob("*/panel_power_mode"))
    if len(outputs) == len(status_files) == 1:
        try:
            enabled = (outputs[0] / "enabled").read_text().strip()
            dpms = (outputs[0] / "dpms").read_text().strip()
        except OSError:
            enabled = dpms = ""
        if enabled == "enabled" and dpms == "On":
            try:
                Path("/run/salami-freeze-field/panel-read-attempt").touch(exist_ok=False)
            except FileExistsError:
                report("already-attempted")
                break
            report(f"attempt output={outputs[0].name} device={status_files[0].parent.name} dpms={dpms}")
            phase = "power"
            try:
                with trace_reply(sysfs):
                    with open(status_files[0], "rb", buffering=0) as mode_file:
                        raw = mode_file.read(16)
                power = raw.strip().decode("ascii")
                report(f"reply={power}")
                id_file = status_files[0].with_name("panel_model_id")
                if power in ("0x9f", "0x9d") and id_file.is_file() and uptime() < 140:
                    phase = "model"
                    report("model-attempt")
                    with open(id_file, "rb", buffering=0) as model_file:
                        model = model_file.read(16).strip().decode("ascii")
                    report(f"model={model}")
                else:
                    report("model-skipped")
            except OSError as error:
                report(f"{phase} errno={error.errno} name={errno.errorcode.get(error.errno, 'unknown')}")
            break
    time.sleep(1)
else:
    report("skipped no unique enabled DSI output with power-mode attribute before deadline")
SALAMI_DCS
