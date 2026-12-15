"""Compile the actual RAM driver's rail functions with mock GPIO/clock/regulators."""
from pathlib import Path
import subprocess
import sys
import tempfile

fixture = Path(sys.argv[1]) / "fixture"
source = (fixture / "phb110-aux.c").read_text()
steps = source[source.index("struct setting {"):source.index("struct profile {")]
functions = source[source.index("static void aux_off("):source.index("static int identify(")]
test = r'''
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
typedef uint8_t u8;
typedef uint16_t u16;
#define BIT(i) (1UL << (i))
#define COUNT(a) (sizeof(a)/sizeof(a[0]))
#define msleep(ms) assert(ms == 12)
#define fsleep(us) assert(us == 1000)
''' + steps + r'''
struct profile { const struct step *up, *down; unsigned nup, ndown; };
struct aux_camera {
    const struct profile *p;
    int reset, mclk, rail[7];
    unsigned long enabled;
    bool running;
};
static int asserted, fail;
static unsigned live;
static void gpiod_set_value_cansleep(int pin, int value)
{
    assert(pin == 8);
    asserted = value;
}
static int regulator_enable(int n)
{
    assert(!(live & BIT(n)));
    if (n == fail) return -EIO;
    live |= BIT(n);
    return 0;
}
static void regulator_disable(int n)
{
    assert(live & BIT(n));
    live &= ~BIT(n);
}
#define clk_prepare_enable regulator_enable
#define clk_disable_unprepare regulator_disable
''' + functions + r'''
#define SENSOR(n) {n##_up, n##_down, COUNT(n##_up), COUNT(n##_down)}
int main(void)
{
    const struct profile modules[] = {SENSOR(s5k3p9), SENSOR(imx581), SENSOR(imx709)};
    int faults = 0;
    for (unsigned i = 0; i < COUNT(modules); i++) {
        struct aux_camera c = {.p=&modules[i], .reset=8, .mclk=0, .rail={0,1,2,3,4,5,6}};
        asserted = 1;
        for (unsigned j=0; j<c.p->nup; j++) {
            fail = c.p->up[j].type;
            if (fail == 8) continue;
            assert(aux_on(&c) == -EIO);
            assert(!live && !c.enabled && asserted);
            faults++;
        }
        fail = -1;
        for (unsigned j=0; j<2; j++) {
            assert(aux_on(&c)==0 && !asserted && live == (i==1 ? 95 : 15));
            assert(aux_on(&c)==-EBUSY);
            aux_off(&c);
            assert(!live && !c.enabled && asserted);
        }
    }
    assert(faults == 14);
}
'''
with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "aux-test"
    subprocess.run(["cc", "-Wall", "-Werror", "-I", str(fixture), "-x", "c", "-", "-o", exe],
                   input=test, text=True, check=True)
    subprocess.run([exe], check=True)
print("PASS S5K3P9/IMX581/IMX709 14 power failures, reset and two cycles each")
