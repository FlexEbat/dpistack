package api

import (
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/apphist"
	"github.com/FlexEbat/dpistack/panel/internal/ctl"
	"github.com/FlexEbat/dpistack/panel/internal/ifhist"
	"github.com/FlexEbat/dpistack/panel/internal/system"
)

func systemEnv(t *testing.T, ifaces string) *env {
	t.Helper()
	return setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		if err := os.WriteFile(path, []byte(usersJSON(false)), 0o640); err != nil {
			t.Fatal(err)
		}
		c.UsersFile = path
		net := filepath.Join(dir, "sys", "class", "net")
		for _, n := range []string{"eth0", "eth1"} {
			if err := os.MkdirAll(filepath.Join(net, n), 0o755); err != nil {
				t.Fatal(err)
			}
			_ = os.WriteFile(filepath.Join(net, n, "operstate"), []byte("up\n"), 0o644)
		}
		c.System = &system.Reader{Proc: filepath.Join(dir, "proc"), Sys: filepath.Join(dir, "sys"), Run: dir}
		script := filepath.Join(dir, "ctl")
		body := "#!/bin/sh\necho \"$*\" >> \"$(dirname \"$0\")/calls.log\"\n"
		if ifaces == "fail" {
			body += "exit 1\n"
		} else {
			body += "printf '" + ifaces + "'\n"
		}
		if err := os.WriteFile(script, []byte(body), 0o755); err != nil {
			t.Fatal(err)
		}
		c.Ctl = &ctl.Runner{Path: script}
	})
}

func TestSystemMarksTheCapturingInterfaces(t *testing.T) {
	e := systemEnv(t, "eth1\\n")
	w := e.as("vi", "GET", "/api/system", "")
	if w.Code != 200 {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
	var got system.Info
	if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if len(got.Interfaces) != 2 || got.Interfaces[0].Capture == nil || *got.Interfaces[0].Capture || !*got.Interfaces[1].Capture {
		t.Errorf("capture flags: %+v", got.Interfaces)
	}
	if !strings.Contains(e.calls(), "iface list") {
		t.Errorf("calls: %q", e.calls())
	}
}

func TestSystemLeavesTheFlagOutWhenCtlFails(t *testing.T) {
	e := systemEnv(t, "fail")
	w := e.as("vi", "GET", "/api/system", "")
	if w.Code != 200 || strings.Contains(w.Body.String(), `"capture"`) {
		t.Errorf("%d %s", w.Code, w.Body)
	}
}

func TestSystemIsOffWithoutAReader(t *testing.T) {
	e := setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		_ = os.WriteFile(path, []byte(usersJSON(false)), 0o640)
		c.UsersFile = path
	})
	if w := e.as("vi", "GET", "/api/system", ""); w.Code != http.StatusNotFound {
		t.Errorf("%d", w.Code)
	}
}

func TestInterfaceHistoryNeedsASessionAndAnswersWithTheRecorder(t *testing.T) {
	rec := ifhist.New(ifhist.Config{Read: func() []ifhist.Counters { return nil }})
	e := setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		_ = os.WriteFile(path, []byte(usersJSON(false)), 0o640)
		c.UsersFile = path
		c.IfHist = rec
	})
	if w := e.do(req{method: "GET", path: "/api/system/interfaces/history"}); w.Code != http.StatusUnauthorized {
		t.Errorf("without a session: %d", w.Code)
	}
	for rng, want := range map[string]int{"1h": 200, "24h": 200, "7d": 400} {
		if got := e.as("vi", "GET", "/api/system/interfaces/history?range="+rng, "").Code; got != want {
			t.Errorf("%s returned %d", rng, got)
		}
	}
	w := e.as("vi", "GET", "/api/system/interfaces/history", "")
	if w.Code != 200 {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
	var got ifhist.Result
	if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if got.StepSec != 30 || got.Interfaces == nil || got.Times == nil {
		t.Errorf("an empty history must be empty lists, not null: %s", w.Body)
	}
}

func TestInterfaceHistoryIsOffWithoutARecorder(t *testing.T) {
	e := setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		_ = os.WriteFile(path, []byte(usersJSON(false)), 0o640)
		c.UsersFile = path
	})
	for rng, want := range map[string]int{"1h": 404, "24h": 404, "7d": 404} {
		if got := e.as("vi", "GET", "/api/system/interfaces/history?range="+rng, "").Code; got != want {
			t.Errorf("%s returned %d", rng, got)
		}
	}
	if w := e.as("vi", "GET", "/api/system/interfaces/history", ""); w.Code != http.StatusNotFound {
		t.Errorf("%d", w.Code)
	}
}

func TestTrafficHistoryRangesAndOffSwitch(t *testing.T) {
	rec := apphist.New(apphist.Config{})
	rec.Add(apphist.Flow{Time: time.Now(), App: "TLS", Received: 4000, Sent: 1000})
	e := setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		_ = os.WriteFile(path, []byte(usersJSON(false)), 0o640)
		c.UsersFile = path
		c.AppHistory = rec
	})
	if w := e.do(req{method: "GET", path: "/api/traffic/history"}); w.Code != http.StatusUnauthorized {
		t.Errorf("without a session: %d", w.Code)
	}
	w := e.as("vi", "GET", "/api/traffic/history?range=1h", "")
	var got apphist.Result
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &got) != nil || len(got.Apps) != 1 || got.Apps[0].Name != "TLS" || got.Apps[0].Total != 5000 {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
	if w := e.as("vi", "GET", "/api/traffic/history?range=99d", ""); w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), "7d") {
		t.Errorf("a range that is not offered must say which are: %d %s", w.Code, w.Body)
	}
	off := setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		_ = os.WriteFile(path, []byte(usersJSON(false)), 0o640)
		c.UsersFile = path
	})
	if w := off.as("vi", "GET", "/api/traffic/history", ""); w.Code != http.StatusNotFound {
		t.Errorf("without a history: %d", w.Code)
	}
}

func TestTrafficHistoryByDeviceAndOfOneDevice(t *testing.T) {
	rec := apphist.New(apphist.Config{})
	rec.Add(apphist.Flow{Time: time.Now(), App: "DNS", Sent: 10, Received: 90, Src: "192.168.1.20", Dst: "8.8.8.8"})
	e := setup(t, func(c *Config, dir string) {
		path := filepath.Join(dir, "users.json")
		_ = os.WriteFile(path, []byte(usersJSON(false)), 0o640)
		c.UsersFile = path
		c.AppHistory = rec
	})
	get := func(q string) (int, apphist.Result, string) {
		w := e.as("vi", "GET", "/api/traffic/history?"+q, "")
		var res apphist.Result
		_ = json.Unmarshal(w.Body.Bytes(), &res)
		return w.Code, res, w.Body.String()
	}
	code, res, body := get("range=6h&by=device")
	if code != 200 || res.By != "device" || len(res.Apps) != 1 || res.Apps[0].Name != "192.168.1.20" || res.Apps[0].Total != 100 {
		t.Fatalf("by device: %d %s", code, body)
	}
	code, res, body = get("range=6h&device=192.168.1.20")
	if code != 200 || res.Device != "192.168.1.20" || len(res.Apps) != 1 || res.Apps[0].Name != "DNS" {
		t.Fatalf("applications of one device: %d %s", code, body)
	}
	for _, q := range []string{"by=colour", "by=device&device=192.168.1.20", "device=8.8.8.8", "device=not-an-address"} {
		if code, _, body := get("range=1h&" + q); code != http.StatusBadRequest {
			t.Errorf("%s must be refused: %d %s", q, code, body)
		}
	}
}

func TestOffloadsUnknownIsNotDisabled(t *testing.T) {
	f := offloadFlags("generic-receive-offload: on\nlarge-receive-offload: off [fixed]\ntcp-segmentation-offload: unknown\nother: on")
	if len(f) != 2 || !f["gro"] || f["lro"] {
		t.Fatal(f)
	}
}
