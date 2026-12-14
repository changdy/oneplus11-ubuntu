"""Exercise the polling and follow-up logic with a synthetic IMS probe."""

import os
from pathlib import Path
import subprocess
import tempfile


here = Path(__file__).resolve().parent
shell = (here / 'observe-ims-boot.sh').read_text()
assert shell.count('probe=/usr/lib/salami/check-ims') == 1
shell = shell.replace('probe=/usr/lib/salami/check-ims', 'probe=$1')

with tempfile.TemporaryDirectory(prefix='salami-ims-observe-') as work:
    scratch = Path(work)
    observer = scratch / 'observe'
    observer.write_text(shell)
    probe = scratch / 'check-ims'
    probe.write_text('''#!/bin/sh
printf '%s\\n' "$*" >> "$QA_RECORD"
if [ "$*" = '--pdp' ] && [ "$(wc -l < "$QA_RECORD")" -le "$QA_INITIAL_FAILURES" ]; then
    exit 1
fi
if [ "$1" = '--watch' ]; then exit 1; fi
''')
    probe.chmod(0o755)
    sleep = scratch / 'sleep'
    sleep.write_text('#!/bin/sh\nexit 0\n')
    sleep.chmod(0o755)
    systemctl = scratch / 'systemctl'
    systemctl.write_text('#!/bin/sh\nprintf "ActiveState=active\\n"\n')
    systemctl.chmod(0o755)
    record = scratch / 'probe-arguments'
    env = {**os.environ, 'PATH': f'{scratch}:{os.environ["PATH"]}', 'QA_RECORD': str(record)}

    result = subprocess.run(['sh', str(observer), str(probe)], text=True, capture_output=True,
                            env={**env, 'QA_INITIAL_FAILURES': '2'}, timeout=15)
    assert result.returncode == 0, result
    assert 'ActiveState=active' in result.stdout, result
    assert record.read_text().splitlines() == [
        '--pdp', '--pdp', '--pdp', '--watch 40 --pdp --block', '--settings',
    ]
    print('The observer retried an unavailable IMSA, then ran watch and settings independently.')

    record.unlink()
    result = subprocess.run(['sh', str(observer), str(probe)], text=True, capture_output=True,
                            env={**env, 'QA_INITIAL_FAILURES': '5'}, timeout=15)
    assert result.returncode == 1 and 'IMSA did not answer' in result.stdout, result
    assert record.read_text().splitlines() == ['--pdp'] * 5
    print('The observer stopped at five failed snapshots without starting another trial.')
