"""Run a disposable, loopback-only server to test the two local login paths."""
import paramiko, socket, threading, pathlib, secrets, tempfile, subprocess, os
from pathlib import Path
os.umask(0o077)
with tempfile.TemporaryDirectory() as folder, socket.socket() as sock:
    d=Path(folder)
    hostkey=paramiko.RSAKey.generate(2048)
    identity=paramiko.RSAKey.generate(2048)
    identity.write_private_key_file(str(d/'id'))
    token=secrets.token_hex(24)
    (d/'token').write_text(token)
    sock.bind(('127.0.0.1',0));sock.listen(2)
    port=sock.getsockname()[1]
    (d/'known').write_text(f"[127.0.0.1]:{port} {hostkey.get_name()} {hostkey.get_base64()}\n")
    class Instance(paramiko.ServerInterface):
        def __init__(self):
            self.request=threading.Event()
        def get_allowed_auths(self,user):return 'publickey,password'
        def check_auth_password(self,user,pw):
            return paramiko.AUTH_SUCCESSFUL if user=='relay-fixture' and pw==token else paramiko.AUTH_FAILED
        def check_auth_publickey(self,user,key):
            return paramiko.AUTH_SUCCESSFUL if user=='relay-fixture' and key==identity else paramiko.AUTH_FAILED
        def check_channel_request(self,kind,ch):
            return paramiko.OPEN_SUCCEEDED if kind=='session' else paramiko.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED
        def check_channel_exec_request(self,ch,command):
            if command!=b'true':return False
            self.request.set()
            return True
    def serve():
        for _ in range(2):
            s,_addr=sock.accept()
            with paramiko.Transport(s) as transport:
                transport.add_server_key(hostkey)
                fixture=Instance()
                transport.start_server(server=fixture)
                channel=transport.accept(20)
                if channel and fixture.request.wait(10):
                    channel.sendall(b'verified')
                    channel.send_exit_status(0)
                    channel.shutdown_write()
                    channel.recv(1)
    threading.Thread(target=serve,daemon=True).start()
    subprocess.run(['.build/login-check',folder,str(port)],timeout=42,check=True)
