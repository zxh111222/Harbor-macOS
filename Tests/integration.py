"""Run against the actual transport executable, over real loopback sockets."""
import base64
import json
import os
from pathlib import Path
import queue
import secrets
import subprocess as sp
import sys
import tempfile
import threading
import time

ENGINE = str(Path(sys.argv[1] if len(sys.argv)>1 else '.build/harbor-engine').resolve())
def print_ok(message):
    print('PASS',message,flush=True)

class Client:
    def __init__(self,protocol='ssh',auth='password',**kwargs):
        self.profile=dict(host=config['host'],port=config[protocol],protocol=protocol,
                          user=config['user'],secret=config['secret'] if auth=='password' else '',
                          pin=config['pin'],auth=auth,keyPath=str(tmp/'id_test'))
        self.profile.update(kwargs)
        self.q=queue.Queue()
        self.proc=sp.Popen([ENGINE],stdin=sp.PIPE,stdout=sp.PIPE,env=environment)
        def read():
            try:
                for row in self.proc.stdout:self.q.put(json.loads(row))
            finally:self.q.put({'event':'eof'})
        threading.Thread(target=read,daemon=True).start()
        self.send('connect',profile=self.profile)
    def __enter__(self):return self
    def __exit__(self,*exc):
        self.proc.stdin.close()
        try:self.proc.wait(timeout=3)
        except sp.TimeoutExpired:
            self.proc.terminate()
            self.proc.wait()
    def send(self,op,id='A',**options):
        self.proc.stdin.write((json.dumps(dict(op=op,id=id,**options))+'\n').encode())
        self.proc.stdin.flush()
    def get(self,expected,**kwargs):
        while True:
            msg=self.q.get(timeout=12)
            if expected=='terminalExit' and msg['event']=='output':continue
            if msg['event'] in ('progress','preparing') and msg['event']!=expected:continue
            assert msg['event']==expected,(expected,msg)
            for k,v in kwargs.items():assert msg[k]==v,(k,v,msg)
            return msg
    def cmd(self,op,expected='complete',**kw):
        self.send(op,**kw)
        return self.get(expected)
    def shell_text(self,pattern):
        txt=b''
        while pattern.encode() not in txt:
            e=self.q.get(timeout=8)
            if e['event']=='terminalOpen':continue
            assert e['event']=='output',e
            txt+=base64.b64decode(e['data'])
        return txt.decode()
    def type(self,text):
        self.send('input',data=base64.b64encode(text.encode()).decode())

def check_login():
    with Client(auth='key',pin='') as h:
        h.get('trust',fingerprint=config['pin'])
        h.send('answer',accept=True)
        h.get('connected',files=True)
        h.send('shell',cols=90,rows=36)
        assert '本机测试环境' in h.shell_text('$ ')
        h.type('whoami\r')
        assert 'demo' in h.shell_text('$ ')
        h.send('resize',cols=104,rows=38)
        h.type('size\r')
        assert '104x38' in h.shell_text('$ ')
        h.type('echo 远程命令\r')
        assert '远程命令' in h.shell_text('$ ')
        h.type('exit\r')
        h.get('terminalExit')
    print_ok('new host fingerprint, private key, PTY input/resize, UTF-8 and exit')
    with Client(auth='key',keyPath=str(tmp/'id_locked')) as h:
        h.get('challenge',kind='passphrase')
        h.send('answer',accept=True,data='passphrase')
        h.get('connected')
    with Client(auth='key',keyPath=str(tmp/'id_locked'),secret='incorrect') as h:
        assert '口令' in h.get('error')['message']
    with Client(auth='key',keyPath=str(tmp/'id_test.pub')) as h:
        assert '公钥' in h.get('error')['message']
    with Client(auth='agent') as h:h.get('connected')
    with Client(auth='interactive',user='otp') as h:
        h.get('challenge',kind='interactive')
        h.send('answer',accept=True,data='246810')
        h.get('connected')
    for key in ['key.pem','key.pk8','id_ecdsa']:
        with Client(auth='key',keyPath=str(tmp/key)) as h:h.get('connected')
    print_ok('encrypted key, RSA PKCS1/8 PEM, ECDSA, invalid passphrase and public key, isolated SSH Agent, MFA')
    with Client(pin='SHA256:different') as h:
        assert '主机密钥已改变' in h.get('error')['message']
    with Client(pin='') as h:
        h.get('trust')
        h.send('answer',accept=False)
        h.get('error')
    with Client(secret='bad') as h:
        h.get('error')
    with Client('ftps') as h:
        assert '证书' in h.get('error')['message']
    print_ok('key change and trust refusal blocked, bad credentials and unknown TLS CA rejected')

def check_files(proto):
    root=tmp/'remote'
    local=tmp/'local'
    profile={'caPath':str(tmp/'test.crt')} if proto=='ftps' else {}
    if proto=='implicit':profile=dict(caPath=str(tmp/'test.crt'),port=config['implicit'],implicit=True)
    with Client('ftps' if proto=='implicit' else proto,**profile) as h:
        h.get('connected',files=True)
        names={r['Name'] for r in h.cmd('list','list',path='/')['entries']}
        assert {'.hidden','网站资源','README.md'}<=names,names
        h.cmd('mkdir',path='/测试 空间')
        payload=secrets.token_bytes(2097171)
        name="小 '样本' %&$[1].dat"
        src=local/name
        src.write_bytes(payload)
        dst='/测试 空间/'+name
        h.cmd('upload',path=str(src),to=dst)
        assert (root/dst[1:]).read_bytes()==payload, (len(payload),(root/dst[1:]).stat().st_size)
        h.cmd('rename',path=dst,to='/测试 空间/test.bin')
        target=local/('result-'+proto)
        h.cmd('download',path='/测试 空间/test.bin',to=str(target))
        assert target.read_bytes()==payload
        h.cmd('download','conflict',path='/测试 空间/test.bin',to=str(target))
        h.send('answer',data='copy')
        copied=Path(h.get('complete')['path'])
        assert copied!=target and copied.read_bytes()==payload
        h.cmd('download','conflict',path='/测试 空间/test.bin',to=str(target))
        h.send('answer',data='skip')
        h.get('skipped')
        h.cmd('delete','error',path='/测试 空间',isDir=True)
        h.cmd('delete',path='/测试 空间/test.bin')
        h.cmd('delete',path='/测试 空间',isDir=True)
        h.cmd('mkdir','error',path='/bad\r\nDELE /README.md')
        assert (root/'README.md').is_file()
        print_ok(proto+' list, mkdir, upload, rename, download, conflict copy/skip, delete and path rejection')
        tree=local/('folder-'+proto)
        (tree/'空文件夹').mkdir(parents=True)
        (tree/'子目录').mkdir()
        (tree/'子目录'/'空白').write_bytes(b'')
        (tree/'hello.txt').write_text('hi world! 你好\n')
        remote='/folder-'+proto
        h.cmd('upload',path=str(tree),to=remote)
        download=local/('tree-'+proto)
        h.cmd('download',path=remote,to=str(download))
        assert (download/'空文件夹').is_dir()
        assert (download/'子目录'/'空白').read_bytes()==b''
        assert (download/'hello.txt').read_text()=='hi world! 你好\n'
        txt=remote+'/hello.txt'
        rev=h.cmd('readText','text',path=txt)['revision']
        h.cmd('saveText','saved',path=txt,revision=rev,data='编辑成功\n')
        h.cmd('saveText','error',path=txt,revision=rev,data='conflict')
        assert (root/txt[1:]).read_text()=='编辑成功\n'
        h.cmd('upload','conflict',path=str(tree/'hello.txt'),to=txt)
        h.send('answer',data='replace')
        h.get('complete')
        assert (root/txt[1:]).read_text()=='hi world! 你好\n'
        h.cmd('download','conflict',path=txt,to=str(target))
        h.send('answer',data='replace')
        h.get('complete')
        assert target.read_text()=='hi world! 你好\n'
        h.cmd('download','conflict',path=txt,to=str(target))
        h.send('cancel')
        h.get('cancelled')
        assert not list(root.rglob('.harbor-*.part'))
        assert not list(local.rglob('.harbor-*.part'))
        print_ok(proto+' folder round trip, 0 bytes, edit revision guard, replace, cancel and cleanup')
        if proto in ('sftp','ftp','ftps','implicit'):
            huge=local/'big.dat'
            with huge.open('wb') as f:f.truncate(64*1024*1024)
            h.cmd('upload','progress',path=str(huge),to='/big.dat')
            h.send('cancel')
            h.get('cancelled')
            assert not (root/'big.dat').exists() and not list(root.rglob('.harbor-*.part'))
            link=local/'symlink'
            if not link.is_symlink():link.symlink_to(src)
            h.cmd('upload','error',path=str(link),to='/link')
            h.cmd('list','list',path='/')
            print_ok(proto+' active cancellation, staging cleanup, symlink refusal and next listing')

def check_volume():
    with Client(auth='key',pin='') as h:
        h.get('trust',fingerprint=config['pin'])
        h.send('answer',accept=True)
        h.get('connected')
        h.send('shell',cols=95,rows=30,flow=True)
        h.shell_text('$ ')
        h.type('burst\r')
        time.sleep(0.32)
        out=bytearray()
        while not h.q.empty():
            event=h.q.get()
            if event['event']=='terminalOpen':continue
            out.extend(base64.b64decode(event['data']))
        assert 100000 < len(out) <= 1024*1024, len(out)
        h.send("list",id="parallel-list",path="/")
        while True:
            v=h.q.get(timeout=8)
            if v['event']=='list':break
            assert v['event']=='output',v
            out.extend(base64.b64decode(v['data']))
        h.send("ack",bytes=len(out))
        while b"END-OF-BURST" not in out:
            e=h.q.get(timeout=8)
            assert e['event']=='output',e
            block=base64.b64decode(e['data'])
            h.send('ack',bytes=len(block))
            out.extend(block)
        assert out.count(b'Q')==4194304
    print_ok('4 MiB burst across SSH rekeys with bounded buffering and independent SFTP')
    with Client(port=config['shell_only']) as h:
        h.get('connected',files=False)
        h.send('shell',cols=95,rows=30)
        h.shell_text('$ ')
    print_ok('SSH terminal fallback when SFTP is unavailable')
    big=tmp/'remote'/'big-download'
    with big.open('wb') as f:f.truncate(48*1024*1024)
    for proto in ('sftp','ftp','ftps'):
        with Client(proto,caPath=str(tmp/'test.crt')) as h:
            h.get('connected')
            target=tmp/'local'/'test-cancel.bin'
            h.cmd('download','progress',path='/big-download',to=str(target))
            h.send('cancel')
            h.get('cancelled')
            assert not target.exists() and not list(target.parent.rglob('.harbor-*.part'))
            h.cmd('list','list',path='/')
        print_ok(proto+' cancelled download, no partial files, still connected')
    with Client() as h:
        h.get('connected')
        h.cmd('download','progress',path='/big-download',to=str(target))
        h.send('disconnect')
        h.proc.wait(timeout=5)
    assert not target.exists() and not list(target.parent.rglob('.harbor-*.part'))
    print_ok('disconnect cleans temporary download')
    with Client() as h:
        h.get('connected')
        h.cmd('upload','progress',path=str(big),to='/disconnect.tmp')
        h.send('disconnect')
        h.proc.wait(timeout=5)
    assert not (tmp/'remote'/'disconnect.tmp').exists() and not list((tmp/'remote').rglob('.harbor-*.part'))
    print_ok('disconnect cleans temporary upload')

def test():
    global environment,config
    srv=sp.Popen([sys.executable,'-W','ignore',str(Path(__file__).with_name('fixtures.py')),str(tmp)],stdout=sp.PIPE)
    socket=str(tmp/'agent.sock')
    environment=dict(os.environ,SSH_AUTH_SOCK=socket)
    agent=sp.Popen(['/usr/bin/ssh-agent','-D','-a',socket],stdout=sp.DEVNULL)
    try:
        config=json.loads(srv.stdout.readline())
        for _ in range(100):
            if Path(socket).exists():break
            time.sleep(0.02)
        sp.run(['/usr/bin/ssh-add',str(tmp/'id_test')],env=environment,check=True,stderr=sp.DEVNULL)
        check_login()
        for proto in ['sftp','ftp','ftps','implicit']:check_files(proto)
        check_volume()
        print_ok('All protocol checks complete')
    finally:
        for p in [agent,srv]:
            p.terminate()
            p.wait(timeout=6)
with tempfile.TemporaryDirectory(prefix='harbor-',dir='/tmp') as directory:
    tmp=Path(directory)
    test()
