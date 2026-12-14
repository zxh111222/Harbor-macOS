package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"golang.org/x/sys/unix"
	"io"
	"os"
	"path"
	"strings"
	"time"
)

func localInfo(p string) (entry, error) {
	i, err := os.Lstat(p)
	if err != nil {
		return entry{}, err
	}
	return fileEntry(i), nil
}

func localList(p string) ([]entry, error) {
	children, err := os.ReadDir(p)
	if err != nil {
		return nil, err
	}
	items := make([]entry, 0, len(children))
	for _, child := range children {
		i, err := child.Info()
		if err != nil {
			return nil, err
		}
		items = append(items, fileEntry(i))
	}
	return items, nil
}

type part struct {
	relative string
	item     entry
}
type plan struct {
	ctx   context.Context
	list  func(string) ([]entry, error)
	base  string
	parts []part
	size  int64
}

func (p *plan) add(rel string, i entry, depth int) error {
	if err := p.ctx.Err(); err != nil {
		return err
	}
	if depth > 160 || len(p.parts) >= 250000 {
		return errors.New("目录过深或项目过多，请分批传输。")
	}
	if !goodName(i.Name) || i.Link || i.Special {
		return fmt.Errorf("不能安全传输链接、特殊文件或无效名称：%s。请选择普通文件或文件夹。", i.Name)
	}
	p.parts = append(p.parts, part{rel, i})
	if !i.Folder {
		if i.Size < 0 || p.size+i.Size < p.size {
			return errors.New("文件大小无效。")
		}
		p.size += i.Size
		return nil
	}
	rows, err := p.list(path.Join(p.base, rel))
	if err != nil {
		return err
	}
	for _, r := range rows {
		if err := p.add(path.Join(rel, r.Name), r, depth+1); err != nil {
			return err
		}
	}
	return nil
}

func temporaryName(p string) string {
	var b [14]byte
	rand.Read(b[:])
	return path.Join(path.Dir(p), ".harbor-"+hex.EncodeToString(b[:])+".part")
}

type progress struct {
	ctx         context.Context
	e           *engine
	id          string
	done, total int64
	last        time.Time
	name        string
	remaining   int64
}

func (p *progress) advance(n int) {
	p.done += int64(n)
	p.remaining -= int64(n)
	if time.Since(p.last) >= 90*time.Millisecond {
		p.e.emit(event{"event": "progress", "id": p.id, "done": p.done, "total": p.total, "name": p.name})
		p.last = time.Now()
	}
}

type countedReader struct {
	r io.Reader
	p *progress
}

func (c countedReader) Read(b []byte) (int, error) {
	if err := c.p.ctx.Err(); err != nil {
		return 0, err
	}
	n, err := c.r.Read(b)
	if int64(n) > c.p.remaining {
		return 0, errors.New("源文件在传输中发生变化。")
	}
	c.p.advance(n)
	return n, err
}

type countedWriter struct {
	w io.Writer
	p *progress
}

func (c countedWriter) Write(b []byte) (int, error) {
	if err := c.p.ctx.Err(); err != nil {
		return 0, err
	}
	if int64(len(b)) > c.p.remaining {
		return 0, errors.New("收到的数据大于预期，传输已中止。")
	}
	n, err := c.w.Write(b)
	c.p.advance(n)
	return n, err
}

func (e *engine) destination(j job, src entry, stat func(string) (entry, error)) (string, bool, error) {
	dst := j.To
	old, err := stat(dst)
	if errors.Is(err, os.ErrNotExist) {
		return dst, false, nil
	}
	if err != nil {
		return "", false, err
	}
	canReplace := !old.Link && !old.Special && !old.Folder && !src.Folder
	policy := j.Policy
	if policy == "" || policy == "ask" {
		e.emit(event{"event": "conflict", "id": j.ID, "path": dst, "replace": canReplace, "size": old.Size, "total": src.Size})
		for policy == "" || policy == "ask" {
			select {
			case <-j.ctx.Done():
				return "", false, context.Canceled
			case r := <-e.answers:
				if r.ID == j.ID {
					policy = r.Data
				}
			}
		}
	}
	switch policy {
	case "replace":
		if !canReplace {
			return "", false, errors.New("无法覆盖文件夹或链接，请选择保留两份。")
		}
		return dst, true, nil
	case "copy":
		name := path.Base(dst)
		ext := path.Ext(name)
		if src.Folder || ext == name {
			ext = ""
		}
		for i := 2; i <= 9999; i++ {
			if err := j.ctx.Err(); err != nil {
				return "", false, err
			}
			alt := path.Join(path.Dir(dst), fmt.Sprintf("%s (%d)%s", strings.TrimSuffix(name, ext), i, ext))
			if _, err := stat(alt); errors.Is(err, os.ErrNotExist) {
				return alt, false, nil
			} else if err != nil {
				return "", false, err
			}
		}
		return "", false, errors.New("未能找到可用的文件名。")
	case "skip":
		return "", false, nil
	default:
		return "", false, context.Canceled
	}
}

func (e *engine) transfer(j job) error {
	if !goodPath(j.To) || j.To == "/" || j.Path == "/" {
		return errors.New("不能传输根目录或使用无效目标路径。")
	}
	e.emit(event{"event": "preparing", "id": j.ID})
	fs := e.files
	up := j.Op == "upload"
	srcStat, dstStat := localInfo, fs.info
	list := localList
	if !up {
		srcStat, dstStat = fs.info, localInfo
		list = fs.list
	}
	src, err := srcStat(j.Path)
	if err != nil {
		return err
	}
	dst, replace, err := e.destination(j, src, dstStat)
	if err != nil {
		return err
	}
	if dst == "" {
		e.emit(event{"event": "skipped", "id": j.ID})
		return nil
	}
	plan := &plan{ctx: j.ctx, list: list, base: j.Path}
	if err := plan.add("", src, 0); err != nil {
		return err
	}
	p := &progress{ctx: j.ctx, e: e, id: j.ID, total: plan.size, name: src.Name}
	p.advance(0)
	stage := temporaryName(dst)
	made := 0
	committed := false
	defer func() {
		if committed || made == 0 {
			return
		}
		// Only undo items that this transfer actually created.
		for k := made - 1; k >= 0; k-- {
			part := plan.parts[k]
			name := path.Join(stage, part.relative)
			if up {
				_ = fs.remove(name, part.item.Folder)
			} else {
				_ = os.Remove(name)
			}
		}
	}()
	for _, v := range plan.parts {
		if err := j.ctx.Err(); err != nil {
			return err
		}
		from, to := path.Join(j.Path, v.relative), path.Join(stage, v.relative)
		if v.item.Folder {
			if up {
				err = fs.mkdir(to)
			} else {
				err = os.Mkdir(to, 0700)
			}
			if err != nil {
				return err
			}
			made++
			continue
		}
		p.name = v.item.Name
		p.remaining = v.item.Size
		if up {
			fd, err := unix.Open(from, unix.O_RDONLY|unix.O_CLOEXEC|unix.O_NOFOLLOW|unix.O_NONBLOCK, 0)
			if err != nil {
				return err
			}
			input := os.NewFile(uintptr(fd), from)
			info, err := input.Stat()
			if err != nil || !info.Mode().IsRegular() {
				input.Close()
				return errors.New("源文件已更改。")
			}
			err = fs.store(to, countedReader{input, p})
			input.Close()
			if err != nil {
				if j.ctx.Err() != nil {
					return j.ctx.Err()
				}
				return err
			}
			made++
		} else {
			output, err := os.OpenFile(to, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
			if err != nil {
				return err
			}
			made++
			err = fs.fetch(from, countedWriter{output, p})
			err = errors.Join(err, output.Close())
			if err != nil {
				if j.ctx.Err() != nil {
					return j.ctx.Err()
				}
				return err
			}
			if v.item.Modified > 0 {
				t := time.Unix(v.item.Modified, 0)
				_ = os.Chtimes(to, t, t)
			}
		}
		if p.remaining != 0 {
			return errors.New("文件长度与预期不符，未写入目标。")
		}
	}
	if err := j.ctx.Err(); err != nil {
		return err
	}
	if up {
		if replace {
			if s, ok := fs.(*sftpFS); ok {
				if err := s.copyPermissions(dst, stage); err != nil {
					return err
				}
			}
		}
		err = fs.rename(stage, dst, replace)
	} else if replace {
		err = os.Rename(stage, dst)
	} else {
		err = unix.RenamexNp(stage, dst, unix.RENAME_EXCL)
	}
	if err != nil {
		return fmt.Errorf("无法保存到目标位置：%w", err)
	}
	committed = true
	e.emit(event{"event": "complete", "id": j.ID, "path": dst, "done": p.done, "total": plan.size})
	return nil
}

func (s *sftpFS) copyPermissions(from, to string) error {
	i, err := s.client.Lstat(from)
	if err != nil {
		return err
	}
	if !i.Mode().IsRegular() {
		return errors.New("原文件已变更，无法替换。")
	}
	return s.client.Chmod(to, i.Mode().Perm())
}
