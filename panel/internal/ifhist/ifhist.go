// Package ifhist keeps a short history of the byte rate of each network
// interface, so the Network screen can draw a sparkline. The kernel only has
// cumulative counters; the history is the difference between two readings.
// It is kept for one hour at the default step. With a file it is saved and
// read again after a restart of the panel, and the time the panel was down
// shows as a gap, not as a shorter history.
package ifhist

import (
	"context"
	"encoding/json"
	"math"
	"os"
	"path/filepath"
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
	File     string            // interfaces.json; empty keeps the history in memory only
	Logf     func(string, ...any)
}

type tick struct {
	t    int64
	rate map[string][2]float64 // bytes per second received and sent; NaN: not known
}

// Recorder samples the counters and answers queries.
type Recorder struct {
	cfg   Config
	mu    sync.Mutex
	prev  map[string]Counters
	at    time.Time
	ring  []tick
	dirty bool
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
	if cfg.Logf == nil {
		cfg.Logf = func(string, ...any) {}
	}
	r := &Recorder{cfg: cfg}
	if cfg.File != "" {
		r.load()
	}
	return r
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
	// A time with no reading (the panel was down) is drawn as a gap, one empty
	// point for each missed step, so the sparkline keeps the shape of time.
	if n := len(r.ring); n > 0 {
		step := int64(r.cfg.Step / time.Second)
		missed := (t.t-r.ring[n-1].t)/step - 1
		if missed > int64(r.cfg.Capacity) {
			missed = int64(r.cfg.Capacity)
		}
		for i := int64(0); i < missed; i++ {
			r.ring = append(r.ring, tick{t: r.ring[n-1].t + (i+1)*step, rate: map[string][2]float64{}})
		}
	}
	r.ring = append(r.ring, t)
	if over := len(r.ring) - r.cfg.Capacity; over > 0 {
		r.ring = append(r.ring[:0], r.ring[over:]...)
	}
	r.dirty = true
}

// SaveEvery is how often Run saves the history to its file.
const SaveEvery = 5 * time.Minute

// Run samples once at once and then every step until ctx ends, saves every
// SaveEvery and once more when ctx ends.
func (r *Recorder) Run(ctx context.Context) {
	r.Sample()
	tk := time.NewTicker(r.cfg.Step)
	sv := time.NewTicker(SaveEvery)
	defer tk.Stop()
	defer sv.Stop()
	for {
		select {
		case <-ctx.Done():
			r.save()
			return
		case <-tk.C:
			r.Sample()
		case <-sv.C:
			r.save()
		}
	}
}

func (r *Recorder) save() {
	if err := r.Save(); err != nil {
		r.cfg.Logf("interface history: not saved: %v", err)
	}
}

type fileTick struct {
	T    int64                  `json:"t"`
	Rate map[string][2]*float64 `json:"rate"`
}

type file struct {
	Version int        `json:"version"`
	StepSec int        `json:"step_sec"`
	Ticks   []fileTick `json:"ticks"`
}

// Save writes the history to the file through a temporary file. It does
// nothing without a file or without a new point since the last save.
func (r *Recorder) Save() error {
	if r.cfg.File == "" {
		return nil
	}
	r.mu.Lock()
	if !r.dirty {
		r.mu.Unlock()
		return nil
	}
	f := file{Version: 1, StepSec: int(r.cfg.Step / time.Second)}
	for _, t := range r.ring {
		ft := fileTick{T: t.t, Rate: map[string][2]*float64{}}
		for n, v := range t.rate {
			ft.Rate[n] = [2]*float64{ptr(v[0]), ptr(v[1])}
		}
		f.Ticks = append(f.Ticks, ft)
	}
	r.dirty = false
	r.mu.Unlock()
	data, err := json.Marshal(f)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(r.cfg.File), 0o750); err != nil {
		return err
	}
	tmp := r.cfg.File + ".tmp"
	if err := os.WriteFile(tmp, data, 0o640); err != nil {
		return err
	}
	return os.Rename(tmp, r.cfg.File)
}

// load reads the file: the points of the last Capacity steps, nothing else.
// A file of another version, or of another step, or one that cannot be read
// is not used, and the history starts empty.
func (r *Recorder) load() {
	data, err := os.ReadFile(r.cfg.File)
	if err != nil {
		if !os.IsNotExist(err) {
			r.cfg.Logf("interface history: %v", err)
		}
		return
	}
	var f file
	if err := json.Unmarshal(data, &f); err != nil || f.Version != 1 || f.StepSec != int(r.cfg.Step/time.Second) {
		r.cfg.Logf("interface history: %s is not a history this panel reads; starting empty", r.cfg.File)
		return
	}
	cut := r.cfg.Now().Add(-time.Duration(r.cfg.Capacity) * r.cfg.Step).Unix()
	last := int64(0)
	for _, ft := range f.Ticks {
		if ft.T < cut || ft.T <= last {
			continue // too old, or out of order: a damaged file is not trusted
		}
		t := tick{t: ft.T, rate: map[string][2]float64{}}
		for n, v := range ft.Rate {
			rx, tx := math.NaN(), math.NaN()
			if v[0] != nil {
				rx = *v[0]
			}
			if v[1] != nil {
				tx = *v[1]
			}
			t.rate[n] = [2]float64{rx, tx}
		}
		r.ring = append(r.ring, t)
		last = ft.T
	}
	if over := len(r.ring) - r.cfg.Capacity; over > 0 {
		r.ring = append(r.ring[:0], r.ring[over:]...)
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
