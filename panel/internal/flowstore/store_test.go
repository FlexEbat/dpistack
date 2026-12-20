package flowstore

import (
	"compress/gzip"
	"context"
	"fmt"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}
func fixture(t *testing.T) (*Store, *time.Time) {
	root := t.TempDir()
	now := time.Date(2026, 12, 19, 10, 0, 0, 0, time.UTC)
	s, err := New(Config{Dir: filepath.Join(root, "store"), Source: filepath.Join(root, "eve.json"), Now: func() time.Time { return now }, MaxAge: 30 * 24 * time.Hour, MaxBytes: 1e7})
	must(t, err)
	return s, &now
}
func line(tm time.Time, typ string) string {
	return fmt.Sprintf(`{"timestamp":%q,"event_type":%q,"src_ip":"10.0.0.1","dest_ip":"1.1.1.1","dest_port":443,"tls":{"sni":"example.com"},"ndpi":{"app_protocol":"HTTPS"},"http":{"hostname":"web.example.com"},"alert":{"severity":1,"signature_id":123}}`+"\n", tm.Format("2006-01-02T15:04:05.000000-0700"), typ)
}
func search(t *testing.T, s *Store, raw string) Page {
	v, err := url.ParseQuery(raw)
	must(t, err)
	q, err := ParseQuery(v)
	must(t, err)
	p, err := s.Search(t.Context(), q)
	must(t, err)
	return p
}
func TestHistory(t *testing.T) {
	s, now := fixture(t)
	s.Mark = func(ctx context.Context, data []byte) ([]string, error) { return []string{"panel:abc"}, nil }
	a := line(*now, "alert")
	b := line(now.Add(-24*time.Hour), "flow")
	c := line(now.Add(-48*time.Hour), "dns")
	must(t, os.WriteFile(s.Source, []byte(b+a+"bad\n"+c+a[:30]), 0600))
	must(t, s.Poll(t.Context()))
	p := search(t, s, "limit=2")
	if len(p.Events) != 2 || p.Events[0].Type != "alert" || p.Events[0].SuppressedBy != "panel:abc" || p.Cursor == "" {
		t.Fatalf("%+v", p)
	}
	if next := search(t, s, "cursor="+p.Cursor); len(next.Events) != 1 || next.Events[0].Type != "dns" {
		t.Fatal(next)
	}
	for _, filter := range []string{"q=EXAMPLE", "src=10.0.0.1&dst=1.1.1.1&port=443", "ip=1.1.1.1&sid=123&sev=1", "app=https&sni=example.com&host=web&domain=example"} {
		if n := len(search(t, s, filter).Events); n != 3 {
			t.Errorf("%s got %d", filter, n)
		}
	}
	for _, filter := range []string{"suppressed=true", "type=flow", "from=2026-12-18T00:00:00Z&to=2026-12-19T00:00:00Z"} {
		if n := len(search(t, s, filter).Events); n != 1 {
			t.Errorf("%s got %d", filter, n)
		}
	}
	s, err := New(s.Config)
	must(t, err)
	f, err := os.OpenFile(s.Source, os.O_APPEND|os.O_WRONLY, 0)
	must(t, err)
	_, err = f.WriteString(a[30:])
	must(t, err)
	must(t, f.Close())
	must(t, s.Poll(t.Context()))
	info, err := s.Info(t.Context())
	must(t, err)
	if info.Rows != 4 || len(info.Days) != 3 || info.Bytes <= 0 || info.DaysLeft == nil {
		t.Fatal(info)
	}
	p = search(t, s, "limit=1")
	if next := search(t, s, "cursor="+p.Cursor); len(next.Events) != 3 || next.Events[0].Type != "alert" {
		t.Fatal(next)
	}
	s.MaxBytes = info.Bytes - info.Days[0].Bytes
	must(t, s.Poll(t.Context()))
	if len(search(t, s, "").Events) != 3 {
		t.Fatal("size retention")
	}
	s.MaxAge = 12 * time.Hour
	must(t, s.Poll(t.Context()))
	if len(search(t, s, "").Events) != 2 {
		t.Fatal("age retention")
	}
	*now = now.Add(13 * time.Hour)
	must(t, s.Poll(t.Context()))
	if len(search(t, s, "").Events) != 0 {
		t.Fatal("hour retention")
	}
}
func TestRotationAndRecovery(t *testing.T) {
	s, now := fixture(t)
	a := line(*now, "flow")
	must(t, os.WriteFile(s.Source, []byte(a), 0600))
	must(t, s.Poll(t.Context()))
	must(t, os.Rename(s.Source, s.Source+".1"))
	must(t, os.WriteFile(s.Source, []byte(line(now.Add(-time.Hour), "dns")), 0600))
	f, err := os.Create(s.Source + ".2.gz")
	must(t, err)
	z := gzip.NewWriter(f)
	_, err = z.Write([]byte(a + line(now.Add(-2*time.Hour), "tls")))
	must(t, err)
	must(t, z.Close())
	must(t, f.Close())
	must(t, s.Poll(t.Context()))
	must(t, os.Remove(filepath.Join(s.Dir, "offsets.json")))
	s, err = New(s.Config)
	must(t, err)
	must(t, s.Poll(t.Context()))
	if p := search(t, s, ""); len(p.Events) != 3 {
		t.Fatal(p)
	}
	must(t, os.WriteFile(s.Source, []byte(line(now.Add(-3*time.Hour), "http")), 0600))
	must(t, s.Poll(t.Context()))
	if p := search(t, s, ""); len(p.Events) != 4 {
		t.Fatal(p)
	}
}
func TestLimitsAndValidation(t *testing.T) {
	d, b, err := ParseLimits("6w", "2TiB")
	must(t, err)
	if d != 42*24*time.Hour || b != 2<<40 {
		t.Fatal(d, b)
	}
	for _, bad := range []string{"limit=501", "limit=0", "ip=foo", "src=1", "port=65536", "sev=4", "sid=-1", "from=bad", "to=bad", "cursor=1", "suppressed=x", "q=a&q=b", "unknown=y"} {
		v, _ := url.ParseQuery(bad)
		if _, err := ParseQuery(v); err == nil {
			t.Error(bad)
		}
	}
	s, now := fixture(t)
	s.MaxBytes = 1e6
	must(t, os.WriteFile(s.Source, []byte(strings.Repeat(line(*now, "flow"), 5000)), 0600))
	must(t, s.Poll(t.Context()))
	info, err := s.Info(t.Context())
	must(t, err)
	if info.Bytes > s.MaxBytes || info.Rows == 0 || info.Rows >= 5000 {
		t.Fatal(info)
	}
}

func TestOversizedTailAndMalformedAlert(t *testing.T) {
	s, now := fixture(t)
	s.Mark = func(context.Context, []byte) ([]string, error) {
		t.Fatal("sent a malformed alert for marking")
		return nil, nil
	}
	bad := fmt.Sprintf(`{"timestamp":%q,"event_type":"alert"}`+"\n", now.Format(time.RFC3339))
	input := bad + line(*now, "dns") + strings.Repeat("x", 70000)
	must(t, os.WriteFile(s.Source, []byte(input), 0600))
	must(t, s.Poll(t.Context()))
	if p := search(t, s, ""); len(p.Events) != 1 || p.Events[0].Type != "dns" {
		t.Fatal(p)
	}
	must(t, os.WriteFile(s.Source, []byte(input+"\n"+line(*now, "http")), 0600))
	must(t, s.Poll(t.Context()))
	if p := search(t, s, ""); len(p.Events) != 2 {
		t.Fatal(p)
	}
}

func TestEventInspection(t *testing.T) {
	s, now := fixture(t)
	raw := fmt.Sprintf(`{"timestamp":%q, "event_type":"alert","flow_id":18446744073709551615,"alert":{"category":"Possible Leak","signature_id":123},"nested":{"flow_id":2}}`, now.Format(time.RFC3339))
	other := strings.ReplaceAll(strings.ReplaceAll(raw, "615", "614"), "Possible Leak", "Other")
	must(t, os.WriteFile(s.Source, []byte(raw+"\n"+strings.Repeat(other+"\n", 501)), 0600))
	must(t, s.Poll(t.Context()))
	for _, f := range []string{"flow_id=18446744073709551615", "category=possible+LEAK", "sid=123&flow_id=18446744073709551615&category=leak"} {
		p := search(t, s, f+"&raw=true")
		if len(p.Events) != 1 || p.Events[0].Raw != raw {
			t.Fatalf("%s returned %d or changed raw event", f, len(p.Events))
		}
	}
	if p := search(t, s, "flow_id=2"); len(p.Events) != 0 {
		t.Fatal("nested ID matched")
	}
	if p := search(t, s, "limit=1"); p.Events[0].Raw != "" {
		t.Fatal("raw must be opt-in")
	}
	for _, bad := range []string{"raw=1", "flow_id=-1", "flow_id=18446744073709551616", "flow_id=1e2", "flow_id=1&flow_id=2"} {
		v, _ := url.ParseQuery(bad)
		if _, err := ParseQuery(v); err == nil {
			t.Error(bad)
		}
	}
	// Old days have no expression index. The predicate must still work.
	db, err := s.open(now.Format(dayFormat), true)
	must(t, err)
	_, err = db.Exec("DROP INDEX by_flow")
	must(t, err)
	must(t, db.Close())
	if p := search(t, s, "flow_id=18446744073709551615"); len(p.Events) != 1 {
		t.Fatal("old database")
	}
}

func TestTrafficPagingAndFacets(t *testing.T) {
	s, now := fixture(t)
	var raw strings.Builder
	for i := 1; i <= 102; i++ {
		fmt.Fprintf(&raw, `{"timestamp":"%s","event_type":"netflow","src_ip":"203.0.113.1","dest_ip":"10.0.0.1","flow_id":%d,"netflow":{"bytes":%d,"pkts":1}}`+"\n", now.Add(-time.Duration(i)*time.Minute).Format(time.RFC3339), i, i)
	}
	must(t, os.WriteFile(s.Source, []byte(raw.String()), 0600))
	must(t, s.Poll(t.Context()))
	q := TrafficQuery{From: now.Add(-2 * time.Hour), To: *now, Home: []netip.Prefix{netip.MustParsePrefix("10.0.0.0/8")}, Lookup: func(ip netip.Addr) (string, string) {
		if ip.String() != "203.0.113.1" {
			t.Fatal(ip)
		}
		return "US", "AS123 Example"
	}, Direction: "in", Countries: []string{"US"}, Apps: []string{"unknown"}}
	report, err := s.Traffic(t.Context(), q)
	must(t, err)
	if report.Count != 102 || len(report.Flows) != 100 || report.Flows[0].ID != "1" || report.Owners["AS123 Example"].Flows != 102 || report.Countries["US"].Sent != 5253 {
		t.Fatal(report)
	}
	q.Sort = "bytes"
	q.Offset = 100
	report, err = s.Traffic(t.Context(), q)
	must(t, err)
	if len(report.Flows) != 2 || report.Flows[0].ID != "2" || report.Bytes != 5253 {
		t.Fatal(report)
	}
	q.Countries = []string{"DE"}
	report, err = s.Traffic(t.Context(), q)
	must(t, err)
	if report.Count != 0 || report.CountryCounts["US"] != 102 {
		t.Fatal(report)
	}
}

func TestTrafficPriorDaysAndDNS(t *testing.T) {
	s, now := fixture(t)
	old := now.Add(-4 * 24 * time.Hour)
	dns := func(tm time.Time) string {
		return fmt.Sprintf(`{"timestamp":"%s","event_type":"dns","src_ip":"10.0.0.1","dest_ip":"1.1.1.1","dns":{"type":"answer","queries":[{"rrname":"Test.Example"}],"rcode":"NXDOMAIN"}}`+"\n", tm.Format(time.RFC3339))
	}
	must(t, os.WriteFile(s.Source, []byte(line(old, "flow")+strings.Replace(dns(old), "Test.Example", "TEST.EXAMPLE.", 1)+dns(now.Add(-time.Minute))+line(now.Add(-time.Minute), "flow")), 0600))
	must(t, s.Poll(t.Context()))
	report, err := s.Traffic(t.Context(), TrafficQuery{From: now.Add(-time.Hour), To: *now})
	must(t, err)
	d := report.Domains["test.example"]
	if report.New != 0 || report.Count != 1 || report.Flows[0].Days != 2 || d == nil || d.New || d.NX != 1 || d.Answers != 1 {
		t.Fatalf("%+v %+v", report, d)
	}
}

func TestTrafficEncryptedBytes(t *testing.T) {
	s, now := fixture(t)
	var input strings.Builder
	for i, fields := range []string{
		`"app_proto":"tls","ndpi":{"app_protocol":"Video"}`,
		`"ndpi":{"proto":"QUIC.Google"}`,
		`"ndpi":{"app_protocol":"TLS.YouTube"}`,
		`"app_proto":"tls","ndpi":{"proto":"TLS.Example","encrypted":0}`,
		`"ndpi":{"proto":"Unknown","encrypted":1}`,
		`"app_proto":"http"`,
	} {
		fmt.Fprintf(&input, `{"timestamp":"%s","event_type":"flow","src_ip":"10.0.0.1","dest_ip":"1.1.1.1","flow":{"bytes_toserver":%d},%s}`+"\n", now.Add(-time.Minute).Format(time.RFC3339), 1<<i, fields)
	}
	must(t, os.WriteFile(s.Source, []byte(input.String()), 0600))
	must(t, s.Poll(t.Context()))
	q := TrafficQuery{From: now.Add(-time.Hour), To: *now}
	report, err := s.Traffic(t.Context(), q)
	must(t, err)
	const encrypted = 1 + 2 + 4 + 16
	if report.Bytes != 63 || report.Encrypted != encrypted || report.Applications["Video"] == nil {
		t.Fatalf("incorrect classification: %+v", report)
	}
	q.Encrypted = "yes"
	report, err = s.Traffic(t.Context(), q)
	must(t, err)
	if report.Count != 4 || report.Bytes != encrypted {
		t.Fatalf("encrypted filter: %+v", report)
	}
}

func TestNetworkInventory(t *testing.T) {
	s, now := fixture(t)
	var raw strings.Builder
	for i, event := range []string{
		`"event_type":"alert","alert":{"signature":"Past","signature_id":2}`,
		`"event_type":"dhcp","dhcp":{"hostname":"printer","assigned_ip":"10.0.0.1"}`,
		`"event_type":"dns","dns":{"type":"query","rrname":"example.org"}`,
		`"event_type":"tls","tls":{"sni":"example.org"}`,
		`"event_type":"alert","alert":{"signature":"Now","signature_id":3},"ether":{"src_mac":"00:00:00:00:00:01"}`,
		`"event_type":"netflow","netflow":{"bytes":45}`,
		`"event_type":"flow","flow":{"bytes_toserver":60,"bytes_toclient":12},"ndpi":{"proto":"TLS"}`,
	} {
		at := now.Add(time.Duration(i-10) * time.Minute)
		if i == 0 {
			at = now.Add(-48 * time.Hour)
		}
		fmt.Fprintf(&raw, `{"timestamp":"%s","src_ip":"10.0.0.1","dest_ip":"10.1.0.1","flow_id":8123,%s}`+"\n", at.Format(time.RFC3339), event)
	}
	must(t, os.WriteFile(s.Source, []byte(raw.String()), 0600))
	must(t, s.Poll(t.Context()))
	report, err := s.Network(t.Context(), TrafficQuery{From: now.Add(-time.Hour), To: *now}, "All=10.0.0.0/8,Lab=10.0.0.0/24", nil)
	must(t, err)
	a := report.Assets["10.0.0.1"]
	if a == nil || a.Name != "printer" || a.MAC == "" || a.First != now.Add(-48*time.Hour).Format(time.RFC3339) || a.Week["Past"] != 1 || a.Alerts != 1 || !a.DNS["example.org"] || !a.TLS["example.org"] || a.Apps["TLS"] != 72 {
		t.Fatalf("%+v", a)
	}
	if len(report.Pairs) != 1 || report.Pairs[0].Bytes != 72 || report.Matrix["Lab"]["All"] != 60 || report.Matrix["All"]["Lab"] != 12 {
		t.Fatalf("%+v", report)
	}
}
