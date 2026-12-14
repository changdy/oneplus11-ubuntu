/* User-space unit test. Only the simulated completion flags come from the log. */
struct sample_word { u32 resource, kind, status; };
struct field_snapshot {
    const char *boot, *timestamp;
    unsigned int slot;
    struct sample_word commands[5];
};
#include "field-input.h"
static const struct field_snapshot *sample;

static void sample_status(struct rsc_drv *drv, int slot)
{
    assert(slot == sample->slot);
    assert(drv->tcs_regs[slot][RSC_DRV_CMD_ENABLE] == 31);
    for (int i=0; i<5; ++i) {
        const struct sample_word *word = &sample->commands[i];
        u32 *mock = drv->cmd_regs[slot][i];
        assert(mock[RSC_DRV_CMD_ADDR] == word->resource);
        assert(mock[RSC_DRV_CMD_MSGID] == word->kind);
        mock[RSC_DRV_CMD_STATUS] = word->status;
    }
}

static int sample_constraints(struct icc_path *path)
{
    struct tcs_cmd batch[5] = {};
    u32 length = 5;
    for (int i=0; i<5; ++i) {
        batch[i].addr = sample->commands[i].resource;
        batch[i].wait = (sample->commands[i].kind & CMD_MSGID_RESP_REQ) != 0;
        /* CMD_DATA was not captured. Use two synthetic values only to
         * distinguish the forward path from the software rollback. */
        batch[i].data = path->reqs[0].peak_bw ? 1 : 0;
    }
    int ret = rpmh_write_batch_active(&consumer, batch, &length, 1);
    if (++icc_applies == 2)
        icc_rollback_result = ret;
    return ret;
}
