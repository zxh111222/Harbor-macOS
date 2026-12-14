package main

import (
	"bytes"
	"crypto/sha256"
	"errors"
	"fmt"
	"unicode/utf8"
)

const maxText = 2 << 20

type textBuffer struct{ buf bytes.Buffer }

func (w *textBuffer) Write(b []byte) (int, error) {
	if w.buf.Len()+len(b) > maxText {
		return 0, errors.New("在线编辑只支持 2 MB 以内的文本文件。")
	}
	return w.buf.Write(b)
}
func revision(b []byte) string { return fmt.Sprintf("%x", sha256.Sum256(b)) }

func (e *engine) content(p string) ([]byte, error) {
	i, err := e.files.info(p)
	if err != nil {
		return nil, err
	}
	if i.Folder || i.Link || i.Special || i.Size < 0 || i.Size > maxText {
		return nil, errors.New("请选择 2 MB 以内的普通文本文件。")
	}
	var t textBuffer
	if err := e.files.fetch(p, &t); err != nil {
		return nil, err
	}
	b := t.buf.Bytes()
	if int64(len(b)) != i.Size {
		return nil, errors.New("读取时文件大小发生变化，请刷新后重试。")
	}
	if !utf8.Valid(b) || bytes.IndexByte(b, 0) >= 0 {
		return nil, errors.New("无法预览二进制或非 UTF-8 文件，请先下载。")
	}
	return b, nil
}
func (e *engine) edit(j job) error {
	b, err := e.content(j.Path)
	if err != nil {
		return err
	}
	if j.Op == "readText" {
		e.emit(event{"event": "text", "id": j.ID, "path": j.Path, "revision": revision(b), "data": string(b)})
		return nil
	}
	if j.Revision != revision(b) {
		return errors.New("服务器上的文件已经改动。为避免覆盖，本次未保存，请复制你的内容后重新打开。")
	}
	if len(j.Data) > maxText || !utf8.ValidString(j.Data) {
		return errors.New("只能保存 2 MB 以内的 UTF-8 文本。")
	}
	stage := temporaryName(j.Path)
	fresh := []byte(j.Data)
	if err := e.files.store(stage, bytes.NewReader(fresh)); err != nil {
		return err
	}
	success := false
	defer func() {
		if !success {
			e.files.remove(stage, false)
		}
	}()
	if f, ok := e.files.(*sftpFS); ok {
		if err := f.copyPermissions(j.Path, stage); err != nil {
			return err
		}
	}
	if err := e.files.rename(stage, j.Path, true); err != nil {
		return err
	}
	success = true
	e.emit(event{"event": "saved", "id": j.ID, "path": j.Path, "revision": revision(fresh)})
	return nil
}
