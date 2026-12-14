"""Loopback fixtures for Harbor. All files and identities are disposable."""
import asyncio
import asyncssh
import json
import os
from pathlib import Path
import signal
import sys
import threading
import logging
from pyftpdlib.servers import FTPServer
from pyftpdlib.handlers import FTPHandler, TLS_FTPHandler
from pyftpdlib.authorizers import DummyAuthorizer
from pyftpdlib.ioloop import IOLoop
from pyftpdlib.log import config_logging
import subprocess

ADDRESS = '127.0.0.1'
LOGIN = 'demo'
SECRET = 'harbor-local-only'

class TestServer(asyncssh.SSHServer):
    def __init__(self, key):
        super().__init__()
        self.key = key
    def begin_auth(self, username):
        return True
    def public_key_auth_supported(self):
        return True
    def validate_public_key(self, username, key):
        return username == LOGIN and key.get_fingerprint() in [k.get_fingerprint() for k in self.key]
    def password_auth_supported(self):
        return True
    def validate_password(self, username, password):
        return username == LOGIN and password == SECRET
    def kbdint_auth_supported(self):
        return True
    def get_kbdint_challenge(self, username, lang, submethods):
        if username != 'otp': return False
        return 'MFA','验证身份','zh',[('一次性验证码', False)]
    def validate_kbdint_response(self, username, responses):
        return username == 'otp' and responses == ['246810']

async def shell(p):
    prompt='\033[1;38;5;79mdemo@harbor\033[0m \033[38;5;111m~\033[0m $ '
    p.stdout.write('Harbor · 本机测试环境\r\n'+prompt)
    while True:
        try:
            line=await p.stdin.readline()
            if not line: break
            cmd=line.strip()
            if cmd=='exit': break
            elif cmd=='pwd': reply='/'
            elif cmd=='whoami': reply='demo'
            elif cmd=='ls': reply='\033[38;5;111mbackups/    logs/    www/    \033[0mREADME.md    server.conf'
            elif cmd=='burst':
                for i in range(256):
                    p.stdout.write(('Q'*16384))
                    await p.stdout.drain()
                reply='END-OF-BURST'
            elif cmd=='size': reply='%dx%d'%p.get_terminal_size()[:2]
            elif cmd.startswith('echo '):reply=cmd[5:]
            elif cmd=='clear':
                p.stdout.write('\033[2J\033[H'+prompt);continue
            else:reply='测试环境只提供 echo、ls、whoami、pwd、size 和 exit'
            p.stdout.write(reply+'\r\n'+prompt)
        except (asyncssh.TerminalSizeChanged,asyncssh.BreakReceived):
            pass
        except asyncssh.SignalReceived:
            p.stdout.write('^C\r\n'+prompt)
    p.exit(0)

class ImplicitHandler(TLS_FTPHandler):
    def handle(self):
        self.secure_connection(self.ssl_context)
    def handle_ssl_established(self):
        super().handle()

def ftp_server(root, tls=False, implicit=False):
    config_logging(level=logging.ERROR)
    handler=type("Handler",(ImplicitHandler if implicit else TLS_FTPHandler if tls else FTPHandler,),{})
    handler.authorizer=DummyAuthorizer()
    handler.authorizer.add_user(LOGIN,SECRET,str(root),perm='elradfmwMT')
    if tls:
        handler.tls_control_required=True
        handler.tls_data_required=True
        handler.certfile=str(root.parent/'test.crt')
        handler.keyfile=str(root.parent/'test.pem')
    srv=FTPServer((ADDRESS,0),handler,ioloop=IOLoop())
    threading.Thread(target=srv.serve_forever,kwargs={'timeout':0.15,'handle_exit':False},daemon=True).start()
    return srv

async def serve(folder):
    root=folder/'remote'
    root.mkdir(exist_ok=True)
    for name in ['www','backups','logs','网站资源']:
        (root/name).mkdir(exist_ok=True)
    (root/'README.md').write_text('# Harbor\n本机测试文件。\n')
    (root/'server.conf').write_text('host = "localhost"\nport = 8080\n')
    (root/'.hidden').write_text('hidden')
    local=folder/'local'
    local.mkdir(exist_ok=True)
    for f in ['项目文档','图片素材','开发']:
        (local/f).mkdir(exist_ok=True)
    (local/'更新日志.md').write_text('# 版本记录\n第一版\n')
    (local/'index.html').write_text('<title>Harbor</title>')
    (local/'settings.json').write_text('{"theme":"system"}')
    subprocess.run(['/usr/bin/openssl','req','-x509','-newkey','rsa:2048','-nodes','-keyout',str(folder/'test.pem'),'-out',str(folder/'test.crt'),'-days','1','-subj','/CN=localhost','-addext','subjectAltName=IP:127.0.0.1,DNS:localhost'],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    client=asyncssh.generate_private_key('ssh-ed25519')
    rsa=asyncssh.generate_private_key('ssh-rsa',key_size=2048)
    ecc=asyncssh.generate_private_key('ecdsa-sha2-nistp256')
    for name,key,fmt in [('key.pem',rsa,'pkcs1-pem'),('key.pk8',rsa,'pkcs8-pem'),('id_ecdsa',ecc,'openssh')]:
        (folder/name).write_bytes(key.export_private_key(fmt))
        (folder/name).chmod(0o600)
    server=asyncssh.generate_private_key('ssh-ed25519')
    for file,phrase in [('id_test',None),('id_locked','passphrase')]:
        (folder/file).write_bytes(client.export_private_key(passphrase=phrase,rounds=40))
        (folder/file).chmod(0o600)
    (folder/'id_test.pub').write_bytes(client.export_public_key())
    ssh=await asyncssh.create_server(lambda:TestServer([client,rsa,ecc]),ADDRESS,0,server_host_keys=[server],process_factory=shell,
          sftp_factory=lambda chan:asyncssh.SFTPServer(chan,chroot=str(root)),encoding='utf-8',rekey_bytes=1024*1024)
    shell_only=await asyncssh.create_server(lambda:TestServer([client]),ADDRESS,0,server_host_keys=[server],process_factory=shell,encoding='utf-8')
    ftp=ftp_server(root)
    tls=ftp_server(root,True)
    implicit=ftp_server(root,True,True)
    profile={'ssh':ssh.get_port(),'shell_only':shell_only.get_port(),'sftp':ssh.get_port(),'ftp':ftp.socket.getsockname()[1],'ftps':tls.socket.getsockname()[1], 'implicit':implicit.socket.getsockname()[1],
             'pin':server.get_fingerprint(),'root':str(root),'host':ADDRESS,'user':LOGIN,'secret':SECRET}
    (folder/'server.json').write_text(json.dumps(profile))
    print(json.dumps(profile),flush=True)
    stop=asyncio.Event()
    for sig in (signal.SIGTERM,signal.SIGINT):
        asyncio.get_running_loop().add_signal_handler(sig,stop.set)
    await stop.wait()
    ssh.close()
    shell_only.close()
    await ssh.wait_closed()
    # Daemon listeners end with this disposable subprocess.

if __name__=='__main__':
    folder=Path(sys.argv[1]).resolve()
    folder.mkdir(mode=0o700,exist_ok=True)
    asyncio.run(serve(folder))
