package apphist

import (
	"path/filepath"
	"testing"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/eve"
)

var t0 = time.Date(2026, 12, 3, 12, 0, 0, 0, time.UTC)

func flow(id uint64, at time.Time, line string) eve.Event {
	return eve.Event{ID: id, Type: "flow", Time: at, Line: []byte(line)}
}

func TestDecodeFlowChoosesTheApplication(t *testing.T) {
	cases := []struct {
		name, line, app string
		rx, tx          uint64
		ok              bool
	}{
		{"ndpi wins", `{"flow":{"bytes_toserver":10,"bytes_toclient":90},"ndpi":{"app_protocol":"BitTorrent"},"app_proto":"tls"}`, "BitTorrent", 90, 10, true},
		{"unknown ndpi falls back to the layer", `{"flow":{"bytes_toserver":1,"bytes_toclient":2},"ndpi":{"app_protocol":"Unknown"},"app_proto":"dns"}`, "dns", 2, 1, true},
		{"failed layer is Other", `{"flow":{"bytes_toserver":1,"bytes_toclient":2},"app_proto":"failed"}`, Other, 2, 1, true},
		{"no bytes counts nothing", `{"flow":{"bytes_toserver":0,"bytes_toclient":0},"ndpi":{"app_protocol":"TLS"}}`, "", 0, 0, false},
		{"not json counts nothing", `nope`, "", 0, 0, false},
	}
	for _, c := range cases {
		f, ok := DecodeFlow(flow(1, t0, c.line))
		if ok != c.ok || f.App != c.app || f.Received != c.rx || f.Sent != c.tx {
			t.Errorf("%s: got %+v ok=%v", c.name, f, ok)
		}
	}
	if _, ok := DecodeFlow(eve.Event{Type: "alert", Time: t0, Line: []byte(`{}`)}); ok {
		t.Error("an alert is not a flow")
	}
	if _, ok := DecodeFlow(flow(1, time.Time{}, `{"flow":{"bytes_toserver":5}}`)); ok {
		t.Error("a flow with no time cannot be placed in a bucket")
	}
}

func TestQueryAddsBytesPerBucketAndGroupsTheRestAsOther(t *testing.T) {
	r := New(Config{Now: func() time.Time { return t0 }})
	r.Add(Flow{Time: t0.Add(-2 * time.Minute), App: "TLS", Received: 700, Sent: 300})
	r.Add(Flow{Time: t0.Add(-2 * time.Minute), App: "TLS", Received: 100})
	r.Add(Flow{Time: t0.Add(-40 * time.Minute), App: "DNS", Received: 50})
	r.Add(Flow{Time: t0.Add(-41 * time.Minute), App: "NTP", Received: 5})
	res, ok := r.Query("1h", 2)
	if !ok || len(res.Times) != 12 || res.StepSec != 300 {
		t.Fatalf("1h at 5 minutes is 12 points: %+v", res)
	}
	names := []string{}
	for _, a := range res.Apps {
		names = append(names, a.Name)
	}
	if len(names) != 3 || names[0] != "TLS" || names[1] != "DNS" || names[2] != Other {
		t.Fatalf("top 2 and the rest as Other: %v", names)
	}
	if res.Apps[0].Total != 1100 || res.Apps[0].Flows != 2 || res.Apps[2].Total != 5 {
		t.Errorf("totals: %+v", res.Apps)
	}
	if _, ok := r.Query("3d", 6); ok {
		t.Error("a range that is not offered must be refused")
	}
}

func TestOldAndFutureFlowsAreNotCounted(t *testing.T) {
	r := New(Config{Now: func() time.Time { return t0 }})
	r.Add(Flow{Time: t0.Add(-Keep - time.Hour), App: "TLS", Received: 1})
	r.Add(Flow{Time: t0.Add(2 * time.Hour), App: "TLS", Received: 1})
	if res, _ := r.Query("7d", 6); len(res.Apps) != 0 {
		t.Errorf("neither flow belongs: %+v", res.Apps)
	}
}

func TestAnApplicationFloodIsBoundedInOneBucket(t *testing.T) {
	r := New(Config{Now: func() time.Time { return t0 }})
	for i := 0; i < MaxApps+30; i++ {
		r.Add(Flow{Time: t0, App: "app" + string(rune('A'+i%26)) + string(rune('a'+i/26)), Received: 1})
	}
	r.mu.Lock()
	n := len(r.buckets[bucketOf(t0)])
	r.mu.Unlock()
	if n > MaxApps+1 {
		t.Errorf("%d applications in one bucket, the bound is %d (+ Other)", n, MaxApps)
	}
}

func TestIngestCountsEachEventOnce(t *testing.T) {
	r := New(Config{Now: func() time.Time { return t0 }})
	ev := []eve.Event{flow(1, t0, `{"flow":{"bytes_toclient":10},"ndpi":{"app_protocol":"TLS"}}`), flow(2, t0, `{"flow":{"bytes_toclient":20},"ndpi":{"app_protocol":"TLS"}}`)}
	r.Ingest(ev)
	r.Ingest(ev) // the same events again, as when a caller asks for "after 0" twice
	if res, _ := r.Query("1h", 6); res.Apps[0].Total != 30 || r.LastID() != 2 {
		t.Errorf("each event is counted once: total %v, last id %d", res.Apps[0].Total, r.LastID())
	}
}

func TestSaveAndLoadKeepTheHistoryAndDropWhatIsOld(t *testing.T) {
	file := filepath.Join(t.TempDir(), "sub", "traffic.json")
	now := t0
	r := New(Config{File: file, Now: func() time.Time { return now }})
	r.Add(Flow{Time: t0.Add(-time.Hour), App: "TLS", Received: 123})
	if err := r.Save(); err != nil {
		t.Fatal(err)
	}
	now = t0.Add(Keep - 2*time.Hour) // the flow is 6 days 23 hours old: still kept
	r2 := New(Config{File: file, Now: func() time.Time { return now }})
	if res, _ := r2.Query("7d", 6); len(res.Apps) != 1 || res.Apps[0].Total != 123 {
		t.Errorf("history after a restart: %+v", res.Apps)
	}
	now = t0.Add(Keep + 2*time.Hour) // now it is older than a week
	r3 := New(Config{File: file, Now: func() time.Time { return now }})
	if res, _ := r3.Query("7d", 6); len(res.Apps) != 0 {
		t.Errorf("a bucket older than a week must be dropped on load: %+v", res.Apps)
	}
}

func TestAFileThatIsNotAHistoryStartsEmptyAndSaysSo(t *testing.T) {
	file := filepath.Join(t.TempDir(), "traffic.json")
	if err := writeFile(file, `{"version":9}`); err != nil {
		t.Fatal(err)
	}
	var said string
	r := New(Config{File: file, Now: func() time.Time { return t0 }, Logf: func(f string, a ...any) { said = f }})
	if res, _ := r.Query("1h", 6); len(res.Apps) != 0 || said == "" {
		t.Errorf("empty and logged expected, said %q", said)
	}
}
