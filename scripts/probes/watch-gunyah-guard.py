#!/usr/bin/env python3
"""Monitor an existing guard report over USB, printing diagnostic categories only."""
import http.client
import time


TAGS = (
    "REJECT MM boot inputs",
    "REJECT userdata",
    "REJECT server voice pair",
    "REJECT MM boot handoff",
    "REJECT LUN",
    "REJECT partition",
    "REJECT incomplete",
    "REJECT unknown",
    "REJECT unsupported",
    "Full paired module tree active",
    "UFS-TRIAL",
)


def main():
    start = time.monotonic()
    seen = set()
    while time.monotonic() - start < 240:
        conn = http.client.HTTPConnection("192.168.77.2", 8080, timeout=1)
        try:
            conn.request("GET", "/report.txt")
            response = conn.getresponse()
            if response.status == 200:
                for line in response.read(65536).decode(errors="replace").splitlines():
                    for tag in TAGS:
                        if tag in line and tag not in seen:
                            print(round(time.monotonic() - start), tag, flush=True)
                            seen.add(tag)
        except (OSError, http.client.HTTPException):
            pass
        finally:
            conn.close()
        time.sleep(1)


if __name__ == "__main__":
    main()
