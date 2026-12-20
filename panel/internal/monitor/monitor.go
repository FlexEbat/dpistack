package monitor

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"os"
	"path/filepath"
	"sync"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/ctl"
)

type Entry struct {
	Target
	Samples []Sample
	Device  *Device
	Failing bool
	busy    bool
}
type Control interface {
	Credentials(context.Context, string, string, ctl.Credentials) (ctl.Credentials, error)
	Transition(context.Context, string, string, bool) error
}
type Manager struct {
	mu      sync.Mutex
	file    string
	ctl     Control
	entries map[string]*Entry
}

func key(device bool, name string) string {
	if device {
		return "device:" + name
	}
	return "monitor:" + name
}
func New(prefs string, ctl Control) (*Manager, error) {
	m := &Manager{ctl: ctl, entries: map[string]*Entry{}}
	if prefs == "" {
		return m, nil
	}
	m.file = filepath.Join(filepath.Dir(prefs), "monitors.json")
	b, err := os.ReadFile(m.file)
	if os.IsNotExist(err) {
		return m, nil
	}
	if err != nil {
		return nil, err
	}
	if err = json.Unmarshal(b, &m.entries); err != nil || m.entries == nil || len(m.entries) > 64 {
		return nil, errors.New("invalid monitor settings")
	}
	for k, e := range m.entries {
		if e == nil || k != key(e.Kind == "snmp", e.Name) || e.Every < 30 || e.Every > 3600 || e.Threshold < 1 || e.Threshold > 20 || len(e.Samples) > 2880 {
			return nil, errors.New("invalid monitor")
		}
	}
	return m, nil
}
func (m *Manager) save() error {
	if m.file == "" {
		return nil
	}
	b, err := json.Marshal(m.entries)
	if err != nil {
		return err
	}
	f, err := os.CreateTemp(filepath.Dir(m.file), ".monitor-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	_, err = f.Write(b)
	closed := f.Close()
	if err != nil {
		return err
	}
	if closed != nil {
		return closed
	}
	return os.Rename(f.Name(), m.file)
}
func (m *Manager) List(device bool) []Entry {
	m.mu.Lock()
	defer m.mu.Unlock()
	list := []Entry{}
	for _, e := range m.entries {
		if (e.Kind == "snmp") == device {
			row := *e
			row.Samples = recent(e.Samples, time.Now().Unix())
			list = append(list, row)
		}
	}
	return list
}
func recent(samples []Sample, now int64) []Sample {
	for len(samples) > 0 && samples[0].At <= now-86400 {
		samples = samples[1:]
	}
	return samples
}

var Invalid = errors.New("invalid network target")

func (m *Manager) Change(ctx context.Context, device, remove bool, t Target, c ctl.Credentials) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := key(device, t.Name)
	old := m.entries[k]
	if !identifier.MatchString(t.Name) || remove && old == nil || old == nil && len(m.entries) >= 64 {
		return Invalid
	}
	if !remove {
		if t.Every == 0 {
			t.Every = 60
		}
		if t.Threshold == 0 {
			t.Threshold = 3
		}
		if c.Bound != "" || !t.Valid(device, c) {
			return Invalid
		}
	}
	if old != nil && old.busy {
		return errors.New("probe in progress")
	}
	// Write the non-secret target first. A full disk must not replace the
	// previous credentials or clear an existing alert. The scheduler cannot
	// see a partial change while the lock is held. A credential is also bound
	// to its destination in case of a crash between the two files.
	if remove {
		delete(m.entries, k)
	} else {
		m.entries[k] = &Entry{Target: t}
	}
	restore := func() {
		if old == nil {
			delete(m.entries, k)
		} else {
			m.entries[k] = old
		}
	}
	if err := m.save(); err != nil {
		restore()
		return err
	}
	rollback := func(err error) error {
		restore()
		return errors.Join(err, m.save())
	}
	if old != nil && old.Failing {
		if err := m.ctl.Transition(ctx, old.Name, old.Kind, false); err != nil {
			return rollback(err)
		}
	}
	if device {
		op := "set"
		if remove {
			op = "delete"
		}
		c.Bound = t.Target
		if _, err := m.ctl.Credentials(ctx, op, t.Name, c); err != nil {
			if old != nil && old.Failing {
				// Retry the failure transition on the next failed sample.
				old.Failing = false
			}
			return rollback(err)
		}
	}
	return nil
}

func (m *Manager) Run(ctx context.Context) {
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()
	var wg sync.WaitGroup
	defer wg.Wait()
	slots := make(chan struct{}, 16)
	for {
		m.mu.Lock()
		for _, e := range m.entries {
			if e.busy || len(e.Samples) > 0 && time.Now().Unix()-e.Samples[len(e.Samples)-1].At < int64(e.Every) {
				continue
			}
			select {
			case slots <- struct{}{}:
				e.busy = true
				wg.Go(func() { defer func() { <-slots }(); m.check(ctx, e) })
			default:
			}
		}
		m.mu.Unlock()
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}
func (m *Manager) check(ctx context.Context, e *Entry) {
	c := ctl.Credentials{}
	device := e.Kind == "snmp"
	var err error
	if device {
		c, err = m.ctl.Credentials(ctx, "get", e.Name, c)
	}
	sample := Sample{At: time.Now().Unix()}
	var d *Device
	if err == nil && (!device || c.Bound == e.Target.Target) && e.Target.Valid(device, c) {
		sample, d = probe(ctx, e.Target, c, e.Device)
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	defer func() { e.busy = false }()
	if ctx.Err() != nil {
		return
	}
	e.record(sample, d)
	failed := e.failed()
	if failed != e.Failing && m.ctl.Transition(ctx, e.Name, e.Kind, failed) == nil {
		e.Failing = failed
	}
	if m.save() != nil {
		log.Print("cannot save network results")
	}
}
func (e *Entry) record(s Sample, d *Device) {
	e.Samples = append(recent(e.Samples, s.At), s)
	if len(e.Samples) > 2880 {
		e.Samples = e.Samples[len(e.Samples)-2880:]
	}
	if d != nil {
		e.Device = d
	}
}
func (e *Entry) failed() bool {
	if len(e.Samples) < e.Threshold {
		return false
	}
	for _, s := range e.Samples[len(e.Samples)-e.Threshold:] {
		if s.OK {
			return false
		}
	}
	return true
}
