package api

import (
	"encoding/csv"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/ctl"
	"github.com/FlexEbat/dpistack/panel/internal/flowstore"
	"github.com/FlexEbat/dpistack/panel/internal/monitor"
)

func (s *server) networkReport(w http.ResponseWriter, r *http.Request) {
	v, err := url.ParseQuery(r.URL.RawQuery)
	to := s.cfg.Now()
	if v.Has("to") && err == nil {
		to, err = time.Parse(time.RFC3339, v.Get("to"))
	}
	from := to.Add(-24 * time.Hour)
	if v.Has("from") && err == nil {
		from, err = time.Parse(time.RFC3339, v.Get("from"))
	}
	for k, values := range v {
		if k != "from" && k != "to" || len(values) != 1 {
			err = errors.New("invalid filter")
		}
	}
	if err != nil || !from.Before(to) || from.Year() < 1970 || to.Year() > 2200 || to.Sub(from) > 366*24*time.Hour {
		writeError(w, http.StatusBadRequest, "invalid network range")
		return
	}
	ctx, cancel := s.beginReport(w, r)
	if cancel == nil {
		writeError(w, 503, "network unavailable")
		return
	}
	defer cancel()
	q := flowstore.TrafficQuery{From: from, To: to}
	segments := s.networkSettings(ctx, &q)
	n, err := s.cfg.Store.Network(ctx, q, segments, s.cfg.Eve)
	if errors.Is(err, flowstore.ErrTrafficSize) {
		writeError(w, http.StatusRequestEntityTooLarge, err.Error())
		return
	}
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "network unavailable")
		return
	}
	tags := map[string][]string{}
	if s.cfg.PrefsFile != "" {
		b, err := os.ReadFile(filepath.Join(filepath.Dir(s.cfg.PrefsFile), "..", "assets.json"))
		if err == nil {
			err = json.Unmarshal(b, &tags)
		}
		if err != nil && !os.IsNotExist(err) {
			writeError(w, http.StatusServiceUnavailable, "tags unavailable")
			return
		}
	}
	for _, a := range n.Assets {
		if mac, err := net.ParseMAC(a.MAC); err == nil && len(mac) == 6 && mac[0]&3 == 0 {
			a.Vendor = localOUI()[strings.ToUpper(strings.ReplaceAll(mac.String()[:8], ":", ""))]
		}
	}
	out := map[string]any{"Network": n, "Tags": tags}
	if s.cfg.System != nil {
		out["Interfaces"] = s.cfg.System.Read().Interfaces
	}
	writeJSON(w, 200, out)
}
func readNetwork(w http.ResponseWriter, r *http.Request, b any) bool {
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody))
	d.DisallowUnknownFields()
	if d.Decode(b) != nil || d.Decode(new(any)) != io.EOF {
		writeError(w, http.StatusBadRequest, "invalid network request")
		return false
	}
	return true
}

var tagName = regexp.MustCompile(`^[a-zA-Z0-9_-]{1,32}$`)

func (s *server) assetTags(w http.ResponseWriter, r *http.Request) {
	var b struct {
		Address string
		Tags    []string
	}
	if !readNetwork(w, r, &b) {
		return
	}
	ip, err := netip.ParseAddr(b.Address)
	if err != nil || ip.Zone() != "" || b.Tags == nil || len(b.Tags) > 16 {
		writeError(w, http.StatusBadRequest, "invalid asset")
		return
	}
	for _, t := range b.Tags {
		if !tagName.MatchString(t) {
			writeError(w, http.StatusBadRequest, "invalid tag")
			return
		}
	}
	auditDetail(r, ip.String())
	if s.cfg.Ctl == nil || s.cfg.Ctl.Tag(r.Context(), ip.String(), b.Tags) != nil {
		writeError(w, http.StatusServiceUnavailable, "cannot save asset")
		return
	}
	writeJSON(w, 200, map[string]bool{"ok": true})
}
func (s *server) targets(w http.ResponseWriter, r *http.Request) {
	device := strings.HasSuffix(r.URL.Path, "/devices")
	m := s.cfg.Monitors
	if m == nil {
		writeError(w, http.StatusServiceUnavailable, "monitoring unavailable")
		return
	}
	if r.Method == http.MethodGet || r.Method == http.MethodHead {
		writeJSON(w, 200, m.List(device))
		return
	}
	if who(r).Role != "admin" {
		writeError(w, http.StatusForbidden, "admin required")
		return
	}
	var b struct {
		monitor.Target
		Credentials ctl.Credentials
	}
	if !readNetwork(w, r, &b) {
		return
	}
	if tagName.MatchString(b.Name) {
		auditDetail(r, b.Name)
	}
	err := m.Change(r.Context(), device, r.Method == http.MethodDelete, b.Target, b.Credentials)
	if errors.Is(err, monitor.Invalid) {
		writeError(w, http.StatusBadRequest, "invalid target")
		return
	}
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "cannot update target")
		return
	}
	writeJSON(w, 200, map[string]bool{"ok": true})
}

// Use the optional system IEEE registry. Never disclose a captured address
// to a remote lookup service.
var localOUI = sync.OnceValue(func() map[string]string {
	f, err := os.Open("/usr/share/ieee-data/oui.csv")
	if err != nil {
		return nil
	}
	defer f.Close()
	r := csv.NewReader(f)
	result := map[string]string{}
	for {
		row, err := r.Read()
		if err != nil {
			break
		}
		if len(row) >= 3 && len(row[1]) == 6 {
			result[row[1]] = row[2]
		}
	}
	return result
})
