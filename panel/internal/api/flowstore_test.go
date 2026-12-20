package api

import (
	"context"
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/eve"
	"github.com/FlexEbat/dpistack/panel/internal/flowstore"
)

func TestHistoryRoutes(t *testing.T) {
	path := writeEve(t, eveLine("alert", 0)+strings.Repeat(eveLine("alert", 1), 501))
	store, err := flowstore.New(flowstore.Config{
		Dir: filepath.Join(t.TempDir(), "history"), Source: path, MaxAge: 24 * time.Hour, MaxBytes: 1e7,
		Now: func() time.Time { return time.Date(2026, 10, 15, 12, 0, 0, 0, time.UTC) },
		Mark: func(_ context.Context, b []byte) ([]string, error) {
			marks := make([]string, strings.Count(string(b), "\n"))
			marks[0] = "panel:old"
			return marks, nil
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if err = store.Poll(t.Context()); err != nil {
		t.Fatal(err)
	}
	e := setup(t, withEve(eve.New(path)), func(c *Config, _ string) { c.Store = store })
	cookies, _ := e.login()
	get := func(url string, code int) []byte {
		t.Helper()
		w := e.do(req{method: "GET", path: url, cookies: cookies})
		if w.Code != code {
			t.Fatalf("%s: %d", url, w.Code)
		}
		return w.Body.Bytes()
	}
	var info flowstore.Info
	if json.Unmarshal(get("/api/flow-store", 200), &info) != nil || info.Rows != 502 || len(info.Days) != 1 {
		t.Fatal(info)
	}
	var page flowstore.Page
	if json.Unmarshal(get("/api/flow-store/events?suppressed=true&type=alert", 200), &page) != nil || len(page.Events) != 1 || page.Events[0].SuppressedBy != "panel:old" {
		t.Fatal(page)
	}
	get("/api/flow-store/events?port=65536", 400)
	get("/api/flow-store/events?raw=yes", 400)
	get("/api/flow-store/events?flow_id=18446744073709551616", 400)
	get("/api/eve?raw=true", 400)
	if page.Events[0].Raw != "" {
		t.Fatal("returned raw without opt-in")
	}
	if json.Unmarshal(get("/api/flow-store/events?raw=true&suppressed=true", 200), &page) != nil || len(page.Events) != 1 || page.Events[0].Raw != strings.TrimSpace(eveLine("alert", 0)) {
		t.Fatal("raw event mismatch")
	}
	code, a := getEve(t, e, cookies, "?q=sig%200&since=2026-10-15T10:00:00Z")
	if code != 200 || len(a.Events) != 1 {
		t.Fatal(code, len(a.Events))
	}
}
