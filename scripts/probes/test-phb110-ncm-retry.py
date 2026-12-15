#!/usr/bin/env python3
"""Run actual NCM and gether callbacks from the offline USB build with ordered completions."""
from pathlib import Path
import re
import runpy
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent
function = runpy.run_path(str(here / "test-phb110-ncm.py"))["function"]
extra = r"""
static int race;
static netdev_tx_t interleave(struct sk_buff *skb, struct net_device *dev)
{
    assert(!skb && ncm.tx_flushing);
    if (race == 3) {
        complete_all();
        ncm_disconnect(&ncm);
        return NETDEV_TX_BUSY;
    }
    complete_all();
    for (int i=0; i<10; i++)
        send_frame(0x42);
    assert(ncm.task_timer.delay == TX_TIMEOUT_NSECS && !ncm.tx_retry_shift);
    if (race == 1)
        return NETDEV_TX_BUSY;
    /* Expired old flush reaches wrap with a free request, after rollover. */
    return eth_start_xmit(NULL, dev);
}

static void check_rollover(void)
{
    for (int d=2; d<=10; d+=8) {
        setup(d);
        for (int i=0; i<10*d+1; i++) send_frame(0x20);
        for (int i=0; i<8; i++) fire();
        assert(ncm.tx_retry_shift == 8);
        complete_all();
        for (int i=0; i<10*d; i++) send_frame(0x42);
        assert(ncm.tx_retry_shift == 0 && count == d);
        fire();
        assert(ncm.task_timer.delay == TX_TIMEOUT_NSECS && ncm.tx_retry_shift == 1);
        complete_all();
        fire();
        complete_all();
        assert(!live);
    }
    for (race=1; race<=3; race++) {
        setup(2);
        for (int i=0; i<21; i++) send_frame(0x20);
        for (int i=0; i<8; i++) fire();
        ops.ndo_start_xmit = interleave;
        fire();
        ops.ndo_start_xmit = eth_start_xmit;
        assert(!ncm.tx_flushing && !ncm.tx_retry_shift);
        if (race < 3) {
            assert(ncm.tx_pending && ncm.task_timer.delay == TX_TIMEOUT_NSECS);
            assert(count == 1 && ncm.skb_tx_data);
            complete_all();
            fire();
            assert(count == 1 && !ncm.skb_tx_data);
            assert(((u8 *)submitted[0]->buf)[ndp16_opts.nth_size] == 0x42);
            complete_all();
        } else {
            assert(!ncm.tx_pending && !ncm.task_timer.delay && !ncm.netdev);
        }
        assert(!live);
    }
    /* No wrapper available after gether took the request. */
    setup(1);
    eth.wrap = NULL;
    assert(eth_start_xmit(NULL, &net) == NETDEV_TX_OK && !count && eth.tx_reqs);
    assert(net.stats.tx_dropped == 1);
    net.stats.tx_dropped = 0;
    puts("PASS rollover, stale BUSY and successful callbacks, disconnect, missing wrapper; new delay 300000 ns");
}
"""


def main(tree):
    path = tree / 'drivers/usb/gadget/function'
    ncm = (path / 'f_ncm.c').read_text()
    ether = (path / 'u_ether.c').read_text()
    if 'spin_lock_init(&ncm->tx_timer_lock)' not in ncm:
        raise ValueError('uninitialized timer lock')
    src = ''.join(re.search(r'^#define ' + key + r'\s+\d+', ncm, re.M)[0] + '\n'
                  for key in ('TX_TIMEOUT_NSECS', 'TX_MAX_NUM_DPE', 'NTB_DEFAULT_IN_SIZE'))
    src += ncm[ncm.index('struct ndp_parser_opts {'):ncm.index('static const struct ndp_parser_opts ndp32_opts')]
    src += ''.join(function(ncm, name) for name in ('ncm_set_tx_timer', 'ncm_drop_tx', 'ncm_disconnect',
                                                   'put_ncm', 'package_for_tx', 'ncm_wrap_ntb', 'ncm_tx_timeout'))
    src += ''.join(function(ether, name) for name in ('tx_complete', 'is_promisc', 'eth_start_xmit'))
    fixture = (here / 'test-phb110-ncm.c').read_text()
    fixture = fixture.replace('u8 tx_retry_shift;', 'u8 tx_retry_shift; bool tx_pending, tx_flushing;')
    fixture = fixture.replace('int main(void)\n{', extra + '\nint main(void)\n{\n\tcheck_rollover();')
    with tempfile.TemporaryDirectory() as tmp:
        (Path(tmp) / 'tx.h').write_text(src)
        exe = Path(tmp) / 'test'
        subprocess.run(['aarch64-linux-gnu-gcc', '-O2', '-static', '-Wall', '-Werror', '-DFIXED=1',
                        '-I', tmp, '-x', 'c', '-', '-o', exe], input=fixture, text=True, check=True)
        subprocess.run(['qemu-aarch64-static', exe], check=True, timeout=30)


if __name__ == '__main__':
    main(Path(sys.argv[1]))
