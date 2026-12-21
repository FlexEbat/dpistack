// Package flowstore indexes EVE events in private UTC day files. The live
// reader has a bounded tail, so history follows its own durable offsets.
package flowstore

import (
	"context"
	"database/sql"
	"errors"

	"log"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/geoip"
	_ "github.com/ncruces/go-sqlite3/driver"
)

const dayFormat = "2006-01-02"

type Config struct {
	Sink        BehaviourSink
	Dir, Source string
	MaxAge      time.Duration
	MaxBytes    int64
	Geo         *geoip.Reader
	Mark        func(context.Context, []byte) ([]string, error)
	Now         func() time.Time
}
type Store struct {
	behaviour atomic.Pointer[BehaviourState]
	Config
	writer  sync.Mutex
	files   sync.RWMutex
	offsets map[string]position
}

var quantity = regexp.MustCompile("^([1-9][0-9]*)([a-zA-Z]+)$")

func ParseLimits(age, size string) (time.Duration, int64, error) {
	parse := func(s string, units map[string]int64) int64 {
		m := quantity.FindStringSubmatch(s)
		if m == nil {
			return 0
		}
		n, err := strconv.ParseInt(m[1], 10, 64)
		k := units[m[2]]
		if err != nil || k == 0 || n > 9223372036854775807/k {
			return 0
		}
		return n * k
	}
	d := parse(age, map[string]int64{"h": int64(time.Hour), "d": 24 * int64(time.Hour), "w": 168 * int64(time.Hour)})
	b := parse(size, map[string]int64{"MB": 1e6, "GB": 1e9, "TB": 1e12, "MiB": 1 << 20, "GiB": 1 << 30, "TiB": 1 << 40})
	if d == 0 || b == 0 {
		return 0, 0, errors.New("invalid flow store limits")
	}
	return time.Duration(d), b, nil
}

func New(c Config) (*Store, error) {
	if c.Now == nil {
		c.Now = time.Now
	}
	if c.MaxAge <= 0 || c.MaxBytes <= 0 {
		return nil, errors.New("positive flow store limits required")
	}
	dir, err := filepath.Abs(c.Dir)
	if err != nil {
		return nil, err
	}
	c.Dir = dir
	if err := os.MkdirAll(c.Dir, 0700); err != nil {
		return nil, err
	}
	st, err := os.Lstat(c.Dir)
	if err != nil || !st.IsDir() || st.Mode().Perm()&0077 != 0 {
		return nil, errors.New("flow store directory must be private")
	}
	s := &Store{Config: c}
	s.restore()
	return s, nil
}

func (s *Store) Run(ctx context.Context) {
	var ticks chan struct{}
	if s.Sink != nil && s.Source != "" {
		ticks = make(chan struct{}, 1)
		done := make(chan struct{})
		go func() { defer close(done); s.runBehaviour(ctx, ticks) }()
		defer func() { <-done }()
	}
	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for {
		if err := s.Poll(ctx); err != nil && ctx.Err() == nil {
			s.behaviour.Store(nil)
			log.Printf("flow store: %v", err)
		} else if err == nil {
			select {
			case ticks <- struct{}{}:
			default:
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

func (s *Store) days() ([]string, error) {
	entries, err := os.ReadDir(s.Dir)
	var days []string
	for _, e := range entries {
		day, ok := strings.CutSuffix(e.Name(), ".sqlite")
		if _, bad := time.Parse(dayFormat, day); ok && bad == nil && e.Type().IsRegular() {
			days = append(days, day)
		}
	}
	return days, err
}

func (s *Store) path(day string) string { return filepath.Join(s.Dir, day+".sqlite") }
func (s *Store) open(day string, write bool) (*sql.DB, error) {
	path := s.path(day)
	mode := "ro"
	if write {
		mode = "rw"
		f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR|syscall.O_NOFOLLOW, 0600)
		if err != nil {
			return nil, err
		}
		f.Close()
	}
	u := url.URL{Scheme: "file", Path: path, RawQuery: "mode=" + mode + "&_pragma=busy_timeout(3000)"}
	db, err := sql.Open("sqlite3", u.String())
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	return db, nil
}

type Day struct {
	Date  string `json:"date"`
	Rows  int64  `json:"rows"`
	Bytes int64  `json:"bytes"`
}
type Info struct {
	Days     []Day    `json:"days"`
	MaxBytes int64    `json:"max_bytes"`
	MaxHours int64    `json:"max_hours"`
	Free     int64    `json:"free_bytes"`
	Bytes    int64    `json:"bytes"`
	Rows     int64    `json:"rows"`
	First    string   `json:"first,omitempty"`
	Last     string   `json:"last,omitempty"`
	DaysLeft *float64 `json:"days_left"`
}

func (s *Store) Info(ctx context.Context) (Info, error) {
	s.files.RLock()
	defer s.files.RUnlock()
	out := Info{MaxBytes: s.MaxBytes, MaxHours: int64(s.MaxAge / time.Hour), Days: []Day{}}
	var st syscall.Statfs_t
	if syscall.Statfs(s.Dir, &st) == nil {
		out.Free = int64(st.Bavail) * int64(st.Bsize)
	}
	days, err := s.days()
	if err != nil {
		return out, err
	}
	for _, day := range days {
		f, err := os.Stat(s.path(day))
		if err != nil {
			return out, err
		}
		db, err := s.open(day, false)
		if err != nil {
			return out, err
		}
		d := Day{Date: day, Bytes: f.Size()}
		var first, last int64
		err = db.QueryRowContext(ctx, "SELECT (SELECT count(*) FROM events),coalesce((SELECT min(ts) FROM events),0),coalesce((SELECT max(ts) FROM events),0)").Scan(&d.Rows, &first, &last)
		db.Close()
		if err != nil {
			return out, err
		}
		if d.Rows > 0 {
			if out.First == "" {
				out.First = stamp(first)
			}
			out.Last = stamp(last)
		}
		out.Rows += d.Rows
		out.Bytes += d.Bytes
		out.Days = append(out.Days, d)
	}
	if out.Bytes > 0 {
		remaining := max(0, min(s.MaxBytes-out.Bytes, out.Free))
		left := float64(remaining) * float64(len(out.Days)) / float64(out.Bytes)
		out.DaysLeft = &left
	}
	return out, nil
}
func stamp(ns int64) string { return time.Unix(0, ns).UTC().Format(time.RFC3339Nano) }

// Whole days expire by unlink. For the boundary day (including limits
// shorter than a day) also reclaim pages from the expired prefix.
func (s *Store) prune(ctx context.Context) error {
	days, err := s.days()
	if err != nil {
		return err
	}
	cutoff := s.Now().UTC().Add(-s.MaxAge)
	left := s.MaxBytes
	for i := len(days) - 1; i >= 0; i-- {
		day := days[i]
		p := s.path(day)
		f, err := os.Stat(p)
		if err != nil {
			return err
		}
		if day < cutoff.Format(dayFormat) || f.Size() > left && i < len(days)-1 {
			left = 0
			if err := os.Remove(p); err != nil {
				return err
			}
			continue
		}
		if day == cutoff.Format(dayFormat) || f.Size() > left {
			if err := s.trim(ctx, day, cutoff.UnixNano(), left); err != nil {
				return err
			}
			f, err = os.Stat(p)
			if errors.Is(err, os.ErrNotExist) {
				continue
			}
			if err != nil {
				return err
			}
		}
		left -= f.Size()
	}
	return nil
}

func (s *Store) trim(ctx context.Context, day string, cutoff, budget int64) error {
	db, err := s.open(day, true)
	if err != nil {
		return err
	}
	defer db.Close()
	_, err = db.ExecContext(ctx, "DELETE FROM events WHERE ts<?", cutoff)
	if err != nil {
		return err
	}
	for {
		f, err := os.Stat(s.path(day))
		if err != nil {
			return err
		}
		var anyRows bool
		if err = db.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM events)").Scan(&anyRows); err != nil {
			return err
		}
		if !anyRows {
			if err = db.Close(); err != nil {
				return err
			}
			return os.Remove(s.path(day))
		}
		if f.Size() <= budget {
			return nil
		}
		var count int64
		if err = db.QueryRowContext(ctx, "SELECT count(*) FROM events").Scan(&count); err != nil {
			return err
		}
		remove := max(1, int64(float64(count)*(1-float64(budget)/float64(f.Size()))))
		if _, err = db.ExecContext(ctx, "DELETE FROM events WHERE id IN (SELECT id FROM events ORDER BY ts,id LIMIT ?)", remove); err != nil {
			return err
		}
	}
}
