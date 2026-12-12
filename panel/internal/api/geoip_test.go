package api

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/FlexEbat/dpistack/panel/internal/geoip"
	"github.com/FlexEbat/dpistack/panel/internal/geoip/geoiptest"
)

// geoipDir makes a directory the way `dpistack geoip update` leaves it.
func geoipDir(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	set := filepath.Join(dir, "db-1")
	geoiptest.Write(t, filepath.Join(set, "city.mmdb"), "GeoLite2-City", []geoiptest.Entry{{
		Prefix: "203.0.113.0/24",
		Value: map[string]any{
			"country": map[string]any{"iso_code": "DE", "names": map[string]any{"en": "Germany"}},
			"city":    map[string]any{"names": map[string]any{"en": "Berlin"}},
		},
	}})
	geoiptest.Write(t, filepath.Join(set, "asn.mmdb"), "GeoLite2-ASN", []geoiptest.Entry{{
		Prefix: "203.0.113.0/24",
		Value:  map[string]any{"autonomous_system_number": uint32(64500), "autonomous_system_organization": "Example Net GmbH"},
	}})
	if err := os.Symlink("db-1", filepath.Join(dir, "current")); err != nil {
		t.Fatal(err)
	}
	doc := `{"version":2,"updated_epoch":1767225600,"sources":{"country":"dbip","city":"dbip","asn":"open"},"last_error":"","files":{}}`
	if err := os.WriteFile(filepath.Join(dir, "geoip.json"), []byte(doc), 0o644); err != nil {
		t.Fatal(err)
	}
	return dir
}

type geoipAnswer struct {
	Enabled      bool                  `json:"enabled"`
	Databases    map[string]bool       `json:"databases"`
	Updated      int64                 `json:"updated_epoch"`
	Sources      map[string]string     `json:"sources"`
	Attributions []geoip.Attribution   `json:"attributions"`
	Results      map[string]geoip.Info `json:"results"`
	LastError    string                `json:"last_error"`
	DefaultMode  string                `json:"default_mode"`
}

func geoipGet(t *testing.T, e *env, user, query string) (int, geoipAnswer) {
	t.Helper()
	w := e.as(user, "GET", "/api/geoip"+query, "")
	var a geoipAnswer
	_ = json.Unmarshal(w.Body.Bytes(), &a)
	return w.Code, a
}

func TestGeoIPLookupGivesOriginOwnerAndStatus(t *testing.T) {
	dir := geoipDir(t)
	e := securityEnvWith(t, usersJSON(false), func(c *Config) { c.GeoIPDir = dir })
	code, a := geoipGet(t, e, "vi", "?ip=203.0.113.9,10.1.2.3,192.0.2.7") // a viewer may ask
	if code != 200 || !a.Enabled {
		t.Fatalf("%d %+v", code, a)
	}
	if !a.Databases["city"] || !a.Databases["asn"] || a.Databases["country"] {
		t.Errorf("databases: %v", a.Databases)
	}
	if a.Updated != 1767225600 || a.Sources["asn"] != "open" {
		t.Errorf("status: %+v", a)
	}
	if len(a.Attributions) != 1 || !strings.Contains(a.Attributions[0].Text, "DB-IP") {
		t.Errorf("attributions: %+v", a.Attributions)
	}
	de := a.Results["203.0.113.9"]
	if de.Country != "DE" || de.City != "Berlin" || de.ASN != 64500 || de.Org != "Example Net GmbH" {
		t.Errorf("origin and owner: %+v", de)
	}
	if lan := a.Results["10.1.2.3"]; !lan.Private || lan.Country != "" {
		t.Errorf("private: %+v", lan)
	}
	if un := a.Results["192.0.2.7"]; un.Known() || un.IP != "192.0.2.7" {
		t.Errorf("unlisted: %+v", un)
	}
}

func TestGeoIPStatusWithoutAddressesAndWhenSwitchedOff(t *testing.T) {
	dir := geoipDir(t)
	e := securityEnvWith(t, usersJSON(false), func(c *Config) { c.GeoIPDir = dir })
	if code, a := geoipGet(t, e, "an", ""); code != 200 || !a.Enabled || len(a.Results) != 0 {
		t.Errorf("status only: %d %+v", code, a)
	}
	off := securityEnv(t) // no GeoIPDir: the lookup is off
	if code, a := geoipGet(t, off, "an", "?ip=203.0.113.9"); code != 200 || a.Enabled || len(a.Results) != 0 {
		t.Errorf("off: %d %+v", code, a)
	}
}

func TestGeoIPRefusesBadInput(t *testing.T) {
	dir := geoipDir(t)
	e := securityEnvWith(t, usersJSON(false), func(c *Config) { c.GeoIPDir = dir })
	var many []string
	for i := 0; i <= maxGeoIPs; i++ {
		many = append(many, fmt.Sprintf("8.8.%d.%d", i/250, i%250))
	}
	for name, q := range map[string]string{
		"not an address": "?ip=hello",
		"a name":         "?ip=example.org",
		"one bad one":    "?ip=8.8.8.8,999.1.1.1",
		"a range":        "?ip=8.8.8.0/24",
		"too many":       "?ip=" + strings.Join(many, ","),
	} {
		if code, _ := geoipGet(t, e, "an", q); code != 400 {
			t.Errorf("%s: %d, want 400", name, code)
		}
	}
	if w := e.do(req{method: "GET", path: "/api/geoip?ip=8.8.8.8"}); w.Code != 401 {
		t.Errorf("without a session: %d", w.Code)
	}
}

func TestGeoIPDefaultModeIsGEOIPSHOWOrFull(t *testing.T) {
	dir := geoipDir(t)
	for flag, want := range map[string]string{"": "full", "owner": "owner", "country": "country", "off": "off", "everything": "full"} {
		e := securityEnvWith(t, usersJSON(false), func(c *Config) { c.GeoIPDir = dir; c.GeoIPShow = flag })
		if _, a := geoipGet(t, e, "an", ""); a.DefaultMode != want {
			t.Errorf("flag %q: default_mode %q, want %q", flag, a.DefaultMode, want)
		}
	}
}

func TestGeoIPUpdateRunsTheVerbForWhoMayControlComponents(t *testing.T) {
	dir := geoipDir(t)
	e := securityEnvWith(t, usersJSON(false), func(c *Config) { c.GeoIPDir = dir })
	if w := e.as("vi", "POST", "/api/geoip/update", ""); !isForbidden(w) {
		t.Fatalf("a viewer: %d %s", w.Code, w.Body)
	}
	if strings.Contains(e.calls(), "geoip update") {
		t.Fatalf("a refused call reached ctl: %q", e.calls())
	}
	w := e.as("admin", "POST", "/api/geoip/update", "")
	if w.Code != 200 || jsonOf(t, w)["ok"] != true {
		t.Fatalf("admin: %d %s", w.Code, w.Body)
	}
	if got := e.calls(); !strings.Contains(got, "geoip update") {
		t.Errorf("ctl was not asked to update: %q", got)
	}
}

func TestGeoIPUpdateWhenSwitchedOffIsNotFound(t *testing.T) {
	e := securityEnv(t) // no GeoIPDir: the lookup is off
	if w := e.as("admin", "POST", "/api/geoip/update", ""); w.Code != 404 {
		t.Errorf("off: %d %s", w.Code, w.Body)
	}
	if strings.Contains(e.calls(), "geoip") {
		t.Errorf("ctl was asked while the lookup is off: %q", e.calls())
	}
}
