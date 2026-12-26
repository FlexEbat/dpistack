// Command panel is the dpistack web panel. The installer's systemd unit
// passes the resolved ACCESS_MODE, LAN_CIDR and PANEL_PORT as flags.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"github.com/FlexEbat/dpistack/panel/internal/audit"
	probes "github.com/FlexEbat/dpistack/panel/internal/monitor"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/api"
	"github.com/FlexEbat/dpistack/panel/internal/apphist"
	"github.com/FlexEbat/dpistack/panel/internal/auth"
	"github.com/FlexEbat/dpistack/panel/internal/ctl"
	"github.com/FlexEbat/dpistack/panel/internal/eve"
	"github.com/FlexEbat/dpistack/panel/internal/export"
	"github.com/FlexEbat/dpistack/panel/internal/flowstore"
	"github.com/FlexEbat/dpistack/panel/internal/ifhist"
	"github.com/FlexEbat/dpistack/panel/internal/metrics"
	"github.com/FlexEbat/dpistack/panel/internal/system"
	"github.com/FlexEbat/dpistack/panel/internal/tlsutil"
	"github.com/FlexEbat/dpistack/panel/internal/update"
	"github.com/FlexEbat/dpistack/panel/web"
)

// Stamped by the build (-ldflags "-X main.buildCommit=... -X main.buildTime=..."):
// the commit of the sources and its date. Both stay empty in a plain build.
var (
	buildCommit string
	buildTime   string
)

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "panel:", err)
		os.Exit(1)
	}
}

func run(args []string) error {
	fs := flag.NewFlagSet("panel", flag.ContinueOnError)
	addr := fs.String("addr", "127.0.0.1:9800", "listen address")
	access := fs.String("access", "localhost", "ACCESS_MODE: localhost, lan or nginx")
	lanCIDR := fs.String("lan-cidr", "", "LAN_CIDR resolved to an address/length; required for lan")
	authFile := fs.String("auth-file", "/etc/dpistack/panel.auth", "argon2id hash of the panel password (the old one-password panel; used when users.json is absent)")
	auditFile := fs.String("audit-file", "/var/lib/dpistack/audit.jsonl", "audit log (one JSON line per action); empty switches it off")
	usersFile := fs.String("users-file", "/etc/dpistack/users.json", "users, roles and password hashes")
	geoipDir := fs.String("geoip-dir", "", "GEOIP_DIR: the directory of the GeoIP databases (current/country.mmdb, city.mmdb, asn.mmdb); empty switches the address lookup off")
	geoipShow := fs.String("geoip-show", "full", "GEOIP_SHOW: what the screens show beside a remote address until a user chooses: full, country, owner or off")
	prefsFile := fs.String("prefs-file", "", "prefs.json: the theme, language and the like of each user, kept for the next browser; empty keeps them in memory")
	backupsDir := fs.String("backups-dir", "", "the archives of `dpistack backup`, for downloading them from the Backups screen; empty switches the download off")
	healthFile := fs.String("health-file", "/var/lib/dpistack/health.json", "watchdog report")
	ctlPath := fs.String("ctl", "/usr/local/sbin/dpistack", "dpistack path")
	version := fs.String("version", "", "the dpistack version shown in the corner of the panel")
	updateURL := fs.String("update-url", "", "the latest-release document to check for an update (default: the project's GitHub release); \"off\" switches the check off")
	storeDir := fs.String("flow-store-dir", "", "private directory for daily SQLite history")
	disableAI := fs.Bool("disable-ai", false, "disable AI access")
	storeDays := fs.String("flow-store-days", "30d", "event retention in hours, days or weeks")
	storeMax := fs.String("flow-store-max", "10GB", "maximum bytes of daily event databases, with units")
	eveFile := fs.String("eve-file", "", "eve.json to show on the Events screen; empty turns the viewer off (EVE_FILE=no)")
	ifaceStep := fs.Duration("iface-step", ifhist.Step, "time between two readings of the interface counters for the Network sparklines")
	trafficFile := fs.String("traffic-file", "", "traffic.json: the traffic by application and device over 7 days; interfaces.json, the history of the interface counters, is saved next to it. The directory must belong to the panel user (the panel saves through a temporary file and a rename); empty keeps both in memory only")
	metricsFile := fs.String("metrics-file", "", "metrics.json: the graph history is restored from it and saved to it; empty keeps it in memory only")
	tokenFile := fs.String("metrics-token-file", "", "file with the bearer token of GET /metrics; empty switches /metrics off (METRICS_EXPORT=no)")
	testsFile := fs.String("tests-file", "", "tests-last.json: the Tests screen and the test metrics")
	eventsFile := fs.String("events-file", "", "events.jsonl: the Alerts screen")
	rulesFile := fs.String("rules-file", "", "suricata.rules, for its age")
	diskPaths := fs.String("disk-paths", "", "comma-separated directories whose free space /metrics reports")
	ctlPrefix := fs.String("ctl-prefix", "", "comma-separated command that runs dpistack on the host from a container, e.g. nsenter,-t,1,-m,-u,-i,-n,-p,--; replaces sudo")
	tlsCert := fs.String("tls-cert", "", "PEM certificate: with -tls-key the panel serves HTTPS itself (PANEL_TLS); read again when the file changes")
	tlsKey := fs.String("tls-key", "", "PEM private key of -tls-cert")
	require2FA := policyFlag{value: api.Require2FANo}
	fs.Var(&require2FA, "require-2fa", "require a second factor (PANEL_2FA_REQUIRED): yes for every account, privileged for the accounts that may change the system, no for none; bare -require-2fa means yes. An account it covers sets one up at its next sign-in")
	grace2FA := fs.Int("2fa-grace-days", 0, "days after an account is created in which it may sign in without the second factor that -require-2fa asks for (PANEL_2FA_GRACE_DAYS, 0 to 90)")
	useSudo := fs.Bool("sudo", true, "run dpistack through sudo -n")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if *grace2FA < 0 || *grace2FA > 90 {
		return fmt.Errorf("-2fa-grace-days is 0 to 90, got %d", *grace2FA)
	}

	policy, err := auth.NewPolicy(*access, *lanCIDR)
	if err != nil {
		return err
	}
	ap, err := netip.ParseAddrPort(*addr)
	if err != nil {
		return fmt.Errorf("addr %q: %w", *addr, err)
	}
	// With localhost and nginx the only legitimate peer is local; binding
	// elsewhere would expose the panel without the address policy's intent.
	if *access != "lan" && !ap.Addr().IsLoopback() {
		return fmt.Errorf("access mode %s requires a loopback addr, got %s", *access, ap.Addr())
	}

	// One of the two files alone is a mistake, not a request for plain HTTP.
	var reloader *tlsutil.Reloader
	if *tlsCert != "" || *tlsKey != "" {
		reloader, err = tlsutil.NewReloader(*tlsCert, *tlsKey)
		if err != nil {
			return err
		}
	}

	var events *eve.Reader
	if *eveFile != "" {
		events = eve.New(*eveFile)
	}

	inputs := metrics.Inputs{Proc: metrics.Proc}
	if events != nil {
		inputs.Stats = metrics.EveStats(events)
		inputs.EveSize = metrics.FileSize(*eveFile)
		inputs.DiskFree = metrics.DiskFree(*eveFile)
	}
	sysReader := system.NewReader([]string{"/", "/var/lib/dpistack", "/var/log"})
	// The interface history is saved in the directory of the traffic history,
	// which belongs to the panel user; without a traffic file it stays in memory.
	ifaceFile := ""
	if *trafficFile != "" {
		ifaceFile = filepath.Join(filepath.Dir(*trafficFile), "interfaces.json")
	}
	ifRecorder := ifhist.New(ifhist.Config{Step: *ifaceStep, File: ifaceFile, Logf: log.Printf, Read: func() []ifhist.Counters {
		var out []ifhist.Counters
		for _, i := range sysReader.Interfaces() {
			out = append(out, ifhist.Counters{Name: i.Name, Rx: i.RxBytes, Tx: i.TxBytes, Packets: i.RxPackets, Dropped: i.RxDropped, MissingPackets: i.MissingPackets, MissingDrops: i.MissingDrops})
		}
		return out
	}})
	monitor := &metrics.Monitor{EveFile: *eveFile, HealthFile: *healthFile}
	if events != nil {
		events.Observe = monitor.Observe
	}
	collector := metrics.New(metrics.Config{Monitor: monitor, Inputs: inputs, File: *metricsFile, Logf: log.Printf})

	// The history by application: in the file named by -traffic-file, in memory
	// when there is none. It is not derived from the metrics file, because the
	// panel owns that one file and not its directory.
	var appHistory *apphist.Recorder
	if events != nil {
		appHistory = apphist.New(apphist.Config{File: *trafficFile, Logf: log.Printf})
	}

	// The token comes from a file, never from a flag: flags show in ps and in
	// the unit. A file that was asked for and cannot be used stops the panel,
	// because a /metrics that quietly accepts anyone would be worse.
	var exporter *export.Exporter
	var token string
	if *tokenFile != "" {
		data, err := os.ReadFile(*tokenFile)
		if err != nil {
			return fmt.Errorf("metrics token: %w", err)
		}
		token = strings.TrimSpace(string(data))
		if token == "" {
			return fmt.Errorf("metrics token: %s is empty", *tokenFile)
		}
		var paths []string
		for _, p := range strings.Split(*diskPaths, ",") {
			if p = strings.TrimSpace(p); p != "" {
				paths = append(paths, p)
			}
		}
		exporter = export.New(export.Config{
			HealthFile: *healthFile, TestsFile: *testsFile, RulesFile: *rulesFile, EveFile: *eveFile,
			DiskPaths: paths, Eve: events, Proc: metrics.Proc,
		})
	}

	var checker *update.Checker
	if *version != "" && *updateURL != "off" {
		checker = &update.Checker{Current: *version, URL: *updateURL}
	}
	runner := &ctl.Runner{Path: *ctlPath, Sudo: *useSudo, Prefix: splitPrefix(*ctlPrefix)}
	var store *flowstore.Store
	if *storeDir != "" && events != nil {
		age, size, err := flowstore.ParseLimits(*storeDays, *storeMax)
		if err != nil {
			return err
		}
		store, err = flowstore.New(flowstore.Config{Dir: *storeDir, Source: *eveFile, MaxAge: age, MaxBytes: size, Mark: runner.ExceptionMarks, Sink: runner})
		if err != nil {
			return fmt.Errorf("flow store: %w", err)
		}
	}
	monitors, err := probes.New(*prefsFile, runner)
	if err != nil {
		return fmt.Errorf("network: %w", err)
	}
	handler := api.New(api.Config{
		Monitors:     monitors,
		Store:        store,
		Version:      *version,
		Build:        api.BuildInfo{Commit: buildCommit, Time: buildTime},
		Update:       checker,
		Require2FA:   require2FA.value,
		Grace2FADays: *grace2FA,
		Policy:       policy,
		AuthFile:     *authFile,
		UsersFile:    *usersFile,
		GeoIPDir:     *geoipDir,
		GeoIPShow:    *geoipShow,
		PrefsFile:    *prefsFile,
		DisableAI:    *disableAI,
		TokensFile:   filepath.Join(filepath.Dir(*usersFile), "api-tokens.json"),
		BackupsDir:   *backupsDir,
		System:       sysReader,
		IfHist:       ifRecorder,
		AppHistory:   appHistory,
		Audit:        auditLog(*auditFile),
		HealthFile:   *healthFile,
		Ctl:          runner,
		Eve:          events,
		Metrics:      collector,
		Monitor:      monitor,
		TestsFile:    *testsFile,
		EventsFile:   *eventsFile,
		Export:       exporter,
		ExportToken:  token,
		Web:          web.Files,
	})
	srv := &http.Server{
		Addr:              *addr,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       2 * time.Minute,
		MaxHeaderBytes:    16 << 10,
	}

	ln, err := net.Listen("tcp", *addr)
	if err != nil {
		return err
	}
	if reloader != nil {
		srv.TLSConfig = reloader.Config()
		log.Printf("panel listening on %s over HTTPS, access %s, certificate SHA-256 %s", ln.Addr(), *access, tlsutil.Fingerprint(reloader.Current()))
	} else {
		log.Printf("panel listening on %s, access %s", ln.Addr(), *access)
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	// The collector saves metrics.json, the traffic history and the interface
	// history when ctx ends; shutdown waits for every one of them, so a stop
	// or a restart loses nothing since the last periodic save.
	var workers sync.WaitGroup
	spawn := func(f func()) {
		workers.Add(1)
		go func() {
			defer workers.Done()
			f()
		}()
	}
	if store != nil {
		store.Geo = monitor.Geo
		spawn(func() { store.Run(ctx) })
	}
	spawn(func() { monitors.Run(ctx) })
	spawn(func() { collector.Run(ctx) })
	spawn(func() { ifRecorder.Run(ctx) })
	if appHistory != nil {
		spawn(func() { trackTraffic(ctx, events, appHistory) })
	}
	done := make(chan error, 1)
	go func() {
		if reloader != nil {
			// Empty file names: the certificate comes from TLSConfig.
			done <- srv.ServeTLS(ln, "", "")
			return
		}
		done <- srv.Serve(ln)
	}()

	select {
	case err := <-done:
		stop()
		workers.Wait()
		return err
	case <-ctx.Done():
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		err := srv.Shutdown(shutdown)
		workers.Wait()
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			return err
		}
		return nil
	}
}

// splitPrefix turns "a,b,c" into its words; empty is no prefix.
func splitPrefix(s string) []string {
	if s == "" {
		return nil
	}
	return strings.Split(s, ",")
}

// auditLog returns the audit log for a path; an empty path switches it off.
func auditLog(path string) *audit.Log {
	if path == "" {
		return nil
	}
	return &audit.Log{Path: path}
}

// policyFlag is -require-2fa: yes, privileged or no. The bare flag means yes,
// as it did before the value existed.
type policyFlag struct{ value string }

func (p *policyFlag) String() string { return p.value }

func (p *policyFlag) IsBoolFlag() bool { return true }

func (p *policyFlag) Set(v string) error {
	switch v {
	case "true", api.Require2FAAll:
		p.value = api.Require2FAAll
	case "false", api.Require2FANo:
		p.value = api.Require2FANo
	case api.Require2FAPrivileged:
		p.value = api.Require2FAPrivileged
	default:
		return fmt.Errorf("want yes, privileged or no, not %q", v)
	}
	return nil
}

// trackTraffic adds the flows that ended since its last look to the history by
// application every 30 seconds, and saves the history every 5 minutes and when
// the panel stops.
func trackTraffic(ctx context.Context, events *eve.Reader, h *apphist.Recorder) {
	look := time.NewTicker(30 * time.Second)
	save := time.NewTicker(5 * time.Minute)
	defer look.Stop()
	defer save.Stop()
	once := func() {
		if err := events.Poll(); err != nil {
			return
		}
		h.Ingest(events.After(h.LastID(), "flow"))
	}
	once()
	for {
		select {
		case <-ctx.Done():
			if err := h.Save(); err != nil {
				log.Printf("traffic history: not saved: %v", err)
			}
			return
		case <-look.C:
			once()
		case <-save.C:
			if err := h.Save(); err != nil {
				log.Printf("traffic history: not saved: %v", err)
			}
		}
	}
}
