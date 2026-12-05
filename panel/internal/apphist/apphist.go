// Package apphist keeps the traffic of the host by application over days,
// not just over the newest flows in memory. Suricata writes a flow event when
// a flow ends; this package adds its bytes to a bucket of five minutes under
// the application nDPI named for it, keeps seven days of buckets and saves
// them to a file, so the history survives a restart of the panel.
//
// A flow is counted in the bucket of the time it ended, not spread over its
// life: a download that ran for an hour shows as one step at its end. The
// totals are right; the shape of one long flow is not.
//
// The same flows are also kept per device, in buckets of 15 minutes: a device
// is a local address (private, link local or loopback), as on the Traffic
// screen, and both ends of a flow that are local are counted, each with the
// bytes it sent and received. The device history is bounded (MaxPairs).
package apphist

import (
	"bytes"
	"encoding/json"
	"math"
	"net"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/eve"
)

const (
	Bucket = 5 * time.Minute
	Keep   = 7 * 24 * time.Hour
	// MaxApps bounds the applications stored in one bucket; the rest are
	// added under Other, so a flood of invented names cannot grow the file.
	MaxApps = 64
	Other   = "Other"

	// DeviceBucket is the step of the history per device; it is coarser than
	// Bucket because a device has many more series than an application list.
	DeviceBucket = 15 * time.Minute
	// MaxPairs bounds the (device, application) pairs kept in one device
	// bucket. A new pair beyond it is added under OtherDevices, so a scan of
	// the whole network cannot make the file grow without a limit.
	MaxPairs     = 256
	OtherDevices = "Other devices"
)

// Flow is what the history takes from one flow event.
type Flow struct {
	Time     time.Time
	App      string
	Received uint64 // bytes to the client
	Sent     uint64 // bytes to the server
	Src      string // the address that started the flow; empty when the event has none
	Dst      string
}

// DecodeFlow reads a flow event. The application is the one nDPI named, else
// the application layer protocol Suricata found, else Other. A flow event
// without a time or without bytes gives nothing to count.
func DecodeFlow(ev eve.Event) (Flow, bool) {
	if ev.Type != "flow" || ev.Time.IsZero() {
		return Flow{}, false
	}
	var e struct {
		SrcIP    string `json:"src_ip"`
		DestIP   string `json:"dest_ip"`
		AppProto string `json:"app_proto"`
		Flow     struct {
			ToServer uint64 `json:"bytes_toserver"`
			ToClient uint64 `json:"bytes_toclient"`
		} `json:"flow"`
		NDPI struct {
			App string `json:"app_protocol"`
		} `json:"ndpi"`
	}
	if err := json.Unmarshal(ev.Line, &e); err != nil {
		return Flow{}, false
	}
	if e.Flow.ToServer == 0 && e.Flow.ToClient == 0 {
		return Flow{}, false
	}
	app := e.NDPI.App
	if app == "" || equalFold(app, "unknown") {
		app = e.AppProto
	}
	if app == "" || app == "failed" {
		app = Other
	}
	return Flow{Time: ev.Time, App: app, Received: e.Flow.ToClient, Sent: e.Flow.ToServer, Src: e.SrcIP, Dst: e.DestIP}, true
}

// IsLocal says whether an address is a device: private, link local or
// loopback. The panel does not read HOME_NET, so this is the same rule as
// isLocal in the Traffic screen.
func IsLocal(ip string) bool {
	a := net.ParseIP(ip)
	if a == nil {
		return false
	}
	return a.IsPrivate() || a.IsLoopback() || a.IsLinkLocalUnicast()
}

func equalFold(a, b string) bool { return string(bytes.ToLower([]byte(a))) == b }

type cell struct {
	Rx    uint64 `json:"rx"`
	Tx    uint64 `json:"tx"`
	Flows uint64 `json:"flows"`
}

// Config builds a Recorder.
type Config struct {
	File string           // traffic.json; empty keeps the history in memory only
	Now  func() time.Time // nil means time.Now
	Logf func(string, ...any)
}

// Recorder holds the buckets.
type Recorder struct {
	cfg     Config
	mu      sync.Mutex
	buckets map[int64]map[string]*cell            // bucket start (unix seconds) -> application
	devices map[int64]map[string]map[string]*cell // device bucket start -> address -> application
	lastID  uint64
	dirty   bool
}

// New returns a Recorder holding what the file had of the last seven days.
func New(cfg Config) *Recorder {
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	if cfg.Logf == nil {
		cfg.Logf = func(string, ...any) {}
	}
	r := &Recorder{cfg: cfg, buckets: map[int64]map[string]*cell{}, devices: map[int64]map[string]map[string]*cell{}}
	if cfg.File != "" {
		r.load()
	}
	return r
}

func bucketOf(t time.Time) int64 {
	b := int64(Bucket / time.Second)
	return t.Unix() / b * b
}

func deviceBucketOf(t time.Time) int64 {
	b := int64(DeviceBucket / time.Second)
	return t.Unix() / b * b
}

// Add counts one flow. A flow from the future (a clock that was wrong) or
// older than Keep is not counted.
func (r *Recorder) Add(f Flow) {
	now := r.cfg.Now()
	if f.Time.After(now.Add(Bucket)) || f.Time.Before(now.Add(-Keep)) {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	b := bucketOf(f.Time)
	m := r.buckets[b]
	if m == nil {
		m = map[string]*cell{}
		r.buckets[b] = m
	}
	c := m[f.App]
	if c == nil {
		if len(m) >= MaxApps {
			f.App = Other
			c = m[Other]
		}
		if c == nil {
			c = &cell{}
			m[f.App] = c
		}
	}
	c.Rx += f.Received
	c.Tx += f.Sent
	c.Flows++
	// the source sent what went to the server and received what came back;
	// the other end has the opposite
	if f.Src != "" && IsLocal(f.Src) {
		r.addDevice(f.Time, f.Src, f.App, f.Received, f.Sent)
	}
	if f.Dst != "" && IsLocal(f.Dst) {
		r.addDevice(f.Time, f.Dst, f.App, f.Sent, f.Received)
	}
	r.dirty = true
}

// addDevice counts one end of a flow for a device; r.mu is held.
func (r *Recorder) addDevice(t time.Time, ip, app string, rx, tx uint64) {
	b := deviceBucketOf(t)
	m := r.devices[b]
	if m == nil {
		m = map[string]map[string]*cell{}
		r.devices[b] = m
	}
	pairs := 0
	for _, apps := range m {
		pairs += len(apps)
	}
	apps := m[ip]
	if apps == nil || apps[app] == nil {
		if pairs >= MaxPairs {
			ip, app = OtherDevices, Other
			apps = m[ip]
		}
	}
	if apps == nil {
		apps = map[string]*cell{}
		m[ip] = apps
	}
	c := apps[app]
	if c == nil {
		c = &cell{}
		apps[app] = c
	}
	c.Rx += rx
	c.Tx += tx
	c.Flows++
}

// Ingest counts the flow events newer than the last one it saw and returns
// the id of the newest. After a first start the reader holds only what its
// ring kept, so the very first Ingest counts that much and no more.
func (r *Recorder) Ingest(events []eve.Event) {
	for _, ev := range events {
		if ev.ID <= r.lastID {
			continue
		}
		r.lastID = ev.ID
		if f, ok := DecodeFlow(ev); ok {
			r.Add(f)
		}
	}
}

// LastID is the id of the newest flow event counted; the caller asks the
// reader for the events after it.
func (r *Recorder) LastID() uint64 {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.lastID
}

func (r *Recorder) prune() {
	cut := r.cfg.Now().Add(-Keep).Unix()
	for b := range r.buckets {
		if b < cut {
			delete(r.buckets, b)
			r.dirty = true
		}
	}
	for b := range r.devices {
		if b < cut {
			delete(r.devices, b)
			r.dirty = true
		}
	}
}

// App is one series over the asked span: an application, or a device when the
// history is grouped by device. Bytes (received and sent) in each interval of
// Result.Times, and the total.
type App struct {
	Name  string    `json:"name"`
	Bytes []float64 `json:"bytes"`
	Total float64   `json:"total"`
	Flows uint64    `json:"flows"`
}

// Result is the answer of Query.
type Result struct {
	Range   string  `json:"range"`
	By      string  `json:"by"`               // "app" or "device": what the series in Apps are
	Device  string  `json:"device,omitempty"` // the device the applications belong to, when one was asked for
	StepSec int     `json:"step_sec"`
	Since   int64   `json:"since"` // the oldest bucket held, unix seconds; 0 when there is none
	Times   []int64 `json:"times"`
	Apps    []App   `json:"apps"`
}

// spans maps a range name to its length and the interval of one point.
var spans = map[string][2]time.Duration{
	"1h":  {time.Hour, Bucket},
	"6h":  {6 * time.Hour, Bucket},
	"24h": {24 * time.Hour, Bucket},
	"7d":  {7 * 24 * time.Hour, time.Hour},
}

// Ranges are the names Query accepts.
func Ranges() []string { return []string{"1h", "6h", "24h", "7d"} }

// Query returns the top applications of the span, one series each, and the
// rest added together as Other. An interval with no traffic is 0.
func (r *Recorder) Query(rng string, top int) (Result, bool) {
	return r.QueryBy(rng, top, "app", "")
}

// QueryBy is Query with a choice of what the series are: by "app" (every flow
// once, in steps of 5 minutes) or by "device" (the local addresses, both ends
// of a flow counted, in steps of 15 minutes). With a device address and by
// "app" the series are the applications of that device. The device history is
// coarser, so its points are never finer than DeviceBucket.
func (r *Recorder) QueryBy(rng string, top int, by, device string) (Result, bool) {
	sp, ok := spans[rng]
	if !ok || (by != "app" && by != "device") || (device != "" && by != "app") {
		return Result{}, false
	}
	if top < 1 {
		top = 6
	}
	span, step := sp[0], sp[1]
	perDevice := by == "device" || device != ""
	if perDevice && step < DeviceBucket {
		step = DeviceBucket
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	now := r.cfg.Now()
	stepSec := int64(step / time.Second)
	end := now.Unix() / stepSec * stepSec
	n := int(span / step)
	res := Result{Range: rng, By: by, Device: device, StepSec: int(stepSec), Times: make([]int64, n), Apps: []App{}}
	for i := range res.Times {
		res.Times[i] = end - int64(n-1-i)*stepSec
	}
	start := res.Times[0]
	totals := map[string]*App{}
	add := func(b int64, name string, c *cell) {
		if res.Since == 0 || b < res.Since {
			res.Since = b
		}
		if b < start || b >= end+stepSec {
			return
		}
		i := int((b - start) / stepSec)
		if i < 0 || i >= n {
			return
		}
		a := totals[name]
		if a == nil {
			a = &App{Name: name, Bytes: make([]float64, n)}
			totals[name] = a
		}
		v := float64(c.Rx + c.Tx)
		a.Bytes[i] += v
		a.Total += v
		a.Flows += c.Flows
	}
	if !perDevice {
		for b, m := range r.buckets {
			for name, c := range m {
				add(b, name, c)
			}
		}
	} else {
		for b, m := range r.devices {
			for ip, apps := range m {
				if device != "" && ip != device {
					continue
				}
				for app, c := range apps {
					if by == "device" {
						add(b, ip, c)
					} else {
						add(b, app, c)
					}
				}
			}
		}
	}
	rest := Other
	if by == "device" {
		rest = OtherDevices
	}
	res.Apps = rank(totals, top, rest, n)
	return res, true
}

// rank returns the top series by total and everything else added together
// under the name rest (which is also where a series already named rest goes).
func rank(totals map[string]*App, top int, rest string, n int) []App {
	all := make([]*App, 0, len(totals))
	for _, a := range totals {
		all = append(all, a)
	}
	sort.Slice(all, func(i, j int) bool {
		if all[i].Total != all[j].Total {
			return all[i].Total > all[j].Total
		}
		return all[i].Name < all[j].Name
	})
	out := []App{}
	other := &App{Name: rest, Bytes: make([]float64, n)}
	for i, a := range all {
		if i < top && a.Name != rest {
			out = append(out, *a)
			continue
		}
		for k, v := range a.Bytes {
			other.Bytes[k] += v
		}
		other.Total += a.Total
		other.Flows += a.Flows
	}
	if other.Total > 0 {
		out = append(out, *other)
	}
	return out
}

// The file: version 1 held the applications only; version 2 adds the devices.
// A version 1 file is read as it is (its devices start empty).
type file struct {
	Version int                                   `json:"version"`
	Buckets map[int64]map[string]*cell            `json:"buckets"`
	Devices map[int64]map[string]map[string]*cell `json:"devices,omitempty"`
}

// Save writes the buckets to the file, through a temporary file so a crash
// never leaves half of one. It does nothing without a file or without a
// change since the last save.
func (r *Recorder) Save() error {
	if r.cfg.File == "" {
		return nil
	}
	r.mu.Lock()
	r.prune()
	if !r.dirty {
		r.mu.Unlock()
		return nil
	}
	data, err := json.Marshal(file{Version: 2, Buckets: r.buckets, Devices: r.devices})
	r.dirty = false
	r.mu.Unlock()
	if err != nil {
		return err
	}
	tmp := r.cfg.File + ".tmp"
	if err := os.MkdirAll(filepath.Dir(r.cfg.File), 0o750); err != nil {
		return err
	}
	if err := os.WriteFile(tmp, data, 0o640); err != nil {
		return err
	}
	return os.Rename(tmp, r.cfg.File)
}

func (r *Recorder) load() {
	data, err := os.ReadFile(r.cfg.File)
	if err != nil {
		if !os.IsNotExist(err) {
			r.cfg.Logf("traffic history: %v", err)
		}
		return
	}
	var f file
	if err := json.Unmarshal(data, &f); err != nil || (f.Version != 1 && f.Version != 2) {
		r.cfg.Logf("traffic history: %s is not a history this version reads; starting empty", r.cfg.File)
		return
	}
	cut := r.cfg.Now().Add(-Keep).Unix()
	for b, m := range f.Buckets {
		if b < cut || m == nil {
			continue
		}
		clean := map[string]*cell{}
		for name, c := range m {
			if c != nil && name != "" && !math.IsNaN(float64(c.Rx)) {
				clean[name] = c
			}
		}
		if len(clean) > 0 {
			r.buckets[b] = clean
		}
	}
	for b, m := range f.Devices {
		if b < cut || m == nil {
			continue
		}
		clean := map[string]map[string]*cell{}
		for ip, apps := range m {
			if ip == "" {
				continue
			}
			okApps := map[string]*cell{}
			for app, c := range apps {
				if c != nil && app != "" {
					okApps[app] = c
				}
			}
			if len(okApps) > 0 {
				clean[ip] = okApps
			}
		}
		if len(clean) > 0 {
			r.devices[b] = clean
		}
	}
}
