import base64, hashlib, os, pathlib, pwd, shutil, socket, subprocess, sys, time

P = pathlib.Path
assert os.getuid() == 0
assert P('/sys/firmware/devicetree/base/model').read_bytes().rstrip(b'\0') == b'OnePlus 11 (salami)'
if sys.argv[3] == 'stock':
    assert P('/etc/salami-userdata-build').read_text().strip() == 'phb110-ubuntu-userdata-20261205T050700Z'
    assert subprocess.check_output(['findmnt','-nro','SOURCE,FSTYPE','/'],text=True).strip() == '/dev/sda14 ext4'
    assert P('/sys/bus/platform/drivers/msm-mdss/ae00000.display-subsystem/power/control').read_text().strip() == 'on'
else:
    assert P('/run/salami-userdata-trial/boot-id').read_text().strip() == sys.argv[3]
    assert subprocess.check_output(['findmnt','-nro','FSTYPE','/'], text=True).strip() == 'overlay'
stage = P(sys.argv[1])
assert stage.parent == P('/dev/shm') and stage.name.startswith('salami-mm0-gui.')
tools = P('/run/salami-mm0-gui')
tools.mkdir(mode=0o755, exist_ok=True)
p = pwd.getpwnam('salami')

def command(*args):
    return subprocess.check_output(args, text=True, timeout=4).strip()

def owner():
    session = command('loginctl','show-seat','seat0','-p','ActiveSession','--value')
    return tuple(command('loginctl','show-session',session,'-p',field,'--value') for field in ('Name','Class'))

def gui(who, app, *args, input_bytes=None):
    uid = pwd.getpwnam(who).pw_uid
    runtime = P('/run/user') / str(uid)
    displays = [f for f in runtime.glob('wayland-*') if f.is_socket()]
    assert len(displays) == 1
    return subprocess.run(['runuser','-u',who,'--','env',f'XDG_RUNTIME_DIR={runtime}',
        f'WAYLAND_DISPLAY={displays[0].name}',str(tools/app),*args],input=input_bytes,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=6, check=True).stdout

for name, digest in {'wtype':'cbb8f5f14b59cb80ef3995820ae3ff0d6c7c5b23e97e54392f7ba0040de9bd1c',
        'grim':'ed7b28599d5427d8b7cd671b6e3eefcfbf5a66cd8e8eb39017ebdae46bbaa643'}.items():
    if sys.argv[2] == 'capture-only' and name == 'wtype':
        continue
    data=(stage/name).read_bytes()
    assert hashlib.sha256(data).hexdigest() == digest
    (tools/name).write_bytes(data)
    (tools/name).chmod(0o755)
who, kind = owner()
print('seat', who, kind, flush=True)
if (who,kind)==('salami','user'):
    if sys.argv[2] == 'capture-only':
        sys.exit()
    print('Phosh running', command('pgrep','-x','-u','salami','phosh').isdigit())
    frame=gui('salami','grim','-s','0.25','-')
    print('Desktop screenshot bytes', len(frame), 'PNG', frame.startswith(b'\x89PNG'))
    sys.exit()
assert (who,kind)==('_greetd','greeter')
assert command('pgrep','-x','-u','_greetd','phrog').isdigit()
if sys.argv[2] in ('capture','capture-only'):
    # Wake the PIN page using an ordinary navigation key on the greeter's own socket.
    if sys.argv[2] == 'capture':
        gui('_greetd','wtype','-k','space')
        time.sleep(2)
    assert owner() == (who,kind)
    frame=gui(who,'grim','-s','0.65','-')
    assert frame.startswith(b'\x89PNG')
    path=tools/'greeter.png'
    path.write_bytes(frame)
    os.chown(path,0,p.pw_gid)
    path.chmod(0o640)
    print('Greeter capture ready.', flush=True)
elif sys.argv[2] == 'login':
    secret=sys.stdin.buffer.readline().rstrip(b'\r\n')
    assert secret and owner() == (who,kind)
    gui(who,'wtype','-',input_bytes=secret)
    del secret
    if owner() == (who,kind):
        gui(who,'wtype','-k','Return')
    for i in range(20):
        time.sleep(1)
        try:
            if owner() == ('salami','user') and command('pgrep','-x','-u','salami','phosh').isdigit():
                frame=gui('salami','grim','-s','0.25','-')
                print('Authenticated seat0 Phosh desktop, screenshot bytes',len(frame), 'PNG', frame.startswith(b'\x89PNG'), flush=True)
                break
        except (subprocess.SubprocessError,AssertionError): pass
    else: print('No verified user desktop within this observation window.')
