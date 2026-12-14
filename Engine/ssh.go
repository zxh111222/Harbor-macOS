package main

import (
	"encoding/base64"
	"errors"
	"fmt"
	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"
	"io"
	"net"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// Limit idle reads, not the total lifetime of long transfers.
type idleConn struct {
	net.Conn
	timeout atomic.Int64
}

func idle(c net.Conn, timeout time.Duration) *idleConn {
	v := &idleConn{Conn: c}
	v.timeout.Store(int64(timeout))
	return v
}
func (c *idleConn) Read(b []byte) (int, error) {
	c.SetReadDeadline(time.Now().Add(time.Duration(c.timeout.Load())))
	return c.Conn.Read(b)
}
func (c *idleConn) Write(b []byte) (int, error) {
	c.SetWriteDeadline(time.Now().Add(45 * time.Second))
	return c.Conn.Write(b)
}

func (e *engine) ask(v event) (string, error) {
	e.emit(v)
	select {
	case r, ok := <-e.in:
		if !ok || r.Op != "answer" || !r.Accept {
			return "", errors.New("已取消验证。")
		}
		return r.Data, nil
	case <-time.After(3 * time.Minute):
		return "", errors.New("验证已超时，请重新连接。")
	}
}

func (e *engine) signer(c config) (ssh.Signer, error) {
	if c.KeyPath == "" {
		return nil, errors.New("请选择用于登录的 SSH 私钥文件。")
	}
	f, err := os.Open(c.KeyPath)
	if err != nil {
		return nil, fmt.Errorf("无法读取私钥文件：%w", err)
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() > 2<<20 {
		return nil, errors.New("请选择有效的 SSH 私钥文件。")
	}
	raw, err := io.ReadAll(io.LimitReader(f, 2<<20))
	if err != nil {
		return nil, err
	}
	defer clear(raw)
	key, err := ssh.ParsePrivateKey(raw)
	if err == nil {
		return key, nil
	}
	var locked *ssh.PassphraseMissingError
	if errors.As(err, &locked) {
		phrase := c.Secret
		if phrase == "" {
			phrase, err = e.ask(event{"event": "challenge", "prompt": "此私钥已加密，请输入私钥口令。", "kind": "passphrase", "echo": false})
			if err != nil {
				return nil, err
			}
		}
		key, err = ssh.ParsePrivateKeyWithPassphrase(raw, []byte(phrase))
		if err != nil {
			return nil, errors.New("无法解锁私钥，请检查私钥口令。")
		}
		return key, nil
	}
	if strings.HasSuffix(c.KeyPath, ".pub") || strings.HasPrefix(string(raw), "ssh-") {
		return nil, errors.New("这是公钥。请选择配对的私钥文件，通常是去掉 .pub 后缀的文件。")
	}
	return nil, errors.New("无法识别私钥，请使用 OpenSSH 私钥或受支持的 PEM 私钥。")
}

func (e *engine) dialSSH(c config, addr string) (*ssh.Client, error) {
	var methods []ssh.AuthMethod
	switch c.Auth {
	case "key":
		signer, err := e.signer(c)
		if err != nil {
			return nil, err
		}
		methods = append(methods, ssh.PublicKeys(signer))
	case "agent":
		sock := os.Getenv("SSH_AUTH_SOCK")
		if sock == "" {
			return nil, errors.New("没有找到 SSH Agent，请检查 SSH_AUTH_SOCK 或直接选择私钥文件。")
		}
		conn, err := net.DialTimeout("unix", sock, 5*time.Second)
		if err != nil {
			return nil, errors.New("无法连接 SSH Agent，请检查它是否正在运行。")
		}
		defer conn.Close()
		conn.SetDeadline(time.Now().Add(4 * time.Minute))
		signers, err := agent.NewClient(conn).Signers()
		if err != nil || len(signers) == 0 {
			return nil, errors.New("SSH Agent 中没有可用的密钥。请先添加密钥，或选择私钥文件登录。")
		}
		methods = append(methods, ssh.PublicKeys(signers...))
	case "password":
		methods = append(methods, ssh.Password(c.Secret))
	case "interactive":
	default:
		return nil, errors.New("未知认证方式。")
	}
	raw, err := net.DialTimeout("tcp", addr, 14*time.Second)
	if err != nil {
		return nil, err
	}
	conn := idle(raw, 30*time.Second)
	prompt := func(v event) (string, error) {
		conn.SetReadDeadline(time.Now().Add(4 * time.Minute))
		defer func() { conn.SetReadDeadline(time.Now().Add(45 * time.Second)) }()
		return e.ask(v)
	}
	methods = append(methods, ssh.KeyboardInteractive(func(user, instruction string, questions []string, echoes []bool) ([]string, error) {
		if len(questions) > 12 {
			return nil, errors.New("服务器请求了过多的验证项。")
		}
		answers := make([]string, len(questions))
		for i, q := range questions {
			v, err := prompt(event{"event": "challenge", "kind": "interactive", "prompt": strings.TrimSpace(instruction + "\n" + q), "echo": echoes[i]})
			if err != nil {
				return nil, err
			}
			answers[i] = v
		}
		return answers, nil
	}))
	// HostKeyCallback can run again when a long session rekeys. Bind the
	// accepted fingerprint for this entire connection, including its first use.
	trustedPin := c.Pin
	algorithms := ssh.SupportedAlgorithms()
	conf := &ssh.ClientConfig{
		User: c.User, Auth: methods, HostKeyAlgorithms: algorithms.HostKeys,
		Config: ssh.Config{KeyExchanges: algorithms.KeyExchanges, Ciphers: algorithms.Ciphers, MACs: algorithms.MACs},
		HostKeyCallback: func(_ string, _ net.Addr, key ssh.PublicKey) error {
			digest := ssh.FingerprintSHA256(key)
			if trustedPin != "" {
				if digest != trustedPin {
					return fmt.Errorf("主机密钥已改变，已阻止连接。请通过可信方式核对指纹。\n原指纹 %s\n新指纹 %s", trustedPin, digest)
				}
				return nil
			}
			_, err := prompt(event{"event": "trust", "algorithm": key.Type(), "fingerprint": digest})
			if err == nil {
				trustedPin = digest
			}
			return err
		},
	}
	cl, ch, req, err := ssh.NewClientConn(conn, addr, conf)
	if err != nil {
		conn.Close()
		return nil, err
	}
	conn.timeout.Store(int64(75 * time.Second))
	conn.SetReadDeadline(time.Now().Add(75 * time.Second))
	return ssh.NewClient(cl, ch, req), nil
}

// A slow or hidden WebKit view must not cause unbounded output buffering.
// Track unparsed bytes separately for each SSH channel, never the entire session.
type flowWindow struct {
	cond   *sync.Cond
	queued int
	closed bool
}

func (w *flowWindow) reserve(n int) bool {
	w.cond.L.Lock()
	defer w.cond.L.Unlock()
	for w.queued > 0 && w.queued+n > 1024*1024 && !w.closed {
		w.cond.Wait()
	}
	if w.closed {
		return false
	}
	w.queued += n
	return true
}
func (w *flowWindow) ack(n int) {
	w.cond.L.Lock()
	defer w.cond.L.Unlock()
	if n > 0 {
		w.queued = max(0, w.queued-n)
		w.cond.Broadcast()
	}
}
func (w *flowWindow) stop() {
	w.cond.L.Lock()
	defer w.cond.L.Unlock()
	w.closed = true
	w.cond.Broadcast()
}
func (e *engine) stopStream(id string) {
	if v, ok := e.streams.LoadAndDelete(id); ok {
		v.(*flowWindow).stop()
	}
}

type termWriter struct {
	e    *engine
	id   string
	flow *flowWindow
}

func (w termWriter) Write(p []byte) (int, error) {
	// Preserve UTF-8 split across arbitrary SSH packets and control sequences.
	if w.flow != nil && !w.flow.reserve(len(p)) {
		return 0, io.ErrClosedPipe
	}
	w.e.emit(event{"event": "output", "id": w.id, "data": p})
	return len(p), nil
}

type shell struct {
	session *ssh.Session
	stdin   io.WriteCloser
}

func (e *engine) terminalLoop(input <-chan request) {
	shells := map[string]shell{}
	ended := make(chan string, 32)
	for {
		select {
		case id := <-ended:
			e.stopStream(id)
			delete(shells, id)
		case r := <-input:
			s, exists := shells[r.ID]
			rows, cols := min(2000, max(2, r.Rows)), min(2000, max(2, r.Cols))
			switch r.Op {
			case "shell":
				if exists {
					continue
				}
				if len(shells) >= 12 {
					e.emit(event{"event": "terminalExit", "id": r.ID, "message": "终端数量已达上限。"})
					continue
				}
				ss, err := e.ssh.NewSession()
				var w io.WriteCloser
				if err == nil {
					w, err = ss.StdinPipe()
				}
				if err == nil {
					var fw *flowWindow
					if r.Flow {
						fw = &flowWindow{cond: sync.NewCond(&sync.Mutex{})}
						e.streams.Store(r.ID, fw)
					}
					ss.Stdout = termWriter{e, r.ID, fw}
					ss.Stderr = termWriter{e, r.ID, fw}
					err = ss.RequestPty("xterm-256color", rows, cols, ssh.TerminalModes{ssh.ECHO: 1, ssh.TTY_OP_ISPEED: 38400, ssh.TTY_OP_OSPEED: 38400})
				}
				if err == nil {
					err = ss.Shell()
				}
				if err != nil {
					e.stopStream(r.ID)
					if ss != nil {
						ss.Close()
					}
					e.emit(event{"event": "terminalExit", "id": r.ID, "message": "无法启动终端。" + err.Error()})
					continue
				}
				shells[r.ID] = shell{ss, w}
				e.emit(event{"event": "terminalOpen", "id": r.ID})
				go func(id string) {
					err := ss.Wait()
					msg := "终端会话已结束。"
					if err != nil {
						msg += " " + err.Error()
					}
					e.emit(event{"event": "terminalExit", "id": id, "message": msg})
					ended <- id
				}(r.ID)
			case "resize":
				if exists {
					s.session.WindowChange(rows, cols)
				}
			case "input":
				if exists {
					b, err := base64.StdEncoding.DecodeString(r.Data)
					if err == nil {
						s.stdin.Write(b)
					}
				}
			case "closeShell":
				if exists {
					e.stopStream(r.ID)
					s.session.Close()
					delete(shells, r.ID)
				}
			}
		}
	}
}
