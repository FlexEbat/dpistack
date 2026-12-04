package ifhist

import (
	"testing"
	"time"
)

type clock struct{ t time.Time }

func (c *clock) now() time.Time { return c.t }

func TestRatesCounterResetAndCapacity(t *testing.T) {
	ck := &clock{t: time.Unix(1000, 0)}
	cnt := []Counters{{"eth0", 1000, 500}}
	r := New(Config{Read: func() []Counters { return cnt }, Now: ck.now, Capacity: 3})

	r.Sample() // the first reading has nothing to subtract
	if got := r.Query(); len(got.Times) != 0 || len(got.Interfaces) != 0 {
		t.Fatalf("the first reading must give no point, got %+v", got)
	}

	ck.t = ck.t.Add(10 * time.Second)
	cnt = []Counters{{"eth0", 3000, 1500}}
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
	cnt = []Counters{{"eth0", 10, 1600}}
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
		cnt = []Counters{{"eth0", cnt[0].Rx + 10, cnt[0].Tx + 10}}
		r.Sample()
	}
	if q = r.Query(); len(q.Times) != 3 || len(q.Interfaces[0].Rx) != 3 {
		t.Fatalf("capacity 3 expected, got %d times", len(q.Times))
	}
}

func TestNewInterfaceAndNothingToRead(t *testing.T) {
	ck := &clock{t: time.Unix(1000, 0)}
	cnt := []Counters{{"eth0", 0, 0}}
	r := New(Config{Read: func() []Counters { return cnt }, Now: ck.now})
	r.Sample()
	ck.t = ck.t.Add(5 * time.Second)
	cnt = []Counters{{"eth0", 50, 0}, {"wlan0", 7, 7}} // wlan0 appears now: no rate yet
	r.Sample()
	q := r.Query()
	if len(q.Interfaces) != 1 || q.Interfaces[0].Name != "eth0" {
		t.Fatalf("an interface seen the first time has no rate yet: %+v", q.Interfaces)
	}
	if New(Config{}).Query().Interfaces == nil {
		t.Fatal("an empty history must give an empty list, not null")
	}
}
