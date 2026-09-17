package quickrv

import (
	"bufio"
	"context"
	"fmt"
	"golang.org/x/sys/windows"
	"os/exec"
	"regexp"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"
)

var tunnelURL = regexp.MustCompile(`https://[a-z0-9]+(?:-[a-z0-9]+)*\.trycloudflare\.com\b`)

type Tunnel struct {
	Server       *Server
	mu           sync.Mutex
	url, failure string
	ready        bool
	cancel       context.CancelFunc
	done         chan struct{}
	job          windows.Handle
}

func Start(id, owner, path string) (*Tunnel, error) {
	s, e := New(id, owner)
	if e != nil {
		return nil, e
	}
	ctx, cancel := context.WithCancel(context.Background())
	t := &Tunnel{Server: s, cancel: cancel, done: make(chan struct{})}
	fail := func(err error) (*Tunnel, error) { cancel(); s.Close(); return nil, err }
	job, e := windows.CreateJobObject(nil, nil)
	if e != nil {
		return fail(e)
	}
	info := windows.JOBOBJECT_EXTENDED_LIMIT_INFORMATION{}
	info.BasicLimitInformation.LimitFlags = windows.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
	if _, e = windows.SetInformationJobObject(job, windows.JobObjectExtendedLimitInformation, uintptr(unsafe.Pointer(&info)), uint32(unsafe.Sizeof(info))); e != nil {
		windows.CloseHandle(job)
		return fail(e)
	}
	t.job = job
	cmd := exec.CommandContext(ctx, path, "tunnel", "--no-autoupdate", "--url", s.URL())
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: windows.CREATE_NO_WINDOW}
	pipe, e := cmd.StderrPipe()
	if e != nil {
		windows.CloseHandle(job)
		return fail(e)
	}
	if e = cmd.Start(); e != nil {
		windows.CloseHandle(job)
		return fail(fmt.Errorf("could not start cloudflared: %w", e))
	}
	h, e := windows.OpenProcess(windows.PROCESS_SET_QUOTA|windows.PROCESS_TERMINATE, false, uint32(cmd.Process.Pid))
	if e == nil {
		e = windows.AssignProcessToJobObject(job, h)
		windows.CloseHandle(h)
	}
	if e != nil {
		cancel()
		cmd.Wait()
		windows.CloseHandle(job)
		return fail(fmt.Errorf("could not supervise cloudflared: %w", e))
	}
	go func() {
		defer close(t.done)
		scan := bufio.NewScanner(pipe)
		scan.Buffer(make([]byte, 4096), 65536)
		for scan.Scan() {
			if strings.Contains(scan.Text(), "Registered tunnel connection") {
				t.mu.Lock()
				t.ready = true
				t.mu.Unlock()
			}
			if u := tunnelURL.FindString(scan.Text()); u != "" {
				t.mu.Lock()
				t.url = u
				t.mu.Unlock()
			}
		}
		if scan.Err() != nil {
			t.mu.Lock()
			t.failure = "could not read cloudflared status"
			t.mu.Unlock()
			cancel()
		}
		cmd.Wait()
		t.mu.Lock()
		if ctx.Err() == nil {
			t.failure = "cloudflared stopped; restart the experimental rendezvous"
		}
		t.mu.Unlock()
	}()
	go func() {
		select {
		case <-ctx.Done():
		case <-time.After(60 * time.Second):
			t.mu.Lock()
			if t.url == "" || !t.ready {
				t.failure = "Quick Tunnel startup timed out"
				cancel()
			}
			t.mu.Unlock()
		}
	}()
	return t, nil
}
func (t *Tunnel) Status() (string, string) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if !t.ready {
		return "", t.failure
	}
	return t.url, t.failure
}
func (t *Tunnel) Close() { t.cancel(); t.Server.Close(); <-t.done; windows.CloseHandle(t.job) }
