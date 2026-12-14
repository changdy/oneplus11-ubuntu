from pathlib import Path
from urllib.parse import urlsplit
from http.client import HTTPResponse
import socket
import sys
dev = "qmapmux0.0"
stats = Path("/sys/class/net", dev, "statistics")
def counts():
    return tuple(int((stats / f"{name}_bytes").read_text()) for name in ("rx", "tx"))
for host in ("connectivitycheck.platform.hicloud.com", "connect.rom.miui.com"):
    try:
        address = socket.getaddrinfo(host, 80, socket.AF_INET, socket.SOCK_STREAM)[0][4]
        before = counts()
        with socket.socket() as s:
            s.settimeout(5)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, dev.encode() + b"\0")
            s.connect(address)
            s.sendall(f"GET /generate_204 HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n".encode())
            response = HTTPResponse(s)
            response.begin()
            portal = urlsplit(response.getheader('Location', '')).hostname == "a.189.cn"
            delta = tuple(a - b for a,b in zip(counts(),before))
            print(f"bound HTTP {response.status} telecom_portal={portal} RX+{delta[0]} TX+{delta[1]}", flush=True)
            if min(delta) > 0 and (response.status == 204 or (response.status == 302 and portal)):
                sys.exit(0)
    except OSError as error:
        print(type(error).__name__)
sys.exit("No verified data response on qmapmux0.0")
