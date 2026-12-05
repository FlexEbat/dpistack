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

func TestIsLocalIsTheRuleOfTheTrafficScreen(t *testing.T) {
	for _, ip := range []string{"10.1.2.3", "172.16.0.1", "172.31.255.1", "192.168.1.5", "127.0.0.1", "169.254.1.1", "fd12::1", "fe80::1", "::1"} {
		if !IsLocal(ip) {
			t.Errorf("%s is a device", ip)
		}
	}
	for _, ip := range []string{"8.8.8.8", "172.32.0.1", "172.15.0.1", "2001:db8::1", "", "not an address"} {
		if IsLocal(ip) {
			t.Errorf("%q is not a device", ip)
		}
	}
}

func TestDecodeFlowKeepsTheAddresses(t *testing.T) {
	f, ok := DecodeFlow(flow(1, t0, `{"src_ip":"192.168.1.20","dest_ip":"8.8.8.8","flow":{"bytes_toserver":10,"bytes_toclient":90},"ndpi":{"app_protocol":"DNS"}}`))
	if !ok || f.Src != "192.168.1.20" || f.Dst != "8.8.8.8" {
		t.Fatalf("%+v ok=%v", f, ok)
	}
}

func devQuery(t *testing.T, r *Recorder, rng, by, dev string) Result {
	t.Helper()
	res, ok := r.QueryBy(rng, 5, by, dev)
	if !ok {
		t.Fatalf("QueryBy(%s, %s, %q) was refused", rng, by, dev)
	}
	return res
}

func byName(res Result) map[string]App {
	m := map[string]App{}
	for _, a := range res.Apps {
		m[a.Name] = a
	}
	return m
}

func TestADeviceGetsWhatItSentAndReceivedAndAnOutsideAddressGetsNothing(t *testing.T) {
	r := New(Config{Now: func() time.Time { return t0 }})
	at := t0.Add(-5 * time.Minute)
	// the client 192.168.1.20 started it: it sent 10, received 90
	r.Add(Flow{Time: at, App: "DNS", Sent: 10, Received: 90, Src: "192.168.1.20", Dst: "8.8.8.8"})
	// both ends are local: each gets its own direction, both count
	r.Add(Flow{Time: at, App: "SMB", Sent: 1000, Received: 4000, Src: "192.168.1.30", Dst: "192.168.1.40"})
	devs := byName(devQuery(t, r, "1h", "device", ""))
	if _, seen := devs["8.8.8.8"]; seen {
		t.Error("an address outside the network is not a device")
	}
	for _, ip := range []string{"192.168.1.20", "192.168.1.30", "192.168.1.40"} {
		if _, ok := devs[ip]; !ok {
			t.Errorf("%s must be a device: %v", ip, devs)
		}
	}
	if devs["192.168.1.20"].Total != 100 || devs["192.168.1.30"].Total != 5000 || devs["192.168.1.40"].Total != 5000 {
		t.Errorf("totals: %+v", devs)
	}
	// the applications of one device
	one := devQuery(t, r, "1h", "app", "192.168.1.20")
	if one.Device != "192.168.1.20" || len(one.Apps) != 1 || one.Apps[0].Name != "DNS" || one.Apps[0].Total != 100 {
		t.Errorf("applications of one device: %+v", one)
	}
}

func TestDeviceQueriesStepAndRefusals(t *testing.T) {
	r := New(Config{Now: func() time.Time { return t0 }})
	if res := devQuery(t, r, "1h", "device", ""); res.StepSec != 900 || len(res.Times) != 4 {
		t.Errorf("1h by device is 4 points of 15 minutes: %d points, step %d", len(res.Times), res.StepSec)
	}
	if res := devQuery(t, r, "7d", "device", ""); res.StepSec != 3600 || len(res.Times) != 168 {
		t.Errorf("7d by device is 168 points of an hour: %d points, step %d", len(res.Times), res.StepSec)
	}
	for _, c := range [][3]string{{"1h", "colour", ""}, {"1h", "device", "192.168.1.20"}, {"3d", "device", ""}} {
		if _, ok := r.QueryBy(c[0], 5, c[1], c[2]); ok {
			t.Errorf("%v must be refused", c)
		}
	}
	if res, _ := r.QueryBy("1h", 5, "app", ""); res.By != "app" || res.StepSec != 300 {
		t.Errorf("by application keeps its 5 minute steps: %+v", res)
	}
}

func TestTheDevicesBeyondTheTopAreOtherDevices(t *testing.T) {
	r := New(Config{Now: func() time.Time { return t0 }})
	for i := 1; i <= 8; i++ {
		r.Add(Flow{Time: t0, App: "TLS", Received: uint64(i * 100), Src: "10.0.0." + string(rune('0'+i)), Dst: "1.1.1.1"})
	}
	res, _ := r.QueryBy("1h", 3, "device", "")
	if len(res.Apps) != 4 || res.Apps[3].Name != OtherDevices {
		t.Fatalf("3 devices and the rest: %+v", res.Apps)
	}
	if res.Apps[0].Name != "10.0.0.8" || res.Apps[3].Total != 100+200+300+400+500 {
		t.Errorf("order and rest: %+v", res.Apps)
	}
}

func TestTheDevicePairsInABucketAreBounded(t *testing.T) {
	r := New(Config{Now: func() time.Time { return t0 }})
	for i := 0; i < MaxPairs+100; i++ {
		ip := "10.1." + itoa(i/250) + "." + itoa(i%250+1)
		r.Add(Flow{Time: t0, App: "TLS", Received: 1, Src: ip, Dst: "1.1.1.1"})
	}
	r.mu.Lock()
	pairs := 0
	for _, apps := range r.devices[deviceBucketOf(t0)] {
		pairs += len(apps)
	}
	r.mu.Unlock()
	if pairs > MaxPairs+1 {
		t.Errorf("%d pairs in one bucket, the bound is %d (+ Other devices)", pairs, MaxPairs)
	}
	res, _ := r.QueryBy("1h", 500, "device", "")
	var total float64
	for _, a := range res.Apps {
		total += a.Total
	}
	if total != float64(MaxPairs+100) {
		t.Errorf("no byte is lost to the bound: %v", total)
	}
	if byName(res)[OtherDevices].Total != 100 {
		t.Errorf("the 100 beyond the bound are Other devices: %+v", byName(res)[OtherDevices])
	}
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	s := ""
	for n > 0 {
		s = string(rune('0'+n%10)) + s
		n /= 10
	}
	return s
}

func TestDevicesSurviveASaveAndAVersion1FileStillLoads(t *testing.T) {
	file := filepath.Join(t.TempDir(), "traffic.json")
	r := New(Config{File: file, Now: func() time.Time { return t0 }})
	r.Add(Flow{Time: t0.Add(-time.Hour), App: "DNS", Sent: 4, Received: 6, Src: "192.168.1.20", Dst: "8.8.8.8"})
	if err := r.Save(); err != nil {
		t.Fatal(err)
	}
	r2 := New(Config{File: file, Now: func() time.Time { return t0 }})
	if d := byName(devQuery(t, r2, "6h", "device", "")); d["192.168.1.20"].Total != 10 {
		t.Errorf("devices after a restart: %+v", d)
	}
	// a file of version 1 has applications only; it loads, with no devices
	v1 := filepath.Join(t.TempDir(), "v1.json")
	if err := writeFile(v1, `{"version":1,"buckets":{"`+itoa(int(bucketOf(t0.Add(-time.Hour))))+`":{"TLS":{"rx":5,"tx":5,"flows":1}}}}`); err != nil {
		t.Fatal(err)
	}
	r3 := New(Config{File: v1, Now: func() time.Time { return t0 }})
	if res, _ := r3.Query("6h", 5); len(res.Apps) != 1 || res.Apps[0].Total != 10 {
		t.Errorf("the applications of a version 1 file: %+v", res.Apps)
	}
	if res := devQuery(t, r3, "6h", "device", ""); len(res.Apps) != 0 {
		t.Errorf("a version 1 file has no devices: %+v", res.Apps)
	}
}

func TestOldDeviceBucketsAreDroppedOnLoad(t *testing.T) {
	file := filepath.Join(t.TempDir(), "traffic.json")
	now := t0
	r := New(Config{File: file, Now: func() time.Time { return now }})
	r.Add(Flow{Time: t0.Add(-time.Hour), App: "DNS", Received: 1, Src: "192.168.1.20", Dst: "8.8.8.8"})
	_ = r.Save()
	now = t0.Add(Keep + 2*time.Hour)
	r2 := New(Config{File: file, Now: func() time.Time { return now }})
	if res, _ := r2.QueryBy("7d", 5, "device", ""); len(res.Apps) != 0 {
		t.Errorf("a device bucket older than a week must be dropped: %+v", res.Apps)
	}
}
