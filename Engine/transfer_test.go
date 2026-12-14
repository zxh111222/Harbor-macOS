package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path"
	"strings"
	"testing"
)

func TestNamesAndPaths(t *testing.T) {
	for _, p := range []string{"", "/", "..", ".", "../secret", "bad\nname", "n\x00ame", "dir/file", "name\r\ncommand", string([]byte{255})} {
		if goodName(p) {
			t.Errorf("accepted invalid file name %q", p)
		}
	}
	for _, p := range []string{"", ".", "relative", "/parent/..", "/test\r\nnext", "/a//b", "/a/", "/dir/./f"} {
		if goodPath(p) {
			t.Errorf("accepted noncanonical path %q", p)
		}
	}
	if !goodName("A '样本' & [%].txt") || !goodPath("/工作目录/文件夹 1") || !goodPath("/") {
		t.Error("invalid rejection")
	}
}

func TestTraversalAndLinks(t *testing.T) {
	for _, child := range []entry{{Name: "../escape"}, {Name: "nested/file"}, {Name: "link", Link: true}, {Name: "pipe", Special: true}} {
		p := &plan{ctx: context.Background(), list: func(string) ([]entry, error) { return []entry{child}, nil }}
		if p.add("", entry{Name: "tree", Folder: true}, 0) == nil {
			t.Errorf("accepted unsafe child %v", child)
		}
	}
}

type fixtureFS struct {
	remoteFS
	content    string
	declared   int64
	broken     bool
	failCommit bool
}

func (f fixtureFS) info(string) (entry, error) { return entry{Name: "example", Size: f.declared}, nil }
func (f fixtureFS) fetch(_ string, w io.Writer) error {
	if _, err := io.WriteString(w, f.content); err != nil {
		return err
	}
	if f.broken {
		return io.ErrUnexpectedEOF
	}
	return nil
}
func (f fixtureFS) store(string, io.Reader) error { return nil }
func (f fixtureFS) remove(string, bool) error     { return nil }
func (f fixtureFS) rename(string, string, bool) error {
	if f.failCommit {
		return os.ErrPermission
	}
	return nil
}
func newEngineForTest(f remoteFS) *engine {
	return &engine{files: f, writer: json.NewEncoder(io.Discard)}
}
func TestDownloadPreservesExistingOnFailure(t *testing.T) {
	dir := t.TempDir()
	dst := path.Join(dir, "example.txt")
	for _, f := range []fixtureFS{{content: "short", declared: 30}, {content: "too long", declared: 2}, {content: "abc", declared: 3, broken: true}} {
		if err := os.WriteFile(dst, []byte("original"), 0600); err != nil {
			t.Fatal(err)
		}
		j := job{request: request{ID: "A", Op: "download", Path: "/example.txt", To: dst, Policy: "replace"}, ctx: context.Background()}
		if newEngineForTest(f).execute(j) == nil {
			t.Error("expected failure")
		}
		b, err := os.ReadFile(dst)
		if err != nil || string(b) != "original" {
			t.Fatal("existing target modified")
		}
		entries, _ := os.ReadDir(dir)
		if len(entries) != 1 {
			t.Fatal("staging files left behind")
		}
	}
}
func TestTextAndRevisionLimits(t *testing.T) {
	for _, c := range []string{"\x00secret", string([]byte{255}), strings.Repeat("a", maxText+1)} {
		f := fixtureFS{content: c, declared: int64(len(c))}
		if _, err := newEngineForTest(f).content("/text"); err == nil {
			t.Error("binary or oversized text accepted")
		}
	}
	f := fixtureFS{content: "abc", declared: 3, failCommit: true}
	j := job{request: request{Op: "saveText", Path: "/file", Revision: revision([]byte("other")), Data: "new"}, ctx: context.Background()}
	if err := newEngineForTest(f).execute(j); err == nil || !strings.Contains(err.Error(), "改动") {
		t.Fatal("expected revision mismatch")
	}
	j.Revision = revision([]byte("abc"))
	if err := newEngineForTest(f).execute(j); !errors.Is(err, os.ErrPermission) {
		t.Fatal("rename failure lost")
	}
}
func TestStagingAndCopyNames(t *testing.T) {
	e := newEngineForTest(nil)
	for original, want := range map[string]string{"/test/file.tar.gz": "/test/file.tar (2).gz", "/test/.env": "/test/.env (2)", "/test/测试": "/test/测试 (2)"} {
		j := job{request: request{To: original, Policy: "copy"}, ctx: context.Background()}
		got, replace, err := e.destination(j, entry{Name: "a"}, func(p string) (entry, error) {
			if p == original {
				return entry{}, nil
			}
			return entry{}, os.ErrNotExist
		})
		if got != want || replace || err != nil {
			t.Fatalf("%s => %s; want %s", original, got, want)
		}
		stage := temporaryName(original)
		if stage == original || path.Dir(original) != path.Dir(stage) || stage == temporaryName(original) {
			t.Fatal("unsafe staging path")
		}
	}
}
func TestCancelledEmptyUpload(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	r := &trackedReader{reader: countedReader{bytes.NewReader([]byte("test")), &progress{ctx: ctx, remaining: 4}}}
	_, err := io.ReadAll(r)
	if err != nil || !errors.Is(r.failure, context.Canceled) {
		t.Fatal("empty data channel must close cleanly while retaining cancellation")
	}
}
