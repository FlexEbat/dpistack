package prefs

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestSetGetAndRemove(t *testing.T) {
	s := &Store{}
	if got := s.Get("an"); len(got) != 0 {
		t.Fatalf("new user has %v", got)
	}
	if err := s.Set("an", map[string]string{"theme": "dark", "lang": "ru"}); err != nil {
		t.Fatal(err)
	}
	if err := s.Set("an", map[string]string{"theme": ""}); err != nil {
		t.Fatal(err)
	}
	got := s.Get("an")
	if len(got) != 1 || got["lang"] != "ru" {
		t.Fatalf("got %v, want only lang=ru", got)
	}
	got["lang"] = "en" // a copy: changing it changes nothing
	if s.Get("an")["lang"] != "ru" {
		t.Fatal("Get returns the inner map")
	}
	if s.Get("vi")["lang"] != "" {
		t.Fatal("a preference of an reached vi")
	}
}

func TestSetRefusesBadPairsAndChangesNothing(t *testing.T) {
	s := &Store{}
	s.Set("an", map[string]string{"theme": "dark"})
	for name, c := range map[string]map[string]string{
		"unknown key":       {"colour": "red"},
		"bad value":         {"theme": "purple"},
		"one bad pair":      {"lang": "ru", "theme": "x"},
		"long value":        {"lang": string(make([]byte, 5000))},
		"system_box 2":      {"system_box": "2"},
		"geo is a word":     {"geo": "everything"},
		"tips is 0 or 1":    {"tips": "yes"},
		"start is a screen": {"start": "dashboard"},
		"range is a list":   {"range": "30d"},
		"tour is done":      {"tour": "seen"},
	} {
		err := s.Set("an", c)
		if !errors.Is(err, ErrBad) {
			t.Errorf("%s: err=%v, want ErrBad", name, err)
		}
	}
	if got := s.Get("an"); len(got) != 1 || got["theme"] != "dark" {
		t.Errorf("a refused Set changed %v", got)
	}
}

func TestSurvivesARestartAndDropsWhatItDoesNotKnow(t *testing.T) {
	f := filepath.Join(t.TempDir(), "prefs", "prefs.json")
	a := &Store{File: f}
	if err := a.Set("an", map[string]string{"theme": "light", "system_box": "1"}); err != nil {
		t.Fatal(err)
	}
	if fi, err := os.Stat(f); err != nil || fi.Mode().Perm() != 0o640 {
		t.Fatalf("file: %v %v", fi, err)
	}
	if _, err := os.Stat(f + ".tmp"); err == nil {
		t.Error("temporary file left behind")
	}
	b := &Store{File: f}
	if got := b.Get("an"); got["theme"] != "light" || got["system_box"] != "1" {
		t.Errorf("after restart: %v", got)
	}
	os.WriteFile(f, []byte(`{"version":1,"users":{"an":{"theme":"dark","colour":"red","lang":"xx"}}}`), 0o640)
	c := &Store{File: f}
	if got := c.Get("an"); len(got) != 1 || got["theme"] != "dark" {
		t.Errorf("unknown keys and values must be dropped on load: %v", got)
	}
}

func TestDamagedFileStartsEmptyAndIsWrittenOver(t *testing.T) {
	f := filepath.Join(t.TempDir(), "prefs.json")
	os.WriteFile(f, []byte("{not json"), 0o640)
	s := &Store{File: f}
	if got := s.Get("an"); len(got) != 0 {
		t.Fatalf("damaged file gave %v", got)
	}
	if err := s.Set("an", map[string]string{"lang": "en"}); err != nil {
		t.Fatal(err)
	}
	if got := (&Store{File: f}).Get("an"); got["lang"] != "en" {
		t.Errorf("not written over: %v", got)
	}
}

func TestSetKeepsMemoryUnchangedWhenTheFileCannotBeWritten(t *testing.T) {
	dir := t.TempDir()
	blocker := filepath.Join(dir, "blocker")
	os.WriteFile(blocker, []byte("x"), 0o640)
	s := &Store{File: filepath.Join(blocker, "prefs.json")} // a directory cannot be made under a file
	if err := s.Set("an", map[string]string{"theme": "dark"}); err == nil {
		t.Fatal("want an error")
	}
	if got := s.Get("an"); len(got) != 0 {
		t.Errorf("a failed save left %v in memory", got)
	}
}

func TestForget(t *testing.T) {
	f := filepath.Join(t.TempDir(), "prefs.json")
	s := &Store{File: f}
	s.Set("an", map[string]string{"lang": "ru"})
	s.Set("vi", map[string]string{"lang": "en"})
	s.Forget("an")
	r := &Store{File: f}
	if len(r.Get("an")) != 0 || r.Get("vi")["lang"] != "en" {
		t.Errorf("after Forget: an=%v vi=%v", r.Get("an"), r.Get("vi"))
	}
}

func TestTipsAndTourFollowTheUserAndTheTourCanBeReplayed(t *testing.T) {
	s := &Store{}
	if err := s.Set("an", map[string]string{"tips": "0", "tour": "done"}); err != nil {
		t.Fatal(err)
	}
	if got := s.Get("an"); got["tips"] != "0" || got["tour"] != "done" {
		t.Fatalf("prefs = %v", got)
	}
	if err := s.Set("an", map[string]string{"tour": ""}); err != nil {
		t.Fatal(err)
	}
	if got := s.Get("an"); got["tour"] != "" || got["tips"] != "0" {
		t.Errorf("removing the tour left %v", got)
	}
}

func TestRangeIsOneOfTheListedValues(t *testing.T) {
	s := &Store{}
	for _, v := range []string{"screen", "1h", "6h", "24h", "7d"} {
		if err := s.Set("an", map[string]string{"range": v}); err != nil {
			t.Errorf("%s refused: %v", v, err)
		}
	}
	if got := s.Get("an")["range"]; got != "7d" {
		t.Errorf("range = %q, want 7d", got)
	}
}

func TestStartIsOneOfTheScreens(t *testing.T) {
	s := &Store{}
	for _, v := range []string{"overview", "alerts", "events", "account"} {
		if err := s.Set("an", map[string]string{"start": v}); err != nil {
			t.Errorf("%s refused: %v", v, err)
		}
	}
	if got := s.Get("an")["start"]; got != "account" {
		t.Errorf("start = %q, want account", got)
	}
}

func TestMetricFoldsBelongToOneAccount(t *testing.T) {
	f := filepath.Join(t.TempDir(), "prefs.json")
	s := &Store{File: f}
	for _, group := range []string{"suricata", "pipeline", "traffic", "alerts"} {
		key := "metrics_" + group
		if err := s.Set("alice", map[string]string{key: "0"}); err != nil {
			t.Fatal(err)
		}
		restored := &Store{File: f}
		if restored.Get("alice")[key] != "0" || restored.Get("bob")[key] != "" {
			t.Fatal("wrong account", group)
		}
	}
	if s.Set("alice", map[string]string{"metrics_host": "0"}) == nil {
		t.Fatal("host cannot be closed")
	}
}
