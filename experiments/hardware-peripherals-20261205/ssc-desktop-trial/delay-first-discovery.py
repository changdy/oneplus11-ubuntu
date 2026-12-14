from pathlib import Path
import sys


path = Path(sys.argv[1])
source = path.read_text()
anchor = '    def _reply_msg(self, node: int, port: int, incoming_msg: list):\n'
assert source.count(anchor) == 1
delay = (
    '        if incoming_msg[0] == QMI_REQUEST and not getattr(self, "fixture_delayed", False):\n'
    '            self.fixture_delayed = True\n'
    '            print("Fixture is delaying the first SSC discovery reply")\n'
    '            with open("/run/salami-ssc-discovery-delay", "w") as marker:\n'
    '                marker.write("5\\n")\n'
    '            time.sleep(5)\n'
)
path.write_text(source.replace(anchor, anchor + delay, 1))
