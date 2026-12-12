// Package geoip says where an address is and who owns it, from the
// databases that `dpistack geoip update` keeps on this host. Nothing leaves the
// host: an address is looked up in a file. The files are the MaxMind DB format
// with the GeoLite2 record layout, whichever source they came from, so one
// reader serves DB-IP, IPtoASN, GeoLite2 and a database of one's own.
//
// The three databases (country, city, asn) are optional and independent: a kind
// that is not there leaves its fields empty. The files are replaced from outside
// (a symlink moves in one rename), so the reader looks again from time to time
// and swaps its open files when the set changed.
package geoip

import (
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"sync"
	"time"

	"github.com/oschwald/maxminddb-golang"
)

// Info is what is known about one address. An empty field is unknown.
type Info struct {
	IP string `json:"ip"`
	// Private is set for an address that is not on the internet (a LAN
	// address, loopback, link-local, a carrier-grade NAT range): it has no
	// origin and no owner, and says so instead of looking empty.
	Private bool `json:"private,omitempty"`
	// Country is the ISO 3166-1 alpha-2 code; the screen turns it into a name
	// in the language of the user. CountryName is the English name when the
	// database has one.
	Country     string `json:"country,omitempty"`
	CountryName string `json:"country_name,omitempty"`
	Region      string `json:"region,omitempty"`
	City        string `json:"city,omitempty"`
	// ASN and Org are the autonomous system that announces the address and its
	// name: the owner of the network, not necessarily of the host.
	ASN uint   `json:"asn,omitempty"`
	Org string `json:"org,omitempty"`
}

// Known reports whether anything is known about the address.
func (i Info) Known() bool {
	return i.Private || i.Country != "" || i.City != "" || i.ASN != 0 || i.Org != ""
}

// recheck is how often the files are looked at for a new set.
const recheck = 30 * time.Second

type countryRec struct {
	Country struct {
		ISO   string            `maxminddb:"iso_code"`
		Names map[string]string `maxminddb:"names"`
	} `maxminddb:"country"`
	Code string `maxminddb:"country_code"` // some databases have only this
}

type cityRec struct {
	countryRec `maxminddb:",squash"`
	City       struct {
		Names map[string]string `maxminddb:"names"`
	} `maxminddb:"city"`
	Subdivisions []struct {
		Names map[string]string `maxminddb:"names"`
	} `maxminddb:"subdivisions"`
}

type asnRec struct {
	Number uint   `maxminddb:"autonomous_system_number"`
	Org    string `maxminddb:"autonomous_system_organization"`
}

// Reader looks addresses up in the databases of one directory (the GEOIP_DIR
// of the host; the files are in its `current` directory).
type Reader struct {
	Dir string
	// Now is the clock; nil means time.Now. A test sets it.
	Now func() time.Time

	mu      sync.RWMutex
	country *maxminddb.Reader
	city    *maxminddb.Reader
	asn     *maxminddb.Reader
	stamp   string
	checked time.Time
}

func (r *Reader) now() time.Time {
	if r.Now != nil {
		return r.Now()
	}
	return time.Now()
}

// stampOf names the set that is in place: where `current` points and when
// geoip.json changed, so a swap or a re-download both show.
func (r *Reader) stampOf() string {
	target, err := os.Readlink(filepath.Join(r.Dir, "current"))
	if err != nil {
		// not a symlink (a directory put there by hand) or not there
		if fi, e := os.Stat(filepath.Join(r.Dir, "current")); e == nil {
			target = "dir:" + fi.ModTime().String()
		}
	}
	mt := ""
	if fi, e := os.Stat(filepath.Join(r.Dir, "geoip.json")); e == nil {
		mt = fi.ModTime().String()
	}
	return target + "|" + mt
}

// reload opens the set that is in place. The caller holds the write lock.
func (r *Reader) reload(stamp string) {
	open := func(name string) *maxminddb.Reader {
		db, err := maxminddb.Open(filepath.Join(r.Dir, "current", name+".mmdb"))
		if err != nil {
			return nil
		}
		return db
	}
	next := [3]*maxminddb.Reader{open("country"), open("city"), open("asn")}
	for _, old := range []*maxminddb.Reader{r.country, r.city, r.asn} {
		if old != nil {
			_ = old.Close()
		}
	}
	r.country, r.city, r.asn = next[0], next[1], next[2]
	r.stamp = stamp
}

// refresh looks for a new set at most once in recheck.
func (r *Reader) refresh() {
	now := r.now()
	r.mu.RLock()
	fresh := !r.checked.IsZero() && now.Sub(r.checked) < recheck
	r.mu.RUnlock()
	if fresh {
		return
	}
	stamp := r.stampOf()
	r.mu.Lock()
	defer r.mu.Unlock()
	r.checked = now
	if stamp != r.stamp || (r.country == nil && r.city == nil && r.asn == nil) {
		r.reload(stamp)
	}
}

// Close releases the open files.
func (r *Reader) Close() {
	r.mu.Lock()
	defer r.mu.Unlock()
	for _, db := range []*maxminddb.Reader{r.country, r.city, r.asn} {
		if db != nil {
			_ = db.Close()
		}
	}
	r.country, r.city, r.asn = nil, nil, nil
	r.stamp = ""
	r.checked = time.Time{}
}

// Available says which of the three databases are open.
func (r *Reader) Available() (country, city, asn bool) {
	r.refresh()
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.country != nil, r.city != nil, r.asn != nil
}

var privateRanges = func() []netip.Prefix {
	var out []netip.Prefix
	for _, s := range []string{
		"0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16",
		"172.16.0.0/12", "192.0.0.0/24", "192.168.0.0/16", "198.18.0.0/15", "224.0.0.0/4", "240.0.0.0/4",
		"::/128", "::1/128", "fc00::/7", "fe80::/10", "ff00::/8",
	} {
		out = append(out, netip.MustParsePrefix(s))
	}
	return out
}()

// IsPrivate says whether an address is not on the internet.
func IsPrivate(a netip.Addr) bool {
	a = a.Unmap()
	for _, p := range privateRanges {
		if p.Contains(a) {
			return true
		}
	}
	return false
}

// Lookup returns what is known about an address. An address that is not on the
// internet is marked Private and is not looked up.
func (r *Reader) Lookup(a netip.Addr) Info {
	a = a.Unmap()
	info := Info{IP: a.String()}
	if IsPrivate(a) {
		info.Private = true
		return info
	}
	r.refresh()
	r.mu.RLock()
	defer r.mu.RUnlock()
	ip := net.IP(a.AsSlice())
	if r.city != nil {
		var rec cityRec
		if err := r.city.Lookup(ip, &rec); err == nil {
			info.Country = firstNonEmpty(rec.Country.ISO, rec.Code)
			info.CountryName = rec.Country.Names["en"]
			info.City = rec.City.Names["en"]
			if len(rec.Subdivisions) > 0 {
				info.Region = rec.Subdivisions[0].Names["en"]
			}
		}
	}
	if info.Country == "" && r.country != nil {
		var rec countryRec
		if err := r.country.Lookup(ip, &rec); err == nil {
			info.Country = firstNonEmpty(rec.Country.ISO, rec.Code)
			info.CountryName = firstNonEmpty(info.CountryName, rec.Country.Names["en"])
		}
	}
	if r.asn != nil {
		var rec asnRec
		if err := r.asn.Lookup(ip, &rec); err == nil {
			info.ASN = rec.Number
			info.Org = rec.Org
		}
	}
	return info
}

func firstNonEmpty(a, b string) string {
	if a != "" {
		return a
	}
	return b
}

// Attribution is a notice a source of data asks to be shown.
type Attribution struct {
	Text string `json:"text"`
	URL  string `json:"url"`
}

// Attributions returns the notices for the sources in use (the map of kind to
// source that `dpistack geoip update` records in geoip.json), each once.
func Attributions(sources map[string]string) []Attribution {
	var out []Attribution
	has := func(name string) bool {
		for _, s := range sources {
			if s == name {
				return true
			}
		}
		return false
	}
	if has("dbip") {
		out = append(out, Attribution{Text: "IP Geolocation by DB-IP", URL: "https://db-ip.com"})
	}
	if has("maxmind") {
		out = append(out, Attribution{Text: "This product includes GeoLite2 data created by MaxMind", URL: "https://www.maxmind.com"})
	}
	return out
}
