#!/usr/bin/env python3
"""Extract and exercise the graph lifecycle and calibration functions in the module build."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent


def functions(src, names):
    result = []
    for name in names:
        match = re.search(r'^(?:static )?(?:struct \w+ \*|int |void |bool )' + name + r'\([^;{]*?\n\{.*?^\}',
                          src, re.MULTILINE | re.DOTALL)
        if not match:
            raise ValueError(name)
        result.append(match.group())
    return '\n'.join(result) + '\n'


def test(build):
    subprocess.run(['sha256sum', '--quiet', '--strict', '-c', 'SHA256SUMS'], check=True, cwd=build)
    src = build / 'kernel-upper/sound/soc/qcom/qdsp6'
    graph = functions((src/'audioreach.c').read_text(), ['audioreach_graph_free_buf'])
    graph += functions((src/'q6apm.c').read_text(), [
        'q6apm_spf_ready_callback', 'q6apm_wait_for_spf', 'q6apm_is_adsp_ready',
        'q6apm_alloc_fragments', 'q6apm_free_fragments', 'graph_callback',
        'q6apm_get_audioreach_graph', 'q6apm_put_audioreach_graph',
        'q6apm_graph_open', 'q6apm_graph_close', 'q6apm_graph_prepare',
        'q6apm_graph_start', 'q6apm_graph_stop'])
    graph += functions((src/'q6apm-dai.c').read_text(), ['event_handler', 'q6apm_dai_prepare', 'q6apm_dai_close'])
    backend = functions((src/'q6apm-lpass-dais.c').read_text(), [
        'q6apm_lpass_dai_prepare', 'q6apm_lpass_dai_shutdown'])
    cal = functions((src/'q6apm-vcpm-cal.c').read_text(), [
        'vcal_release_tables', 'q6apm_voice_cal_register', 'q6apm_voice_cal_deregister'])
    with tempfile.TemporaryDirectory() as tmp:
        (Path(tmp) / 'backend.h').write_text(backend)
        for header, code, harness in [('graph', graph, 'recovery'), ('cal', cal, 'cal-recovery')]:
            (Path(tmp) / (header+'.h')).write_text(code)
            exe = Path(tmp) / 'test'
            for cc, runner in [('gcc', []), ('aarch64-linux-gnu-gcc', ['qemu-aarch64-static'])]:
                print(build.name, cc, header, flush=True)
                subprocess.run([cc, '-std=gnu11', '-O2', '-static', '-pthread', '-Werror', '-I', tmp,
                                here / ('test-phb110-voice-'+harness+'.c'), '-o', exe], check=True)
                subprocess.run([*runner, exe], check=True, timeout=30)


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit('Usage: test-phb110-voice-recovery.py MODULE_BUILD [MODULE_BUILD ...]')
    for build in sys.argv[1:]:
        test(Path(build).resolve())
