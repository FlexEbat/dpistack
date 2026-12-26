// Package prefs keeps the few settings of a screen that follow a user from
// one browser to another: the theme, the language, whether the system block of
// Overview is open, how much of the origin and owner of an address is shown,
// whether the tooltips are on, whether the guided tour was shown, the one time range and the start screen. They are cosmetic: a file that cannot be read or
// written costs the user a setting, never a sign-in.
package prefs

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"sync"
)

// Allowed names every key and the values it may hold. Anything else is
// refused, so the file cannot become a place to keep arbitrary text.
var Allowed = map[string][]string{
	"metrics_suricata": {"0", "1"},
	"metrics_pipeline": {"0", "1"},
	"metrics_traffic":  {"0", "1"},
	"metrics_alerts":   {"0", "1"},
	"theme":            {"light", "dark", "system"},
	"lang":             {"en", "ru"},
	"system_box":       {"0", "1"},
	// geo is how much of the origin and owner of an address the screens show
	// beside it: nothing, the country, the owner of the network, or both with the city.
	"geo": {"off", "country", "owner", "full"},
	// tips is whether the (?) tooltips of the pages are shown; tour is "done"
	// once the guided tour was shown or skipped (removing it replays the tour).
	"tips": {"0", "1"},
	"tour": {"done"},
	// range is the one time range of the top bar; "screen" lets every screen keep its own.
	"range": {"screen", "1h", "6h", "24h", "7d"},
	// start is the screen that opens when the address names none; a screen the
	// role may not use opens Overview instead (the page decides, not the store).
	"start": {"overview", "alerts", "events", "traffic", "network", "metrics", "history", "rules", "exceptions", "ips", "tests", "components", "logs", "backups", "configs", "settings", "audit", "ai", "security", "account"},
}

// ErrBad is wrapped by every refusal of Set.
var ErrBad = errors.New("bad preference")

// Store holds the preferences of every user. An empty File keeps them in
// memory only.
type Store struct {
	File string

	mu     sync.Mutex
	loaded bool
	data   map[string]map[string]string
}

// load reads the file once; the caller holds the lock. A file that is missing
// or damaged starts an empty store, which the next save writes over.
func (s *Store) load() {
	if s.loaded {
		return
	}
	s.loaded = true
	s.data = map[string]map[string]string{}
	if s.File == "" {
		return
	}
	raw, err := os.ReadFile(s.File)
	if err != nil {
		return
	}
	var f struct {
		Version int                          `json:"version"`
		Users   map[string]map[string]string `json:"users"`
	}
	if json.Unmarshal(raw, &f) != nil || f.Version != 1 {
		return
	}
	for user, m := range f.Users {
		for k, v := range m {
			if valid(k, v) {
				if s.data[user] == nil {
					s.data[user] = map[string]string{}
				}
				s.data[user][k] = v
			}
		}
	}
}

func valid(key, value string) bool {
	vals, ok := Allowed[key]
	if !ok {
		return false
	}
	for _, v := range vals {
		if v == value {
			return true
		}
	}
	return false
}

// Get returns a copy of the preferences of user; never nil.
func (s *Store) Get(user string) map[string]string {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.load()
	out := map[string]string{}
	for k, v := range s.data[user] {
		out[k] = v
	}
	return out
}

// Set changes some preferences of user: a value of "" removes the key.
// Nothing is changed when any pair is refused.
func (s *Store) Set(user string, changes map[string]string) error {
	for k, v := range changes {
		if _, ok := Allowed[k]; !ok {
			return fmt.Errorf("%w: unknown key %q", ErrBad, k)
		}
		if v != "" && !valid(k, v) {
			return fmt.Errorf("%w: %s is %v", ErrBad, k, Allowed[k])
		}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.load()
	next := map[string]string{}
	for k, v := range s.data[user] {
		next[k] = v
	}
	for k, v := range changes {
		if v == "" {
			delete(next, k)
		} else {
			next[k] = v
		}
	}
	prev := s.data[user]
	if len(next) == 0 {
		delete(s.data, user)
	} else {
		s.data[user] = next
	}
	if err := s.save(); err != nil {
		if prev == nil {
			delete(s.data, user)
		} else {
			s.data[user] = prev
		}
		return err
	}
	return nil
}

// Forget drops everything kept for user (the account was deleted).
func (s *Store) Forget(user string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.load()
	if _, ok := s.data[user]; !ok {
		return
	}
	delete(s.data, user)
	_ = s.save()
}

// save writes the file through a temporary file and a rename; the caller
// holds the lock.
func (s *Store) save() error {
	if s.File == "" {
		return nil
	}
	names := make([]string, 0, len(s.data))
	for u := range s.data {
		names = append(names, u)
	}
	sort.Strings(names)
	users := map[string]map[string]string{}
	for _, u := range names {
		users[u] = s.data[u]
	}
	raw, err := json.Marshal(map[string]any{"version": 1, "users": users})
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(s.File), 0o750); err != nil {
		return err
	}
	tmp := s.File + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o640); err != nil {
		return err
	}
	return os.Rename(tmp, s.File)
}
