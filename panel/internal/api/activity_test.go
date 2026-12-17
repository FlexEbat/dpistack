package api

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/FlexEbat/dpistack/panel/internal/audit"
)

func (e *env) activity(t *testing.T, name, query string) []audit.Entry {
	t.Helper()
	w := e.as(name, "GET", "/api/me/activity"+query, "")
	if w.Code != 200 {
		t.Fatalf("%s: %d %s", name, w.Code, w.Body)
	}
	var res struct {
		Entries []audit.Entry `json:"entries"`
		Enabled bool          `json:"enabled"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &res); err != nil {
		t.Fatal(err)
	}
	if !res.Enabled {
		t.Fatal("the log is on")
	}
	return res.Entries
}

func TestMyActivityIsOnlyTheCallersAndNeedsNoPermission(t *testing.T) {
	e := auditEnv(t)
	log := &audit.Log{Path: filepath.Join(e.dir, "audit.jsonl")}
	for _, l := range []audit.Entry{
		{User: "vi", Action: "POST /api/me/password", Target: "/api/me/password"},
		{User: "an", Action: "POST /api/rules/update", Target: "/api/rules/update"},
		{User: "vi", Action: "cli restart", Target: "suricata"},
	} {
		if err := log.Write(l); err != nil {
			t.Fatal(err)
		}
	}
	// a viewer has no audit.view, and a parameter cannot name somebody else
	list := e.activity(t, "vi", "?user=an&all=1")
	var password bool
	for _, l := range list {
		if l.User != "vi" || l.Action == "cli restart" {
			t.Errorf("not the caller's own: %+v", l)
		}
		password = password || l.Action == "POST /api/me/password"
	}
	if !password {
		t.Errorf("own entry missing: %+v", list)
	}
	if w := e.do(req{method: "GET", path: "/api/me/activity"}); w.Code != 401 {
		t.Errorf("signed out: %d", w.Code)
	}
}

func TestMyActivityStopsAtFiftyAndStartsWithTheAccount(t *testing.T) {
	e := auditEnv(t)
	log := &audit.Log{Path: filepath.Join(e.dir, "audit.jsonl")}
	write := func(ts, target string) {
		if err := log.Write(audit.Entry{TS: ts, User: "vi", Action: "POST /x", Target: target}); err != nil {
			t.Fatal(err)
		}
	}
	write("2020-01-01T00:00:00Z", "/earlier-account")
	for i := 0; i < activityMax+5; i++ {
		write("2030-01-01T00:00:00Z", "/new")
	}
	if n := len(e.activity(t, "vi", "")); n != activityMax {
		t.Errorf("%d entries", n)
	}

	path := filepath.Join(e.dir, "users.json")
	users := `{"users":[{"name":"vi","role":"viewer","hash":"` + hashOK + `","created":"2025-01-01T00:00:00Z"}]}`
	if err := os.WriteFile(path, []byte(users), 0o640); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(log.Path); err != nil {
		t.Fatal(err)
	}
	write("2020-01-01T00:00:00Z", "/earlier-account")
	for _, l := range e.activity(t, "vi", "") {
		if l.Target == "/earlier-account" {
			t.Errorf("an entry from before the account: %+v", l)
		}
	}
}
