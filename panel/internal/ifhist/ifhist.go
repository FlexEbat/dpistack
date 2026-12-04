// Package ifhist keeps a short history of the byte rate of each network
// interface, so the Network screen can draw a sparkline. The kernel only has
// cumulative counters; the history is the difference between two readings.
// It lives in memory: after a restart of the panel it starts empty and fills
// again (one hour at the default step).
package ifhist

import (
	"context"
	"math"
	"sort"
	"sync"
	"time"
)

// Step is the time between two readings; Capacity readings are kept.
const (
	Step     = 30 * time.Second
	Capacity = 120 // one hour at Step
)

// Counters is one reading of one interface: cumulative bytes.
type Counters struct {
	Name string
	Rx   uint64
	Tx   uint64
}

// Config builds a Recorder.
type Config struct {
	Read     func() []Counters // the counters of every interface now
	Now      func() time.Time  // nil means time.Now
	Step     time.Duration     // zero means Step
	Capacity int               // zero means Capacity
}

type tick struct {
	t    int64
	rate map[string][2]float64 // bytes per second received and sent; NaN: not known
}

// Recorder samples the counters and answers queries.
type Recorder struct {
	cfg  Config
	mu   sync.Mutex
	prev map[string]Counters
	at   time.Time
	ring []tick
}

// New returns an empty Recorder.
func New(cfg Config) *Recorder {
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	if cfg.Step <= 0 {
		cfg.Step = Step
	}
	if cfg.Capacity <= 0 {
		cfg.Capacity = Capacity
	}
	return &Recorder{cfg: cfg}
}

// Sample takes one reading. The first reading of an interface has nothing to
// subtract and gives no rate. A counter that went down (the interface was
// reset or reloaded) is skipped for that interval instead of being drawn as a
// huge or negative rate.
func (r *Recorder) Sample() {
	if r.cfg.Read == nil {
		return
	}
	cur := r.cfg.Read()
	now := r.cfg.Now()
	r.mu.Lock()
	defer r.mu.Unlock()
	secs := now.Sub(r.at).Seconds()
	t := tick{t: now.Unix(), rate: map[string][2]float64{}}
	next := make(map[string]Counters, len(cur))
	for _, c := range cur {
		next[c.Name] = c
		p, ok := r.prev[c.Name]
		if !ok || r.at.IsZero() || secs <= 0 {
			continue
		}
		rx, tx := math.NaN(), math.NaN()
		if c.Rx >= p.Rx {
			rx = float64(c.Rx-p.Rx) / secs
		}
		if c.Tx >= p.Tx {
			tx = float64(c.Tx-p.Tx) / secs
		}
		t.rate[c.Name] = [2]float64{rx, tx}
	}
	r.prev, r.at = next, now
	if len(t.rate) == 0 {
		return
	}
	r.ring = append(r.ring, t)
	if over := len(r.ring) - r.cfg.Capacity; over > 0 {
		r.ring = append(r.ring[:0], r.ring[over:]...)
	}
}

// Run samples once at once and then every step until ctx ends.
func (r *Recorder) Run(ctx context.Context) {
	r.Sample()
	tk := time.NewTicker(r.cfg.Step)
	defer tk.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tk.C:
			r.Sample()
		}
	}
}

// Series is the history of one interface; a null is an interval with no rate.
type Series struct {
	Name string     `json:"name"`
	Rx   []*float64 `json:"rx"`
	Tx   []*float64 `json:"tx"`
}

// Result is the answer of Query: the times (unix seconds) shared by every
// series, and one series per interface that has any rate.
type Result struct {
	StepSec    int      `json:"step_sec"`
	Times      []int64  `json:"times"`
	Interfaces []Series `json:"interfaces"`
}

func ptr(v float64) *float64 {
	if math.IsNaN(v) || math.IsInf(v, 0) {
		return nil
	}
	return &v
}

// Query returns the whole history, oldest first.
func (r *Recorder) Query() Result {
	r.mu.Lock()
	defer r.mu.Unlock()
	res := Result{StepSec: int(r.cfg.Step / time.Second), Times: []int64{}, Interfaces: []Series{}}
	names := map[string]bool{}
	for _, t := range r.ring {
		res.Times = append(res.Times, t.t)
		for n := range t.rate {
			names[n] = true
		}
	}
	list := make([]string, 0, len(names))
	for n := range names {
		list = append(list, n)
	}
	sort.Strings(list)
	for _, n := range list {
		s := Series{Name: n, Rx: make([]*float64, len(r.ring)), Tx: make([]*float64, len(r.ring))}
		for i, t := range r.ring {
			if v, ok := t.rate[n]; ok {
				s.Rx[i], s.Tx[i] = ptr(v[0]), ptr(v[1])
			}
		}
		res.Interfaces = append(res.Interfaces, s)
	}
	return res
}
