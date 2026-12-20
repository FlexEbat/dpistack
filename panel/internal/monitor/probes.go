// Package monitor schedules only explicitly configured sensor targets.
package monitor

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/ctl"
	"github.com/gosnmp/gosnmp"
)

type Target struct {
	Name, Kind, Target, Resolver, Version string
	Every, Threshold                      int
}
type Sample struct {
	At     int64
	OK     bool
	Millis int64
	Status string
}
type Port struct {
	Name            string
	In, Out, Errors uint64
	InBps, OutBps   *float64
}
type Device struct {
	Uptime uint64
	Ports  map[string]*Port
	At     int64
}

var identifier = regexp.MustCompile(`^[a-zA-Z0-9_-]{1,32}$`)
var hostname = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$`)

func host(s string) bool {
	if a, err := netip.ParseAddr(s); err == nil {
		return a.Zone() == "" && !a.IsMulticast() && !a.IsUnspecified() && s != "255.255.255.255"
	}
	return hostname.MatchString(s)
}
func (t Target) Valid(device bool, c ctl.Credentials) bool {
	if !identifier.MatchString(t.Name) || len(t.Target) > 512 || t.Every < 30 || t.Every > 3600 || t.Threshold < 1 || t.Threshold > 20 || device != (t.Kind == "snmp") {
		return false
	}
	if t.Kind != "dns" && t.Resolver != "" || !device && (t.Version != "" || c != (ctl.Credentials{})) {
		return false
	}
	switch t.Kind {
	case "ping":
		return host(t.Target)
	case "dns":
		return hostname.MatchString(t.Target) && host(t.Resolver)
	case "tcp":
		h, p, err := net.SplitHostPort(t.Target)
		port, e := strconv.ParseUint(p, 10, 16)
		return err == nil && host(h) && e == nil && port > 0
	case "http", "https":
		u, err := url.Parse(t.Target)
		return err == nil && u.Scheme == t.Kind && host(u.Hostname()) && u.User == nil && u.RawQuery == "" && u.Fragment == ""
	case "snmp":
		if !host(t.Target) {
			return false
		}
		if t.Version == "2c" {
			return c.Community != "" && len(c.Community) <= 255 && c.User == "" && c.Auth == "" && c.Privacy == ""
		}
		return t.Version == "3" && c.Community == "" && len(c.User) > 0 && len(c.User) <= 32 && len(c.Auth) >= 8 && len(c.Privacy) >= 8
	}
	return false
}

func probe(ctx context.Context, t Target, c ctl.Credentials, old *Device) (Sample, *Device) {
	start := time.Now()
	ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	var err error
	var device *Device
	status := ""
	switch t.Kind {
	case "ping":
		err = exec.CommandContext(ctx, "ping", "-c", "1", "-W", "4", t.Target).Run()
	case "tcp":
		var conn net.Conn
		conn, err = (&net.Dialer{}).DialContext(ctx, "tcp", t.Target)
		if err == nil {
			conn.Close()
		}
	case "dns":
		r := net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
			return (&net.Dialer{}).DialContext(ctx, network, net.JoinHostPort(t.Resolver, "53"))
		}}
		_, err = r.LookupHost(ctx, strings.TrimSuffix(t.Target, ".")+".")
	case "http", "https":
		client := http.Client{Transport: &http.Transport{DisableKeepAlives: true}, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
		req, e := http.NewRequestWithContext(ctx, "GET", t.Target, nil)
		err = e
		if e == nil {
			resp, e := client.Do(req)
			err = e
			if e == nil {
				resp.Body.Close()
				status = strconv.Itoa(resp.StatusCode)
				if resp.StatusCode >= 400 {
					err = fmt.Errorf("http %d", resp.StatusCode)
				}
			}
		}
	case "snmp":
		device, err = poll(ctx, t, c, old)
	default:
		err = fmt.Errorf("invalid kind")
	}
	return Sample{start.Unix(), err == nil, time.Since(start).Milliseconds(), status}, device
}

func poll(ctx context.Context, t Target, c ctl.Credentials, old *Device) (*Device, error) {
	client := &gosnmp.GoSNMP{Target: t.Target, Port: 161, Version: gosnmp.Version2c, Community: c.Community, Context: ctx, Timeout: 3 * time.Second, MaxRepetitions: 16}
	if t.Version == "3" {
		client.Version = gosnmp.Version3
		client.SecurityModel = gosnmp.UserSecurityModel
		client.MsgFlags = gosnmp.AuthPriv
		client.SecurityParameters = &gosnmp.UsmSecurityParameters{UserName: c.User, AuthenticationProtocol: gosnmp.SHA256, AuthenticationPassphrase: c.Auth, PrivacyProtocol: gosnmp.AES, PrivacyPassphrase: c.Privacy}
	}
	if err := client.Connect(); err != nil {
		return nil, err
	}
	defer client.Conn.Close()
	res, err := client.Get([]string{"1.3.6.1.2.1.1.3.0"})
	if err != nil || res.Error != gosnmp.NoError || len(res.Variables) != 1 || res.Variables[0].Type != gosnmp.TimeTicks {
		return nil, fmt.Errorf("uptime unavailable")
	}
	d := &Device{At: time.Now().Unix(), Uptime: gosnmp.ToBigInt(res.Variables[0].Value).Uint64(), Ports: map[string]*Port{}}
	const base = ".1.3.6.1.2.1.2.2.1."
	const high = ".1.3.6.1.2.1.31.1.1.1."
	for _, col := range []string{base + "2", base + "10", base + "16", base + "14", base + "20", high + "6", high + "10"} {
		err := client.BulkWalk(col, func(v gosnmp.SnmpPDU) error {
			id := strings.TrimPrefix(v.Name, col+".")
			if _, err := strconv.ParseUint(id, 10, 32); err != nil {
				return err
			}
			p := d.Ports[id]
			if p == nil {
				if len(d.Ports) >= 512 {
					return fmt.Errorf("too many interfaces")
				}
				p = &Port{}
				d.Ports[id] = p
			}
			if col == base+"2" {
				if b, ok := v.Value.([]byte); ok {
					p.Name = string(b[:min(128, len(b))])
				}
				return nil
			}
			count := gosnmp.ToBigInt(v.Value).Uint64()
			switch col {
			case base + "10", high + "6":
				p.In = count
			case base + "16", high + "10":
				p.Out = count
			default:
				p.Errors += count
			}
			return ctx.Err()
		})
		if err != nil {
			return nil, err
		}
	}
	if old != nil && old.At < d.At && old.Uptime < d.Uptime {
		rate := func(a, b uint64) *float64 {
			if a < b {
				return nil
			}
			v := 8 * float64(a-b) / float64(d.At-old.At)
			return &v
		}
		for id, p := range d.Ports {
			if before := old.Ports[id]; before != nil && before.Name == p.Name {
				p.InBps = rate(p.In, before.In)
				p.OutBps = rate(p.Out, before.Out)
			}
		}
	}
	return d, nil
}
