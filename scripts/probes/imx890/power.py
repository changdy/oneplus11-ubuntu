"""Exercise the two compiled-in IMX890 power functions against a fault log."""
from pathlib import Path
import subprocess
import sys
import tempfile


def run(build):
    driver = (build / "kernel-upper/drivers/media/i2c/imx890.c").read_text()
    settings = driver[driver.index("static const struct {\n\tconst char *name;"):driver.index("\nstruct imx890 {")]
    power = driver[driver.index("static int imx890_power_on("):driver.index("static int imx890_probe(")]
    code = r"""
#include <assert.h>
#include <string.h>
#define ARRAY_SIZE(a) (sizeof(a)/sizeof((a)[0]))
""" + settings + r"""
struct rail { int consumer; };
struct imx890 { struct rail supplies[IMX890_NUM_SUPPLIES]; int mclk, reset_gpio; };
struct v4l2_subdev { struct imx890 sensor; };
struct device { struct v4l2_subdev sd; };
static int fault, n, logbuf[32], reset = 1;
#define dev_get_drvdata(d) (&(d)->sd)
#define to_imx890(s) (&(s)->sensor)
static int regulator_enable(int id) { logbuf[n++] = id; return id == fault ? -5 : 0; }
static void regulator_disable(int id) { logbuf[n++] = -id; }
#define clk_prepare_enable regulator_enable
#define clk_disable_unprepare regulator_disable
static void gpiod_set_value_cansleep(int id, int value)
{
    assert(reset != value);
    reset = value;
    logbuf[n++] = reset ? -id : id;
}
static void fsleep(int us) { logbuf[n++] = us; }
#define usleep_range(lo, hi) fsleep(lo)
#define msleep(ms) fsleep((ms)*1000)
""" + power + r"""
int main(void)
{
    struct device dev = {0};
    struct imx890 *s = &dev.sd.sensor;
    const char *names[] = { "cam_vana", "cam_v_custom1", "cam_vdig", "cam_vio",
                            "cam_vaf", "cam_v_custom2" };
    int expected[] = {1,1000,2,1000,3,1000,4,2000,5,1000,6,1000,7,1000,8,12000,
                      -8,1000,-7,-6,-5,-4,-3,-2,-1};
    assert(IMX890_NUM_SUPPLIES == ARRAY_SIZE(names));
    for (unsigned i = 0; i < ARRAY_SIZE(names); i++) {
        assert(!strcmp(names[i], imx890_supply_settings[i].name));
        s->supplies[i].consumer = i+1;
    }
    s->mclk = 7;
    s->reset_gpio = 8;
    for (fault = 1; fault <= 7; fault++) {
        n = 0;
        assert(imx890_power_on(&dev) == -5 && reset == 1);
        int prefix = 2*fault - 1;
        assert(n == prefix + fault - 1);
        assert(!memcmp(logbuf, expected, prefix*sizeof(int)));
        for (int i = prefix; i < n; i++)
            assert(logbuf[i] == i - n);
    }
    fault = n = 0;
    assert(!imx890_power_on(&dev) && !reset);
    assert(!imx890_power_off(&dev) && reset);
    assert((unsigned)n == ARRAY_SIZE(expected) && !memcmp(logbuf, expected, sizeof(expected)));
}
"""
    with tempfile.TemporaryDirectory() as tmp:
        binary = Path(tmp) / "check"
        subprocess.run(["cc", "-Wall", "-Wextra", "-Werror", "-x", "c", "-", "-o", binary],
                       input=code, text=True, check=True)
        subprocess.run([binary], check=True)
    print("PASS six rails, MCLK, reset, delays, power-off, reverse unwind on all seven failures")


if __name__ == "__main__":
    run(Path(sys.argv[1]))
