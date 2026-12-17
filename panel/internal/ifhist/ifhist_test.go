package ifhist

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

type clock struct{ t time.Time }

func (c *clock) now() time.Time { return c.t }

func TestRatesCounterResetAndCapacity(t *testing.T) {
	ck := &clock{t: time.Unix(1000, 0)}
	cnt := []Counters{{Name: "eth0", Rx: 1000, Tx: 500}}
	r := New(Config{Read: func() []Counters { return cnt }, Now: ck.now, Capacity: 3})

	r.Sample() // the first reading has nothing to subtract
	if got := r.Query(); len(got.Times) != 0 || len(got.Interfaces) != 0 {
		t.Fatalf("the first reading must give no point, got %+v", got)
	}

	ck.t = ck.t.Add(10 * time.Second)
	cnt = []Counters{{Name: "eth0", Rx: 3000, Tx: 1500}}
	r.Sample()
	q := r.Query()
	if len(q.Interfaces) != 1 || q.Interfaces[0].Name != "eth0" {
		t.Fatalf("one interface expected: %+v", q)
	}
	if *q.Interfaces[0].Rx[0] != 200 || *q.Interfaces[0].Tx[0] != 100 {
		t.Fatalf("rates: rx %v tx %v, want 200 and 100 bytes per second", *q.Interfaces[0].Rx[0], *q.Interfaces[0].Tx[0])
	}

	// the counter went down: a gap, not a negative or an enormous rate
	ck.t = ck.t.Add(10 * time.Second)
	cnt = []Counters{{Name: "eth0", Rx: 10, Tx: 1600}}
	r.Sample()
	q = r.Query()
	if q.Interfaces[0].Rx[1] != nil {
		t.Fatalf("a reset counter must leave a gap, got %v", *q.Interfaces[0].Rx[1])
	}
	if q.Interfaces[0].Tx[1] == nil || *q.Interfaces[0].Tx[1] != 10 {
		t.Fatalf("the sent counter did not reset and must still give 10 B/s")
	}

	// capacity: only the newest 3 points stay
	for i := 0; i < 5; i++ {
		ck.t = ck.t.Add(10 * time.Second)
		cnt = []Counters{{Name: "eth0", Rx: cnt[0].Rx + 10, Tx: cnt[0].Tx + 10}}
		r.Sample()
	}
	if q = r.Query(); len(q.Times) != 3 || len(q.Interfaces[0].Rx) != 3 {
		t.Fatalf("capacity 3 expected, got %d times", len(q.Times))
	}
}

func TestNewInterfaceAndNothingToRead(t *testing.T) {
	ck := &clock{t: time.Unix(1000, 0)}
	cnt := []Counters{{Name: "eth0", Rx: 0, Tx: 0}}
	r := New(Config{Read: func() []Counters { return cnt }, Now: ck.now})
	r.Sample()
	ck.t = ck.t.Add(5 * time.Second)
	cnt = []Counters{{Name: "eth0", Rx: 50, Tx: 0}, {Name: "wlan0", Rx: 7, Tx: 7}} // wlan0 appears now: no rate yet
	r.Sample()
	q := r.Query()
	if len(q.Interfaces) != 1 || q.Interfaces[0].Name != "eth0" {
		t.Fatalf("an interface seen the first time has no rate yet: %+v", q.Interfaces)
	}
	if New(Config{}).Query().Interfaces == nil {
		t.Fatal("an empty history must give an empty list, not null")
	}
}

func filledRecorder(t *testing.T, file string, ck *clock, cnt *[]Counters) *Recorder {
	t.Helper()
	r := New(Config{File: file, Read: func() []Counters { return *cnt }, Now: ck.now, Step: 10 * time.Second, Capacity: 10})
	r.Sample()
	for i := 1; i <= 3; i++ {
		ck.t = ck.t.Add(10 * time.Second)
		*cnt = []Counters{{Name: "eth0", Rx: uint64(i * 1000), Tx: uint64(i * 100)}}
		r.Sample()
	}
	return r
}

func TestTheHistoryComesBackAfterARestartAndTheDowntimeIsAGap(t *testing.T) {
	file := filepath.Join(t.TempDir(), "sub", "interfaces.json")
	ck := &clock{t: time.Unix(10_000, 0)}
	cnt := []Counters{{Name: "eth0", Rx: 0, Tx: 0}}
	r := filledRecorder(t, file, ck, &cnt)
	// a counter that went down leaves a gap that must survive the file too
	ck.t = ck.t.Add(10 * time.Second)
	cnt = []Counters{{Name: "eth0", Rx: 5, Tx: 400}}
	r.Sample()
	if err := r.Save(); err != nil {
		t.Fatal(err)
	}
	before := r.Query()

	// the panel is down for 50 seconds, then starts again
	ck.t = ck.t.Add(50 * time.Second)
	cnt = []Counters{{Name: "eth0", Rx: 900, Tx: 900}}
	r2 := New(Config{File: file, Read: func() []Counters { return cnt }, Now: ck.now, Step: 10 * time.Second, Capacity: 10})
	back := r2.Query()
	if len(back.Times) != len(before.Times) || len(back.Interfaces) != 1 {
		t.Fatalf("the points are back: %d of %d", len(back.Times), len(before.Times))
	}
	for i := range before.Interfaces[0].Rx {
		a, b := before.Interfaces[0].Rx[i], back.Interfaces[0].Rx[i]
		if (a == nil) != (b == nil) || (a != nil && *a != *b) {
			t.Fatalf("point %d changed over the file: %v -> %v", i, a, b)
		}
	}
	if back.Interfaces[0].Rx[3] != nil {
		t.Error("the gap of the counter that went down is lost over the file")
	}

	// the first readings after the restart: no rate from the first, then a
	// point, with empty points between for the time nobody read the counters
	r2.Sample()
	ck.t = ck.t.Add(10 * time.Second)
	cnt = []Counters{{Name: "eth0", Rx: 1900, Tx: 1000}}
	r2.Sample()
	q := r2.Query()
	last := len(q.Times) - 1
	if q.Interfaces[0].Rx[last] == nil || *q.Interfaces[0].Rx[last] != 100 {
		t.Fatalf("the newest point is 100 B/s: %v", q.Interfaces[0].Rx[last])
	}
	gaps := 0
	for i := len(before.Times); i < last; i++ {
		if q.Interfaces[0].Rx[i] == nil {
			gaps++
		}
	}
	if gaps < 5 {
		t.Errorf("50 seconds down is at least 5 empty steps of 10 s, got %d", gaps)
	}
	if q.Times[last]-before.Times[len(before.Times)-1] < 60 {
		t.Errorf("the times keep the real distance: %v", q.Times)
	}
}

func TestOldPointsAndFilesThatAreNotUsedAreLeftOut(t *testing.T) {
	dir := t.TempDir()
	ck := &clock{t: time.Unix(10_000, 0)}
	cnt := []Counters{{Name: "eth0", Rx: 0, Tx: 0}}
	file := filepath.Join(dir, "i.json")
	filledRecorder(t, file, ck, &cnt).save()

	// much later every point is older than the capacity allows
	ck.t = ck.t.Add(time.Hour)
	r := New(Config{File: file, Now: ck.now, Step: 10 * time.Second, Capacity: 10})
	if q := r.Query(); len(q.Times) != 0 {
		t.Errorf("points older than capacity x step are dropped on load: %d", len(q.Times))
	}

	// another step: the points mean something else, so the file is not used
	ck.t = time.Unix(10_000, 0).Add(30 * time.Second)
	var said string
	r2 := New(Config{File: file, Now: ck.now, Step: 30 * time.Second, Capacity: 10, Logf: func(f string, a ...any) { said = f }})
	if len(r2.Query().Times) != 0 || said == "" {
		t.Errorf("a file of another step must not be used and must be said: %q", said)
	}

	// a file that is not json, one of another version, points out of order
	for name, body := range map[string]string{"junk": "not json", "v9": `{"version":9,"step_sec":10,"ticks":[]}`} {
		f := filepath.Join(dir, name+".json")
		if err := os.WriteFile(f, []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
		if got := New(Config{File: f, Now: ck.now, Step: 10 * time.Second}).Query(); len(got.Times) != 0 {
			t.Errorf("%s: %+v", name, got)
		}
	}
	ooo := filepath.Join(dir, "ooo.json")
	_ = os.WriteFile(ooo, []byte(`{"version":1,"step_sec":10,"ticks":[{"t":10020,"rate":{"eth0":[1,1]}},{"t":10010,"rate":{"eth0":[2,2]}}]}`), 0o600)
	if got := New(Config{File: ooo, Now: ck.now, Step: 10 * time.Second, Capacity: 10}).Query(); len(got.Times) != 1 {
		t.Errorf("a point that goes back in time is not trusted: %v", got.Times)
	}
}

func TestNothingIsWrittenWithoutAFileOrAChange(t *testing.T) {
	ck := &clock{t: time.Unix(10_000, 0)}
	cnt := []Counters{{Name: "eth0", Rx: 0, Tx: 0}}
	if err := filledRecorder(t, "", ck, &cnt).Save(); err != nil {
		t.Errorf("no file, no error: %v", err)
	}
	file := filepath.Join(t.TempDir(), "i.json")
	r := filledRecorder(t, file, ck, &cnt)
	if err := r.Save(); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(file); err != nil {
		t.Fatal(err)
	}
	if err := r.Save(); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(file); err == nil {
		t.Error("a second Save with no new point must not write again")
	}
}

func TestDayPacketsPersistenceAndGaps(t *testing.T) {
	ck := &clock{t: time.Unix(10000, 0)}
	c := Counters{Name: "mirror0", Packets: 100, Dropped: 2}
	cfg := Config{Now: ck.now, File: filepath.Join(t.TempDir(), "history"), Read: func() []Counters { return []Counters{c} }}
	r := New(cfg)
	r.Sample()
	ck.t = ck.t.Add(Step)
	c.Packets += 300
	r.Sample()
	ck.t = ck.t.Add(Step)
	c.Packets = 0
	c.MissingDrops = true
	r.Sample()
	if err := r.Save(); err != nil {
		t.Fatal(err)
	}
	ck.t = ck.t.Add(2 * time.Hour)
	r = New(cfg)
	if len(r.Query().Times) != 0 {
		t.Fatal("old data leaked into Network")
	}
	row := r.Day().Interfaces[0]
	if *row.PPS[0] != 10 || *row.Drops[0] != 0 || row.PPS[1] != nil || row.Drops[1] != nil {
		t.Fatalf("bad rates %+v", row)
	}
}
