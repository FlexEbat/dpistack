package geoip

import (
	"net/netip"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/geoip/geoiptest"
)

func names(en string) map[string]any { return map[string]any{"en": en} }

// set writes a full set of databases into <dir>/<name> and returns its path.
func set(t *testing.T, dir, name, org string, asn uint32) string {
	t.Helper()
	d := filepath.Join(dir, name)
	geoiptest.Write(t, filepath.Join(d, "country.mmdb"), "GeoLite2-Country", []geoiptest.Entry{
		{Prefix: "203.0.113.0/24", Value: map[string]any{"country": map[string]any{"iso_code": "DE", "names": names("Germany")}}},
		{Prefix: "198.51.100.0/24", Value: map[string]any{"country": map[string]any{"iso_code": "NL"}}},
	})
	geoiptest.Write(t, filepath.Join(d, "city.mmdb"), "GeoLite2-City", []geoiptest.Entry{
		{Prefix: "203.0.113.0/24", Value: map[string]any{
			"country":      map[string]any{"iso_code": "DE", "names": names("Germany")},
			"city":         map[string]any{"names": names("Berlin")},
			"subdivisions": []any{map[string]any{"names": names("Land Berlin")}},
		}},
		{Prefix: "2001:db8::/32", Value: map[string]any{"country": map[string]any{"iso_code": "FR", "names": names("France")}}},
	})
	geoiptest.Write(t, filepath.Join(d, "asn.mmdb"), "GeoLite2-ASN", []geoiptest.Entry{
		{Prefix: "203.0.113.0/24", Value: map[string]any{"autonomous_system_number": asn, "autonomous_system_organization": org}},
	})
	return d
}

func current(t *testing.T, dir, target string) {
	t.Helper()
	tmp := filepath.Join(dir, ".current.new")
	_ = os.Remove(tmp)
	if err := os.Symlink(target, tmp); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(tmp, filepath.Join(dir, "current")); err != nil {
		t.Fatal(err)
	}
}

func TestLookupGivesOriginAndOwner(t *testing.T) {
	dir := t.TempDir()
	set(t, dir, "db-1", "Example Net GmbH", 64500)
	current(t, dir, "db-1")
	r := &Reader{Dir: dir}
	defer r.Close()

	got := r.Lookup(netip.MustParseAddr("203.0.113.9"))
	want := Info{IP: "203.0.113.9", Country: "DE", CountryName: "Germany", Region: "Land Berlin", City: "Berlin", ASN: 64500, Org: "Example Net GmbH"}
	if got != want {
		t.Errorf("got %+v\nwant %+v", got, want)
	}
	// IPv6, and an IPv4 address written as an IPv6 one
	if got := r.Lookup(netip.MustParseAddr("2001:db8::7")); got.Country != "FR" || got.ASN != 0 {
		t.Errorf("IPv6: %+v", got)
	}
	if got := r.Lookup(netip.MustParseAddr("::ffff:203.0.113.9")); got.City != "Berlin" || got.IP != "203.0.113.9" {
		t.Errorf("mapped IPv4: %+v", got)
	}
	// the country database answers when the city one has no entry
	if got := r.Lookup(netip.MustParseAddr("198.51.100.4")); got.Country != "NL" || got.City != "" {
		t.Errorf("country fallback: %+v", got)
	}
	// nothing is known about an address no database lists
	if got := r.Lookup(netip.MustParseAddr("192.0.2.1")); got.Known() || got.IP != "192.0.2.1" {
		t.Errorf("unlisted: %+v", got)
	}
	c, ci, a := r.Available()
	if !c || !ci || !a {
		t.Errorf("Available: %v %v %v", c, ci, a)
	}
}

func TestPrivateAddressesAreMarkedAndNotLookedUp(t *testing.T) {
	r := &Reader{Dir: t.TempDir()}
	for _, ip := range []string{"10.1.2.3", "192.168.0.10", "172.16.5.5", "172.31.255.255", "127.0.0.1", "169.254.1.1", "100.64.0.9", "224.0.0.251", "::1", "fe80::1", "fd12:3456::1", "::ffff:10.0.0.1"} {
		got := r.Lookup(netip.MustParseAddr(ip))
		if !got.Private || !got.Known() || got.Country != "" {
			t.Errorf("%s: %+v", ip, got)
		}
	}
	for _, ip := range []string{"8.8.8.8", "172.32.0.1", "100.128.0.1", "2001:4860:4860::8888"} {
		if r.Lookup(netip.MustParseAddr(ip)).Private {
			t.Errorf("%s is on the internet", ip)
		}
	}
}

func TestMissingDatabasesGiveOnlyTheAddress(t *testing.T) {
	r := &Reader{Dir: filepath.Join(t.TempDir(), "nothing")}
	defer r.Close()
	if got := r.Lookup(netip.MustParseAddr("8.8.8.8")); got != (Info{IP: "8.8.8.8"}) {
		t.Errorf("got %+v", got)
	}
	if c, ci, a := r.Available(); c || ci || a {
		t.Errorf("Available: %v %v %v", c, ci, a)
	}
}

func TestOnlyTheKindsThatAreThereAnswer(t *testing.T) {
	dir := t.TempDir()
	d := filepath.Join(dir, "db-1")
	// the open source: country by `country_code` and `country.iso_code`, an ASN database, no city
	geoiptest.Write(t, filepath.Join(d, "country.mmdb"), "Country", []geoiptest.Entry{{Prefix: "203.0.113.0/24", Value: map[string]any{"country_code": "US"}}})
	geoiptest.Write(t, filepath.Join(d, "asn.mmdb"), "ASN", []geoiptest.Entry{{Prefix: "203.0.113.0/24", Value: map[string]any{"autonomous_system_number": uint32(15169), "autonomous_system_organization": "GOOGLE - Google LLC"}}})
	current(t, dir, "db-1")
	r := &Reader{Dir: dir}
	defer r.Close()
	got := r.Lookup(netip.MustParseAddr("203.0.113.1"))
	if got.Country != "US" || got.City != "" || got.ASN != 15169 || got.Org != "GOOGLE - Google LLC" {
		t.Errorf("got %+v", got)
	}
	if c, ci, a := r.Available(); !c || ci || !a {
		t.Errorf("Available: %v %v %v", c, ci, a)
	}
}

func TestANewSetIsPickedUpAfterTheRecheckTime(t *testing.T) {
	dir := t.TempDir()
	set(t, dir, "db-1", "First Org", 64500)
	current(t, dir, "db-1")
	now := time.Date(2026, 12, 10, 10, 0, 0, 0, time.UTC)
	r := &Reader{Dir: dir, Now: func() time.Time { return now }}
	defer r.Close()
	ip := netip.MustParseAddr("203.0.113.9")
	if got := r.Lookup(ip); got.Org != "First Org" {
		t.Fatalf("first: %+v", got)
	}
	set(t, dir, "db-2", "Second Org", 64501)
	current(t, dir, "db-2")
	now = now.Add(5 * time.Second)
	if got := r.Lookup(ip); got.Org != "First Org" {
		t.Errorf("looked again too soon: %+v", got)
	}
	now = now.Add(recheck)
	if got := r.Lookup(ip); got.Org != "Second Org" || got.ASN != 64501 {
		t.Errorf("did not pick up the new set: %+v", got)
	}
}

func TestDatabasesThatAppearLaterAreUsed(t *testing.T) {
	dir := t.TempDir()
	now := time.Date(2026, 12, 10, 10, 0, 0, 0, time.UTC)
	r := &Reader{Dir: dir, Now: func() time.Time { return now }}
	defer r.Close()
	ip := netip.MustParseAddr("203.0.113.9")
	if r.Lookup(ip).Known() {
		t.Fatal("known before there is a database")
	}
	set(t, dir, "db-1", "Late Org", 64502)
	current(t, dir, "db-1")
	now = now.Add(recheck + time.Second)
	if got := r.Lookup(ip); got.Org != "Late Org" {
		t.Errorf("got %+v", got)
	}
}

func TestADamagedFileIsSkippedAndTheOthersStillAnswer(t *testing.T) {
	dir := t.TempDir()
	d := set(t, dir, "db-1", "Org", 64500)
	if err := os.WriteFile(filepath.Join(d, "city.mmdb"), []byte("not a database"), 0o644); err != nil {
		t.Fatal(err)
	}
	current(t, dir, "db-1")
	r := &Reader{Dir: dir}
	defer r.Close()
	got := r.Lookup(netip.MustParseAddr("203.0.113.9"))
	if got.Country != "DE" || got.City != "" || got.Org != "Org" {
		t.Errorf("got %+v", got)
	}
}
