// Harbor's transport process serves one connection. All IPC is private stdin/stdout;
// credentials never appear in process arguments or on a listening socket.
package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"golang.org/x/crypto/ssh"
	"io"
	"net"
	"os"
	"os/signal"
	"strings"
	"sync"
	"syscall"
	"time"
)

type config struct {
	Host, User, Protocol, Auth, Secret, KeyPath, Pin, CAPath string
	Port                                                     int
	Implicit                                                 bool
}

type request struct {
	Op, ID, Path, To, Data, Policy, Revision string
	Profile                                  config
	Cols, Rows, Bytes                        int
	Flow                                     bool
	Accept, IsDir                            bool
}

type event map[string]any
type job struct {
	request
	ctx    context.Context
	cancel context.CancelFunc
}
type engine struct {
	writer  *json.Encoder
	mu      sync.Mutex
	in      <-chan request
	ssh     *ssh.Client
	files   remoteFS
	jobs    sync.Map
	streams sync.Map
	pending sync.WaitGroup
	answers chan request
	closed  chan error
}

func (e *engine) emit(v event) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.writer.Encode(v) != nil {
		select {
		case e.closed <- io.EOF:
		default:
		}
	}
}

func (e *engine) fail(id string, err error) {
	msg := err.Error()
	switch {
	case errors.Is(err, context.Canceled):
		e.emit(event{"event": "cancelled", "id": id})
		return
	case strings.Contains(msg, "unable to authenticate"):
		msg = "登录失败，请检查用户名、认证方式和服务器上的公钥或密码。"
	case strings.Contains(msg, "connection refused"):
		msg = "服务器拒绝了连接，请检查地址、端口和服务是否已启动。"
	case strings.Contains(msg, "no such host"):
		msg = "找不到这个主机，请检查域名和网络连接。"
	case strings.Contains(msg, "i/o timeout"):
		msg = "连接超时，请检查地址、端口和网络连接。"
	case strings.Contains(msg, "x509:"):
		msg = "无法验证 FTPS 证书。" + msg
	case strings.HasPrefix(msg, "530"):
		msg = "FTP 登录失败，请检查用户名和密码。"
	case strings.Contains(msg, "permission denied") || strings.Contains(msg, "Permission denied"):
		msg = "权限不足。" + msg
	case errors.Is(err, os.ErrNotExist):
		msg = "文件或文件夹不存在。" + msg
	case errors.Is(err, io.EOF):
		msg = "服务器已关闭连接。"
	}
	e.emit(event{"event": "error", "id": id, "message": msg})
}

func main() {
	signal.Ignore(syscall.SIGPIPE)
	input := make(chan request, 64)
	go func() {
		s := bufio.NewScanner(os.Stdin)
		s.Buffer(make([]byte, 64*1024), 16<<20)
		for s.Scan() {
			var r request
			if json.Unmarshal(s.Bytes(), &r) != nil {
				continue
			}
			input <- r
		}
		close(input)
	}()
	e := &engine{writer: json.NewEncoder(os.Stdout), in: input, answers: make(chan request, 8), closed: make(chan error, 2)}
	r, ok := <-input
	if !ok || r.Op != "connect" {
		return
	}
	if err := e.connect(r.Profile); err != nil {
		e.fail("connect", err)
		return
	}
	r = request{}
	e.run()
}

func (e *engine) connect(c config) error {
	if c.Host == "" || c.Port < 1 || c.Port > 65535 || c.User == "" ||
		strings.ContainsAny(c.User+c.Host, "\n\r\x00") {
		return errors.New("请填写有效的主机、端口和用户名。")
	}
	addr := net.JoinHostPort(c.Host, fmt.Sprint(c.Port))
	var err error
	var warning string
	switch c.Protocol {
	case "ssh", "sftp":
		e.ssh, err = e.dialSSH(c, addr)
		if err != nil {
			return err
		}
		go func() { e.closed <- e.ssh.Wait() }()
		go func() {
			t := time.NewTicker(18 * time.Second)
			defer t.Stop()
			for range t.C {
				if _, _, err := e.ssh.SendRequest("keepalive@openssh.com", true, nil); err != nil {
					return
				}
			}
		}()
		e.files, err = newSFTP(e.ssh)
		if err != nil && c.Protocol == "ssh" {
			warning = "服务器未提供 SFTP，终端仍然可用。" + err.Error()
			e.files = nil
			err = nil
		}
	case "ftp", "ftps":
		e.files, err = newFTP(c, addr)
	default:
		return errors.New("未知协议")
	}
	if err != nil {
		return err
	}
	home := "/"
	if e.files != nil {
		if d, err := e.files.home(); err == nil && goodPath(d) {
			home = d
		}
	}
	e.emit(event{"event": "connected", "home": home, "files": e.files != nil, "message": warning})
	return nil
}

func (e *engine) run() {
	if e.ssh != nil {
		defer e.ssh.Close()
	}
	defer e.shutdown()
	browser := make(chan job, 1024)
	transfers := make(chan job, 1024)
	term := make(chan request, 256)
	go e.terminalLoop(term)
	go e.worker(browser, true)
	// An FTP connection must never have more than one data channel in flight.
	if e.ssh == nil {
		transfers = browser
	} else {
		go e.worker(transfers, false)
	}
	for {
		select {
		case err := <-e.closed:
			msg := "服务器已断开连接。"
			if err != nil && !errors.Is(err, io.EOF) {
				msg += " " + err.Error()
			}
			e.emit(event{"event": "disconnected", "message": msg})
			return
		case r, ok := <-e.in:
			if !ok || r.Op == "disconnect" {
				return
			}
			switch r.Op {
			case "ack":
				if stream, ok := e.streams.Load(r.ID); ok {
					stream.(*flowWindow).ack(r.Bytes)
				}
			case "shell", "input", "resize", "closeShell":
				if e.ssh != nil {
					term <- r
				}
			case "cancel":
				if f, ok := e.jobs.Load(r.ID); ok {
					f.(context.CancelFunc)()
				}
			case "answer":
				select {
				case e.answers <- r:
				default:
				}
			default:
				if e.files == nil {
					e.fail(r.ID, errors.New("文件服务不可用。"))
					continue
				}
				ctx, cancel := context.WithCancel(context.Background())
				j := job{r, ctx, cancel}
				e.pending.Add(1)
				e.jobs.Store(r.ID, cancel)
				q := browser
				if r.Op == "download" || r.Op == "upload" {
					q = transfers
				}
				select {
				case q <- j:
				default:
					cancel()
					e.jobs.Delete(r.ID)
					e.pending.Done()
					e.fail(r.ID, errors.New("队列已满，请稍后重试。"))
				}
			}
		}
	}
}

func (e *engine) worker(q <-chan job, browse bool) {
	tick := time.NewTicker(35 * time.Second)
	defer tick.Stop()
	for {
		select {
		case j := <-q:
			if err := e.execute(j); err != nil {
				e.fail(j.ID, err)
			}
			j.cancel()
			e.jobs.Delete(j.ID)
			e.pending.Done()
		case <-tick.C:
			if browse && e.ssh == nil {
				if f, ok := e.files.(*ftpFS); ok {
					if err := f.client.NoOp(); err != nil {
						e.closed <- err
						return
					}
				}
			}
		}
	}
}

// Allow partial files to be cleaned up when the user disconnects or quits.
// The deadline keeps a stalled network from leaving a child process behind.
func (e *engine) shutdown() {
	e.streams.Range(func(_, v any) bool { v.(*flowWindow).stop(); return true })
	e.jobs.Range(func(_, v any) bool { v.(context.CancelFunc)(); return true })
	done := make(chan struct{})
	go func() { e.pending.Wait(); close(done) }()
	select {
	case <-done:
	case <-time.After(4 * time.Second):
	}
}
