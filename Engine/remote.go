package main

import (
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jlaffaye/ftp"
	"github.com/pkg/sftp"
	"golang.org/x/crypto/ssh"
)

// Entries are never interpreted by a shell. The naming rules are also applied
// to children returned by the remote server before constructing local paths.
func goodName(p string) bool {
	return p != "" && p != "." && p != ".." && utf8.ValidString(p) && !strings.ContainsAny(p, "/\r\n\x00")
}
func goodPath(p string) bool {
	return strings.HasPrefix(p, "/") && utf8.ValidString(p) && !strings.ContainsAny(p, "\r\n\x00") && p == path.Clean(p)
}

type entry struct {
	Name                  string
	Size                  int64
	Modified              int64
	Folder, Link, Special bool
	Mode                  string
}

func fileEntry(i os.FileInfo) entry {
	m := i.Mode()
	return entry{i.Name(), i.Size(), i.ModTime().Unix(), i.IsDir(), m&os.ModeSymlink != 0, !i.IsDir() && !m.IsRegular() && m&os.ModeSymlink == 0, m.String()}
}

type remoteFS interface {
	home() (string, error)
	list(string) ([]entry, error)
	info(string) (entry, error)
	mkdir(string) error
	rename(string, string, bool) error
	remove(string, bool) error
	fetch(string, io.Writer) error
	store(string, io.Reader) error
}

type sftpFS struct{ client *sftp.Client }

func newSFTP(s *ssh.Client) (remoteFS, error) {
	c, err := sftp.NewClient(s, sftp.UseConcurrentWrites(true), sftp.MaxConcurrentRequestsPerFile(32))
	if err != nil {
		return nil, err
	}
	return &sftpFS{c}, nil
}
func (f *sftpFS) home() (string, error) { return f.client.Getwd() }
func (f *sftpFS) list(p string) ([]entry, error) {
	rows, err := f.client.ReadDir(p)
	if err != nil {
		return nil, err
	}
	out := make([]entry, 0, len(rows))
	for _, row := range rows {
		if row.Name() == "." || row.Name() == ".." {
			continue
		}
		if !goodName(row.Name()) {
			return nil, errors.New("目录中有无效文件名，无法安全处理。")
		}
		out = append(out, fileEntry(row))
	}
	return out, nil
}
func (f *sftpFS) info(p string) (entry, error) {
	i, err := f.client.Lstat(p)
	if err != nil {
		return entry{}, err
	}
	return fileEntry(i), nil
}
func (f *sftpFS) mkdir(p string) error { return f.client.Mkdir(p) }
func (f *sftpFS) rename(a, b string, replace bool) error {
	if replace {
		if _, ok := f.client.HasExtension("posix-rename@openssh.com"); ok {
			return f.client.PosixRename(a, b)
		}
		return errors.New("服务器不支持原子替换，请选择保留两份。")
	}
	return f.client.Rename(a, b)
}
func (f *sftpFS) remove(p string, dir bool) error {
	if dir {
		return f.client.RemoveDirectory(p)
	}
	return f.client.Remove(p)
}
func (f *sftpFS) fetch(p string, w io.Writer) error {
	r, err := f.client.Open(p)
	if err != nil {
		return err
	}
	_, err = r.WriteTo(w)
	return errors.Join(err, r.Close())
}
func (f *sftpFS) store(p string, r io.Reader) error {
	w, err := f.client.OpenFile(p, os.O_WRONLY|os.O_CREATE|os.O_EXCL)
	if err != nil {
		return err
	}
	n, err := w.ReadFromWithConcurrency(r, 32)
	err = errors.Join(err, w.Close())
	if err == nil {
		i, sErr := f.client.Lstat(p)
		if sErr != nil {
			err = sErr
		} else if i.Size() != n {
			err = errors.New("上传后的大小不一致，未提交文件。")
		}
	}
	if err != nil {
		f.client.Remove(p)
	}
	return err
}

// Complete the TLS close_notify exchange before dropping the data socket.
// Closing a TCP socket with unread TLS 1.3 tickets can send RST on macOS and
// truncate an upload even when the control channel reports completion.
type tlsData struct {
	*tls.Conn
	raw      *idleConn
	received bool
}

func (t *tlsData) Read(b []byte) (int, error) {
	t.received = true
	return t.Conn.Read(b)
}
func (t *tlsData) Close() error {
	if !t.received && t.ConnectionState().HandshakeComplete {
		t.raw.timeout.Store(int64(6 * time.Second))
		if err := t.CloseWrite(); err == nil {
			var buf [1]byte
			_, _ = t.Conn.Read(buf[:])
		}
	}
	return t.Conn.Close()
}

type ftpFS struct{ client *ftp.ServerConn }

func newFTP(c config, addr string) (remoteFS, error) {
	if strings.ContainsAny(c.Secret, "\r\n\x00") {
		return nil, errors.New("FTP 密码不能包含换行或空字符。")
	}
	secure := c.Protocol == "ftps"
	cfg := &tls.Config{ServerName: c.Host, MinVersion: tls.VersionTLS12, ClientSessionCache: tls.NewLRUClientSessionCache(8)}
	if secure && c.CAPath != "" {
		f, err := os.Open(c.CAPath)
		if err != nil {
			return nil, fmt.Errorf("无法读取 CA 证书：%w", err)
		}
		defer f.Close()
		b, err := io.ReadAll(io.LimitReader(f, 4<<20))
		pool := x509.NewCertPool()
		if err != nil || !pool.AppendCertsFromPEM(b) {
			return nil, errors.New("请选择 PEM 格式的 CA 证书。")
		}
		cfg.RootCAs = pool
	}
	first := true
	// Explicit FTPS upgrades the first socket with AUTH TLS in the FTP library.
	// All subsequent data sockets must be wrapped, even with a custom dialer.
	dial := func(network, address string) (net.Conn, error) {
		raw, err := net.DialTimeout(network, address, 14*time.Second)
		if err != nil {
			return nil, err
		}
		conn := idle(raw, 45*time.Second)
		data := !first
		wrap := secure && (data || c.Implicit)
		first = false
		if wrap {
			if data {
				return &tlsData{Conn: tls.Client(conn, cfg), raw: conn}, nil
			}
			return tls.Client(conn, cfg), nil
		}
		return conn, nil
	}
	opts := []ftp.DialOption{ftp.DialWithDialFunc(dial)}
	if secure {
		if c.Implicit {
			opts = append(opts, ftp.DialWithTLS(cfg))
		} else {
			opts = append(opts, ftp.DialWithExplicitTLS(cfg))
		}
	}
	client, err := ftp.Dial(addr, opts...)
	if err != nil {
		return nil, err
	}
	if err = client.Login(c.User, c.Secret); err != nil {
		client.Quit()
		return nil, err
	}
	return &ftpFS{client}, nil
}
func (f *ftpFS) home() (string, error) { return f.client.CurrentDir() }
func (f *ftpFS) list(p string) ([]entry, error) {
	items, err := f.client.List(p)
	if err != nil {
		return nil, err
	}
	out := make([]entry, 0, len(items))
	for _, v := range items {
		if v.Name == "." || v.Name == ".." {
			continue
		}
		if !goodName(v.Name) {
			return nil, errors.New("服务器返回了无效文件名。")
		}
		modified := v.Time.Unix()
		if v.Time.IsZero() {
			modified = 0
		}
		out = append(out, entry{v.Name, int64(v.Size), modified, v.Type == ftp.EntryTypeFolder, v.Type == ftp.EntryTypeLink, false, ""})
	}
	return out, nil
}
func (f *ftpFS) info(p string) (entry, error) {
	rows, err := f.list(path.Dir(p))
	if err != nil {
		return entry{}, err
	}
	for _, r := range rows {
		if r.Name == path.Base(p) {
			return r, nil
		}
	}
	// Some legacy LIST implementations hide dot files.
	if size, err := f.client.FileSize(p); err == nil {
		return entry{Name: path.Base(p), Size: size}, nil
	}
	return entry{}, os.ErrNotExist
}
func (f *ftpFS) mkdir(p string) error { return f.client.MakeDir(p) }
func (f *ftpFS) rename(a, b string, replace bool) error {
	if !replace {
		if _, err := f.info(b); err == nil {
			return os.ErrExist
		} else if !errors.Is(err, os.ErrNotExist) {
			return err
		}
	}
	return f.client.Rename(a, b)
}
func (f *ftpFS) remove(p string, dir bool) error {
	if dir {
		return f.client.RemoveDir(p)
	}
	return f.client.Delete(p)
}
func (f *ftpFS) fetch(p string, w io.Writer) error {
	r, err := f.client.Retr(p)
	if err != nil {
		return err
	}
	_, err = io.Copy(w, r)
	return errors.Join(err, r.Close())
}
func (f *ftpFS) store(p string, r io.Reader) error {
	var counter trackedReader
	counter.reader = r
	err := f.client.Stor(p, &counter)
	err = errors.Join(err, counter.failure)
	if err == nil {
		size, sErr := f.client.FileSize(p)
		if sErr != nil {
			if i, iErr := f.info(p); iErr == nil {
				size = i.Size
				sErr = nil
			}
		}
		if sErr != nil {
			err = fmt.Errorf("无法确认上传后的文件大小：%w", sErr)
		} else if size != counter.n {
			err = fmt.Errorf("服务器只保存了 %d / %d 字节，未提交文件。", size, counter.n)
		}
	}
	if err != nil {
		f.client.Delete(p)
	}
	return err
}

func (e *engine) execute(j job) error {
	if err := j.ctx.Err(); err != nil {
		return err
	}
	if !goodPath(j.Path) {
		return errors.New("路径必须是有效的绝对路径。")
	}
	f := e.files
	var err error
	switch j.Op {
	case "list":
		rows, err := f.list(j.Path)
		if err != nil {
			return err
		}
		e.emit(event{"event": "list", "id": j.ID, "path": j.Path, "entries": rows})
		return nil
	case "mkdir":
		if j.Path == "/" {
			return os.ErrExist
		}
		err = f.mkdir(j.Path)
	case "rename":
		if !goodPath(j.To) || j.Path == "/" || path.Dir(j.Path) != path.Dir(j.To) {
			return errors.New("文件名无效。")
		}
		if _, err := f.info(j.To); err == nil {
			return errors.New("已存在同名项目。")
		} else if !errors.Is(err, os.ErrNotExist) {
			return err
		}
		err = f.rename(j.Path, j.To, false)
	case "delete":
		if j.Path == "/" {
			return errors.New("不允许删除根目录。")
		}
		err = f.remove(j.Path, j.IsDir)
		if j.IsDir && err != nil {
			return fmt.Errorf("只支持删除空文件夹。%w", err)
		}
	case "download", "upload":
		return e.transfer(j)
	case "readText", "saveText":
		return e.edit(j)
	default:
		return errors.New("未知文件操作。")
	}
	if err != nil {
		return err
	}
	e.emit(event{"event": "complete", "id": j.ID, "path": j.Path})
	return nil
}

type trackedReader struct {
	failure error
	reader  io.Reader
	n       int64
}

func (r *trackedReader) Read(b []byte) (int, error) {
	n, err := r.reader.Read(b)
	r.n += int64(n)
	// A cancelled source may fail on its very first read. Finalize even an
	// empty TLS data connection, then report the original failure to Harbor.
	if err != nil && !errors.Is(err, io.EOF) {
		r.failure = err
		return n, io.EOF
	}
	return n, err
}
