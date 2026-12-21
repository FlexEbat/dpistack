package api

import (
	"context"
	"encoding/json"
	"net/http/httptest"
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

func TestTrafficReport(t *testing.T) {
	const base = `"src_ip":"10.1.1.1","dest_ip":"1.1.1.1","flow_id":18446744073709551615,`
	const flow = `"event_type":"flow","flow":{"bytes_toserver":7,"bytes_toclient":33,"age":8},"ndpi":{"proto":"Example","encrypted":1,"flow_risk":{"5":{"risk":"Known Proto on Non Std Port","severity":"Medium"}}}`
	var log strings.Builder
	add := func(at, fields string) {
		log.WriteString(`{"timestamp":"2026-10-` + at + `Z",` + base + fields + "}\n")
	}
	add("14T11:00:00", strings.Replace(flow, "33", "13", 1))
	add("15T09:00:00", `"event_type":"dns","dns":{"type":"answer","queries":[{"rrname":"example.org"}],"answers":[{"rdata":"1.1.1.1"}]}`)
	add("15T10:00:00", `"event_type":"tls","tls":{"sni":"example.org","version":"TLS 1.0","ja3":{"hash":"abc"}}`)
	add("15T10:00:01", `"event_type":"alert","alert":{"signature_id":1,"signature":"LOCAL nDPI risk test"}`)
	add("15T10:01:00", `"event_type":"netflow","netflow":{"bytes":7}`)
	add("15T10:02:00", flow)
	path := writeEve(t, log.String())
	store, err := flowstore.New(flowstore.Config{Dir: filepath.Join(t.TempDir(), "history"), Source: path, MaxAge: 72 * time.Hour, MaxBytes: 1e7, Now: func() time.Time { return time.Date(2026, 10, 15, 12, 0, 0, 0, time.UTC) }})
	if err != nil {
		t.Fatal(err)
	}
	if err = store.Poll(t.Context()); err != nil {
		t.Fatal(err)
	}
	e := setup(t, withEve(eve.New(path)), func(c *Config, _ string) { c.Store = store })
	cookies, _ := e.login()
	const url = "/api/flow-store/traffic?from=2026-10-15T00:00:00Z&to=2026-10-16T00:00:00Z"
	get := func(extra string, status int) flowstore.TrafficReport {
		t.Helper()
		w := e.do(req{method: "GET", path: url + extra, cookies: cookies})
		var out flowstore.TrafficReport
		if w.Code != status || status == 200 && json.Unmarshal(w.Body.Bytes(), &out) != nil {
			t.Fatalf("%d: %s", w.Code, w.Body.String())
		}
		return out
	}
	report := get("&direction=out", 200)
	if report.Count != 1 || report.Bytes != 40 || report.Encrypted != 40 || report.New != 0 || len(report.Flows) != 1 {
		t.Fatalf("%+v", report)
	}
	f := report.Flows[0]
	if f.ID != "18446744073709551615" || f.App != "Example" || f.Days != 2 || f.DNS != "example.org" || len(f.Risks) != 2 || f.TLS == nil || f.TLS.JA3.Hash != "abc" {
		t.Fatalf("%+v", f)
	}
	if report.Applications[f.App].Previous != 20 || report.Hosts[f.Dst].Received != 7 || report.Domains[f.DNS].Answers != 1 {
		t.Fatal(report)
	}
	filtered := get("&alerts=yes&encrypted=yes&app=Example&q=example.org", 200)
	if filtered.Count != 1 || len(filtered.TLS) != 1 || filtered.Domains["example.org"] == nil {
		t.Fatalf("application filter lost related records: %+v", filtered)
	}
	if filtered.Applications["Example"].Previous != 0 {
		t.Fatal("current alert leaked into the previous period")
	}
	if get("&direction=in", 200).Count != 0 || len(get("&offset=100", 200).Flows) != 0 {
		t.Fatal("filters or paging")
	}
	get("&offset=-1", 400)
	get("&encrypted=maybe", 400)
	get("&typo=US", 400)
	get("&country=USA", 400)
	get("&sort=bytes&sort=unknown", 400)
	if get("&app=unknown&app=Example", 200).Count != 1 {
		t.Fatal("multi-select application filter")
	}
}

func TestTrafficWithoutStore(t *testing.T) {
	e := setup(t, withEve(eve.New(writeEve(t, ""))))
	const endpoint = "/api/flow-store/traffic"
	if w := e.do(req{method: "GET", path: endpoint}); w.Code != 401 {
		t.Fatalf("anonymous traffic request returned %d", w.Code)
	}
	cookies, _ := e.login()
	w := e.do(req{method: "GET", path: endpoint, cookies: cookies})
	var body map[string]bool
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &body) != nil || len(body) != 1 || body["available"] || !strings.Contains(w.Body.String(), `"available"`) {
		t.Fatalf("missing live fallback signal: %d %s", w.Code, w.Body.String())
	}
}

func TestReportWaitCancellation(t *testing.T) {
	s := &server{reportSlot: make(chan struct{}, 1)}
	w := httptest.NewRecorder()
	r := httptest.NewRequest("GET", "/", nil)
	_, release := s.beginReport(w, r)
	ctx, cancel := context.WithCancel(r.Context())
	cancel()
	if _, done := s.beginReport(w, r.WithContext(ctx)); done != nil {
		t.Fatal("canceled waiter acquired busy report slot")
	}
	release()
	if len(s.reportSlot) != 0 {
		t.Fatal("report slot leaked")
	}
}

func TestHistoryDeadline(t *testing.T) {
	w := &deadlineRecorder{}
	r := httptest.NewRequest("GET", "/api/flow-store", nil)
	ctx, cancel := historyContext(w, r)
	defer cancel()
	end, ok := ctx.Deadline()
	if !ok || time.Until(end) <= 30*time.Second || !w.deadline.After(end) {
		t.Fatalf("query deadline %v, write deadline %v", end, w.deadline)
	}
	cancel()
	if ctx.Err() != context.Canceled {
		t.Fatal("history query still running")
	}
}
