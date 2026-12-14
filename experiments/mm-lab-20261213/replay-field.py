#!/usr/bin/env python3
"""Replay real A inputs and responses at the floor boundary with ARM64 functions from each lab build.
Does not predict an ACK or model timing, and never contacts a phone.
"""
import sys, tempfile, runpy, re
from pathlib import Path

if not __debug__:
    raise ValueError("assertions required")
work, kernel = map(Path, sys.argv[1:])
here = Path(__file__).resolve().parent
lab = runpy.run_path("scripts/probes/test-phb110-lab.py")
log = (here / "attended-A/history.log").read_text().splitlines()
assert log[0] == "frozen=0 count=189" and len(log) == 191
records = []
for line in log[2:]:
    ns,pid,origin,event,addr,a,b,rc,pub = line.split()
    assert origin in ("other","sync","mdss","iris","rollback","client") and int(rc)==0
    records.append((int(ns),origin,event,int(addr,0),int(a,0),int(b,0),int(pub)))
assert all(p[0]<=q[0] for p,q in zip(records,records[1:]))
frame, = [ts for ts,_,op,*_ in records if op=="dsi-frame"]
release, = [ts for ts,_,op,*_ in records if op=="release"]
assert frame < release
calls = []
count = 0
for n,(ns,origin,event,addr,raw,effective,pub) in enumerate(records):
    if event=="dsi-frame":
        calls.append("salami_mm_frame_done(); assert(salami_mm_handed_off());")
        continue
    if event=="release":
        assert raw==2 and effective==1
        calls.append("jiffies=voter.mm_floor_deadline; release_floor(); assert(last_count==1 && last_active[0].addr==0x50034 && mm1_wire==0x40000000);")
        continue
    if event!="vote": continue
    assert addr in (0x50030,0x50034) and raw & (1<<30)
    count+=1
    j=next(i for i in range(n+1,len(records)) if records[i][2]=="result")
    assert records[j][4]==(1 if addr==0x50030 else 2)
    ack,=[ev for ev in records[n+1:j] if ev[2]=="irq-rr" and ev[3]==addr]
    assert ack[4:6]==(effective,0x10101) and ack[0]>=ack[6]>=ns
    calls.append(f'one("{origin}", {addr}, {raw}U, {effective}U);')
    if raw!=effective:
        later = next((ev for ev in records[j+1:] if ev[2]=='vote' and ev[3]==addr and ev[4]&(1<<29)),None)
        gap=str(round((later[0]-ns)/1e6,6))+' ms' if later else 'none in sample'
        print(f"{ns/1e9:.9f} {origin} {addr:#x}: {raw:#x} -> {effective:#x}, next nonzero request gap {gap}")
assert count==41
assert sum(1 for e in records if e[2]=="vote" and e[4]!=e[5])==4
print(f"First qualifying frame {frame/1e9:.9f}, release {release/1e9:.9f}, no MM0 zero request in between")
harness=r"""
static void one(const char *source, u32 addr, u32 raw, u32 expected) {
    struct tcs_cmd c={.addr=addr,.data=raw,.wait=true};
    unsigned int touched=0, floored=0;
    mm_owner=current;
    mm_source=source;
    if(addr==0x50030) salami_mm_vote_begin(raw);
    if(voter.mm_floor_armed) floored=salami_mm_floor_apply(&voter,&c,1,&touched);
    assert(c.data==expected);
    voter.mm_floor_sent|=floored;
    inject(&c,1);
    if(addr==0x50030) salami_mm_vote_end(0);
    voter.mm_floor_sent&=~(touched & ~floored);
    mm_owner=NULL;
}
int main(void) {
    reset(true); salami_mm_start();
"""+"\n".join(calls)+r"""
    assert(!voter.mm_floor_armed);
    puts("PASS 41 actual MM0/MM1 raw votes reproduced exactly, display frame accepted, release only MM1");
}
"""
for variant in "ABC":
    print(variant,flush=True)
    def rerun(td,name,contents,label):
        lab["run"](td,name,contents.split('static int regression(void)')[0]+harness,label)
    lab['test_voter'].__globals__['run']=rerun
    with tempfile.TemporaryDirectory() as tmp:
        lab['test_voter'](Path(tmp),kernel,work/('final-'+variant),variant)
