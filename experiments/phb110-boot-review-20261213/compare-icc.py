#!/usr/bin/env python3
"""Local function test. Run in SalamiBuild-Ubuntu, from the repository root.

python3 -B build/phb110-boot-review-20261213/compare-icc.py
Reads the verified local build tree prepared on December 13. No phone I/O.
Only the test files in TemporaryDirectory are patched and compiled.
The real C functions are extracted, not a full kernel. One simulated video
path with two nodes, no concurrency or aggregation, mock BCM return value.
A repeated request follows a simulated timeout. The rollback can also call
the provider. Count *new* provider calls only for the second request.
"""
import hashlib
from pathlib import Path
import re
import shutil
import subprocess as sp
import tempfile


BASE = Path('/opt/salami-build/boot-repro-20261213')
KERNEL = BASE / 'port1/kernel'
REBUILD = BASE / 'rebuild1'
ICC = 'drivers/interconnect/qcom/icc-rpmh.c'
IRIS = 'drivers/media/platform/qcom/iris/iris_resources.c'
DIGESTS = {
    'base.patch': '0f954f11cf27723c44ce7b6f93ac9ddc1724d32b8a23fcfd707624a54614b342',
    'modules.patch': '0defb6a5bda34c1ed4ae897461b8b2c3d2be2e4cff7c48c0a5e4a6289f50f3b9',
    'kernel.patch': 'fb242e7ce736dd9beca71bb4f5227c337ae76bca5359dc57b025784dbcf0a776',
}
BUILD_SHA = 'e515bfc086d4cb2c0948a8c341f76e2b78f00326a1c7b1a11cb43d9bebe6379b'
TREE = '96b2b129a6d82954c843d89fb82fee214516cb0b'

MOCK_PLATFORM = r"""
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <stdint.h>
typedef uint32_t u32;
struct icc_provider;
struct icc_node {struct icc_provider* provider;};
struct icc_provider {int inter_set; int (*set)(struct icc_node*,struct icc_node*);};
struct qcom_icc_provider {struct icc_provider provider; int voter;};
struct request {struct icc_node *node; u32 avg_bw,peak_bw;};
struct icc_path {int num_nodes;struct request reqs[2];};
struct icc_bulk_data {struct icc_path *path; const char *name; u32 avg_bw,peak_bw;};
struct icc_info {u32 bw_min_kbps,bw_max_kbps;};
struct iris_info {const struct icc_info *icc_tbl;};
struct iris_core {struct iris_info *iris_platform_data;int icc_count;struct icc_bulk_data *icc_tbl;struct {unsigned long icc_bw;}power;};
#define to_qcom_provider(p) ((struct qcom_icc_provider *)(p))
#define IS_ERR(a) 0
#define WARN_ON(a) (a)
#define mutex_lock(a) ((void)0)
#define mutex_unlock(a) ((void)0)
#define trace_icc_set_bw(...) ((void)0)
#define trace_icc_set_bw_end(...) ((void)0)
#define pr_err(...) ((void)0)
#define pr_debug(...) ((void)0)
#define aggregate_requests(a) ((void)(a))
#define clamp_t(t,v,l,h) ((v)<(l)?(l):((v)>(h)?(h):(v)))
#define abs(v) __builtin_labs((long)(v))
#define BW_THRESHOLD 50000
static volatile int result;
static volatile unsigned int calls;
static int qcom_icc_bcm_voter_commit(int voter) {calls++;return result;}
static int of_machine_is_compatible(const char *board) {return !strcmp(board,"oneplus,salami");}
"""

TEST_MAIN = r"""
int main(){
 struct qcom_icc_provider p={{0,qcom_icc_set},1};
 struct icc_node n1={&p.provider},n2={&p.provider};
 struct icc_path path={2,{{&n1,0,0},{&n2,0,0}}};
 struct icc_info info={0,1000000}; struct iris_info ip={&info};
 struct icc_bulk_data data={&path,"video-mem",0,0};
 struct iris_core ic={&ip,1,&data,{0}};
 result=-110;
 int a=iris_set_icc_bw(&ic,400000);
 printf("first result=%d cache=%lu path=%u provider_calls=%u; ",a,ic.power.icc_bw,path.reqs[0].avg_bw,calls);
 result=0;calls=0;
 int b=iris_set_icc_bw(&ic,400000);
 printf("retry result=%d cache=%lu path=%u new_provider_calls=%u\n",b,ic.power.icc_bw,path.reqs[0].avg_bw,calls); return 0;}
"""


def generic_recipe():
    """Read only the trial-selection case from the exact reviewed build script."""
    build = Path('scripts/build.sh').read_text()
    assert hashlib.sha256(build.encode()).hexdigest() == BUILD_SHA, 'Recipe changed'
    start = build.index('rpmh_trial=${SALAMI_RPMH_TRIAL')
    case = build[start:build.index('if [[ $(uname -s)')]
    select = 'SALAMI_RPMH_TRIAL=mm-boot\n' + case + '\necho "${rpmh_extra_patches[@]}"'
    chosen = sp.check_output(['bash', '-euc', select], text=True).split()
    # Phosh + ADSP, with optional voice and USB diagnostics left off.
    names = [
        'salami-torch-enable-rollback', 'sm8550-mdss-smmu-handoff',
        'salami-ipa-gsi-irq-lock', 'salami-rpmh-tcs', 'salami-rpmh-irq-drain',
        *chosen, 'salami-q6apm-spf-ready', 'adsp-early-drm-kms',
    ]
    print('Generic patch list:', ', '.join(names))
    return [Path('patches', name + '.patch').resolve() for name in names]


def prepare(tree, patches):
    """Apply the recipe only to temporary copies of the touched sources."""
    paths = {ICC, IRIS}
    for patch in patches:
        paths.update(re.findall(r'^\+\+\+ b/(.+)$', patch.read_text(), re.M))
    for name in paths:
        target = tree / name
        if not target.resolve().is_relative_to(tree.resolve()):
            raise ValueError(name)
        target.parent.mkdir(parents=True, exist_ok=True)
        if (KERNEL / name).exists():
            shutil.copyfile(KERNEL / name, target)
    for patch in patches:
        sp.run(['git', 'apply', '--whitespace=nowarn', patch], cwd=tree, check=True)
    return tree


def function(source, name):
    pattern = r'^(?:static )?int ' + name + r'\(.*?^}'
    return re.search(pattern, source.read_text(), re.S | re.M)[0]


def exercise(label, kernel, modules, expected):
    core = KERNEL / 'drivers/interconnect/core.c'
    source = '\n'.join([
        MOCK_PLATFORM,
        function(kernel / ICC, 'qcom_icc_set'),
        function(core, 'apply_constraints'),
        function(core, 'icc_set_bw'),
        function(KERNEL / 'drivers/interconnect/bulk.c', 'icc_bulk_set_bw'),
        function(modules / IRIS, 'iris_set_icc_bw'),
        TEST_MAIN,
    ])
    exe = kernel / 'test-iris'
    sp.run(['aarch64-linux-gnu-gcc', '-Werror', '-O2', '-static', '-x', 'c',
            '-', '-o', exe], input=source, text=True, check=True)
    out = sp.check_output(['qemu-aarch64-static', exe], text=True).strip()
    print(label, out)
    assert tuple(map(int, re.findall(r'=(-?\d+)', out))) == expected


def main():
    if not __debug__:
        raise RuntimeError('Run without -O to retain input and result checks')
    tree = sp.check_output(['git', '-C', KERNEL, 'rev-parse', 'HEAD^{tree}'], text=True)
    assert tree.strip() == TREE
    for name, digest in DIGESTS.items():
        assert hashlib.sha256((REBUILD / name).read_bytes()).hexdigest() == digest
    print('Source tree and three archived diffs verified.')
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        generic = prepare(root / 'generic', generic_recipe())
        old = prepare(root / 'old', [REBUILD / 'base.patch'])
        installed = prepare(root / 'installed', [REBUILD / 'kernel.patch'])
        modules = prepare(root / 'modules', [REBUILD / 'modules.patch'])
        assert (modules / IRIS).read_bytes() == (generic / IRIS).read_bytes()
        assert (generic / ICC).read_bytes() == (KERNEL / ICC).read_bytes()
        assert (old / ICC).read_bytes() == (installed / ICC).read_bytes()
        print('Same repaired Iris in installed and generic. Same ICC in old and installed.')
        # Each tuple is (result, Iris cache, ICC path request, provider calls) x 2.
        exercise('old', old, old, (-110, 400000, 0, 2, 0, 400000, 0, 0))
        exercise('installed', installed, modules, (-110, 0, 0, 2, 0, 400000, 400000, 1))
        exercise('generic', generic, generic, (0, 400000, 400000, 1, 0, 400000, 400000, 0))
    print('PASS three function-level cases. This is not a hardware test.')


if __name__ == '__main__':
    main()
