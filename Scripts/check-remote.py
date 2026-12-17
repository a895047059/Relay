"""Run only on an authorized test host. Keep every test process in a fresh user directory."""
import os, subprocess as sp, re, sys, shlex, uuid
from pathlib import Path
host=sys.argv[1]
assert re.fullmatch(r'[\w.][\w.-]*',host)
ssh=["/usr/bin/ssh","-o","BatchMode=yes","-o","ConnectTimeout=8","-o","ClearAllForwardings=yes","-o","RemoteCommand=none","--",host]
def run(cmd, data=None,timeout=30):
    return sp.check_output(ssh+[cmd],input=data,timeout=timeout).decode().strip()
src=Path("Sources/Relay/SSH.swift").read_text()
install=src.split('static let install = #"""')[1].split('"""#')[0]
probe=src.split('static let probe = environment + #"""')[1].split('"""#')[0]
env=src.split('static let environment = #"')[1].split('"#')[0]
tmp=run('umask 077; mktemp -d /tmp/relay-check.XXXXXXXX')
assert re.fullmatch('/tmp/relay-check\\.[A-Za-z0-9]{8}',tmp)
prefix=f'export HOME={tmp} ZMX_DIR={tmp}/s SHELL=/bin/bash TERM=xterm-256color; '+env
try:
    assert run("uname -sm")=="Linux x86_64"
    run(prefix+install,Path("dist/Relay.app/Contents/Resources/linux-x86_64.tar.gz").read_bytes())
    print("Installed isolated binary",run(prefix+"zmx version").splitlines()[0])
    code=r'''
import pexpect,os,re,subprocess
def connect():
 c=pexpect.spawn("zmx",["attach","relaycheck"],env=os.environ.copy(),timeout=7,dimensions=(40,132))
 c.expect(rb"[#$] ")
 c.sendline(b"printf 'RELAY-%d-END\\n' $$")
 c.expect(rb"RELAY-([0-9]+)-END")
 pid=c.match.group(1)
 c.send(bytes([28]))
 c.expect(pexpect.EOF)
 return pid
one=connect()
assert subprocess.check_output(["zmx","list","--short"]).strip()==b"relaycheck"
two=connect()
assert one==two
print('reattach: same PID',one.decode(),two.decode())
'''
    print(run(prefix+'python3 -c '+shlex.quote(code)))
    result=run(prefix+probe)
    assert 'R_Z\trelaycheck' in result and 'R_HAS_Z\t1' in result
    print('probe after detach: session present')
finally:
    run(prefix+'if [ -x "$HOME/.local/share/relay/bin/zmx" ]; then "$HOME/.local/share/relay/bin/zmx" kill relaycheck --force >/dev/null 2>&1 || :; fi; rm -rf -- '+shlex.quote(tmp))
    assert run('test ! -e '+tmp+' && echo clean')=='clean'
    print('temporary environment removed')
