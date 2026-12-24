"""Compile the actual VCM driver power/ramp helpers with mock I2C/regulators."""
from pathlib import Path
import subprocess
import sys
import tempfile

vcm_path = Path(__file__).resolve().parents[2] / "drivers/camera/phb110-vcm/phb110-vcm.c"
if len(sys.argv) > 1:
    candidate = Path(sys.argv[1]) / "fixture/phb110-vcm.c"
    if candidate.is_file():
        vcm_path = candidate

src = vcm_path.read_text()
defs = src[src.index("#define PHB110_VCM_MAX_POS"):src.index("static inline struct phb110_vcm")]
funcs = src[src.index("static int vcm_write("):src.index("static const struct v4l2_ctrl_ops")]

test = r'''
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef uint8_t u8;
typedef uint16_t u16;
#define BIT(i) (1UL << (i))
#define ARRAY_SIZE(a) (sizeof(a)/sizeof((a)[0]))
#define min_t(t, a, b) ((t)(a) < (t)(b) ? (t)(a) : (t)(b))
#define max_t(t, a, b) ((t)(a) > (t)(b) ? (t)(a) : (t)(b))
#define dev_warn_ratelimited(...) do {} while (0)
#define dev_warn(...) do {} while (0)
#define dev_err(...) do {} while (0)
#define dev_info(...) do {} while (0)
#define fsleep(us) do { (void)(us); } while (0)
#define msleep(ms) do { (void)(ms); } while (0)
#define mutex_lock(m) do { (void)(m); } while (0)
#define mutex_unlock(m) do { (void)(m); } while (0)
#define V4L2_CID_FOCUS_ABSOLUTE 1
struct mutex { int dummy; };
struct regulator { int id; };
struct i2c_adapter { int dummy; };
struct device { int dummy; };
struct i2c_client { struct device dev; struct i2c_adapter *adapter; u16 addr; };
struct i2c_msg { u16 addr, flags, len; u8 *buf; };
#define I2C_M_RD 1
struct v4l2_subdev { int dummy; };
struct v4l2_ctrl_handler { int dummy; };
struct v4l2_ctrl { unsigned id; int val; struct v4l2_ctrl_handler *handler; };
#define container_of(ptr, type, member) ((type *)((char *)(ptr) - __builtin_offsetof(type, member)))
static int fail_reg, live, status_val, busy_left, writes, last_pos_raw;
static u8 last_reg, last_val;
static int regulator_enable(struct regulator *r) {
    if (r->id == fail_reg) return -EIO;
    assert(!(live & r->id));
    live |= r->id;
    return 0;
}
static void regulator_disable(struct regulator *r) {
    assert(live & r->id);
    live &= ~r->id;
}
static int i2c_master_send(struct i2c_client *c, const u8 *buf, int len) {
    (void)c;
    if (len == 2) { last_reg = buf[0]; last_val = buf[1]; }
    if (len == 3) { last_reg = buf[0]; last_pos_raw = (buf[1] << 8) | buf[2]; }
    writes++;
    return len;
}
static int i2c_transfer(struct i2c_adapter *a, struct i2c_msg *msgs, int n) {
    (void)a; (void)n;
    if (msgs[0].buf[0] == 0x05 && busy_left > 0) { busy_left--; msgs[1].buf[0] = 1; }
    else msgs[1].buf[0] = status_val;
    return 2;
}
#define readx_poll_timeout(fn, arg, val, cond, sleep_us, timeout_us) ({ \
    int _r = 0, _t = 0; \
    for (;;) { val = fn(arg); if (cond) break; _t += sleep_us; if (_t > timeout_us) { _r = -ETIMEDOUT; break; } } \
    _r; })
''' + defs + funcs + r'''
int main(void) {
    struct regulator vio = { 1 }, vaf = { 2 }, vaux = { 4 };
    struct i2c_adapter adap = { 0 };
    const struct vcm_chip *chips[] = { &ak7377_chip, &dw9800s_chip };
    for (unsigned i = 0; i < 2; i++) {
        struct i2c_client client = { .adapter = &adap, .addr = chips[i]->addr };
        struct phb110_vcm v = { .client = &client, .chip = chips[i], .cam_vio = &vio, .cam_vaf = &vaf, .cam_vaux = i == 0 ? &vaux : NULL };
        int max_bad = i == 0 ? 4 : 2;
        int want_live = i == 0 ? 7 : 3;
        for (int bad = 1; bad <= max_bad; bad <<= 1) {
            fail_reg = bad;
            live = 0;
            assert(vcm_power_on(&v) == -EIO);
            assert(live == 0 && v.enabled == 0);
        }
        fail_reg = 0; busy_left = i ? 2 : 0; status_val = 0; writes = 0;
        assert(!v.active && live == 0);
        struct v4l2_ctrl ctrl = { .id = V4L2_CID_FOCUS_ABSOLUTE, .val = 100, .handler = &v.ctrls };
        assert(vcm_s_ctrl(&ctrl) == 0 && v.active && live == want_live && v.current_pos == 100);
        assert(vcm_set_pos(&v, 512) == 0 && v.current_pos == 512);
        if (i == 0) assert(last_reg == 0x00 && last_pos_raw == (512 << 6));
        else assert(last_reg == 0x03 && last_pos_raw == 512);
        assert(vcm_set_pos(&v, 1024) == -EINVAL);
        vcm_deactivate(&v);
        assert(!v.active && live == 0 && v.enabled == 0 && v.current_pos == 0);
        assert(last_reg == 0x02 && last_val == (i ? 0x01 : 0x40));
    }
    puts("PASS AK7377/DW9800S 5 power failures (incl. cam_vaux), lazy activate, busy poll, focus move, bounds and park");
    return 0;
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "vcm-test"
    subprocess.run(["cc", "-Wall", "-Wextra", "-Werror", "-x", "c", "-", "-o", exe],
                   input=test, text=True, check=True)
    subprocess.run([exe], check=True)
