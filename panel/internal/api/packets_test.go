package api

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/audit"
	"github.com/FlexEbat/dpistack/panel/internal/ctl"
	"github.com/FlexEbat/dpistack/panel/internal/flowstore"
)

func TestPacketDownload(t *testing.T) {
	const ref = `{"flow_id":"18446744073709551615","time":"2026-10-15T10:00:00Z"}`
	path := writeEve(t, `{"timestamp":"2026-10-15T10:00:00Z","event_type":"flow","flow_id":18446744073709551615,"proto":"TCP","src_ip":"10.0.0.1","dest_ip":"10.0.0.2","src_port":1234,"dest_port":443,"flow":{"start":"2026-10-15T09:59:59.000001+0000","end":"2026-10-15T10:00:00Z"}}`+"\n")
	store, err := flowstore.New(flowstore.Config{Dir: filepath.Join(t.TempDir(), "history"), Source: path, MaxAge: 72 * time.Hour, MaxBytes: 1e7, Now: func() time.Time { return time.Date(2026, 10, 15, 12, 0, 0, 0, time.UTC) }})
	if err != nil {
		t.Fatal(err)
	}
	if err = store.Poll(t.Context()); err != nil {
		t.Fatal(err)
	}
	e := setup(t, func(c *Config, dir string) {
		c.Store = store
		c.UsersFile = filepath.Join(dir, "users.json")
		c.Ctl = &ctl.Runner{Path: filepath.Join(dir, "ctl")}
		c.Audit = &audit.Log{Path: filepath.Join(dir, "audit.jsonl")}
		for file, contents := range map[string]string{c.UsersFile: usersJSON(false), c.Ctl.Path: `#!/bin/sh
case "$*" in
"pcap status --json") echo '{"mode":"all","files":2}' ;;
"pcap export") grep -q '"sport":1234,"dport":443' || exit 5
printf '\324\303\262\241%040d' 0 ;;
*) exit 1 ;;
esac
`} {
			if err := os.WriteFile(file, []byte(contents), 0700); err != nil {
				t.Fatal(err)
			}
		}
	})
	if w := e.as("vi", "GET", "/api/pcap", ""); w.Code != 200 {
		t.Fatal(w.Code, w.Body)
	}
	for _, tc := range []struct {
		user, body string
		code       int
	}{
		{"vi", ref, 403}, {"an", ref, 403}, {"admin", strings.Replace(ref, "}", `,"path":"/tmp/test"}`, 1), 400}, {"admin", strings.Replace(ref, "10:00:00", "10:00:01", 1), 404}, {"op", ref, 200},
	} {
		w := e.as(tc.user, "POST", "/api/pcap", tc.body)
		if w.Code != tc.code {
			t.Fatalf("%s: %d %s", tc.user, w.Code, w.Body)
		}
		if w.Code == 200 && (w.Header().Get("Cache-Control") != "no-store" || w.Body.Len() != 44) {
			t.Fatal(w.Header(), w.Body.Len())
		}
	}
	count := 0
	for _, line := range e.auditLines() {
		if line.Action == "POST /api/pcap" && line.Result == audit.ResultOK && line.User == "op" && strings.Contains(line.Detail, "18446744073709551615") {
			count++
		}
	}
	if count != 1 {
		t.Fatal(e.auditRaw())
	}
}

func TestPacketDirections(t *testing.T) {
	a := packetEvent{Type: "netflow", Src: "::1", Dst: "::2", Sport: 53, Dport: 1234, Proto: "udp", Netflow: packetTimes{"2026-10-15T10:00:01Z", "2026-10-15T10:00:02Z"}}
	b := a
	b.Src, b.Dst, b.Sport, b.Dport = a.Dst, a.Src, a.Dport, a.Sport
	b.Netflow.Start = "2026-10-15T10:00:00Z"
	if f, ok := packetMatch([]packetEvent{a, b}); !ok || f.End-f.Start != 2e9 {
		t.Fatal(f, ok)
	}
	b.Sport++
	if _, ok := packetMatch([]packetEvent{a, b}); ok {
		t.Fatal("mixed endpoints")
	}
	a.Netflow.Start = ""
	if _, ok := packetMatch([]packetEvent{a}); ok {
		t.Fatal("missing bound")
	}
}
