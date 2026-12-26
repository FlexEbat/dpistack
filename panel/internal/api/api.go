// Package api is the panel's HTTP server (section 4.8): address policy,
// login, sessions, CSRF and the JSON endpoints.
package api

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"github.com/FlexEbat/dpistack/panel/internal/apphist"
	"github.com/FlexEbat/dpistack/panel/internal/audit"
	"github.com/FlexEbat/dpistack/panel/internal/geoip"
	"github.com/FlexEbat/dpistack/panel/internal/ifhist"
	"github.com/FlexEbat/dpistack/panel/internal/monitor"
	"github.com/FlexEbat/dpistack/panel/internal/prefs"
	"io/fs"
	"log"
	"mime"
	"net/http"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/FlexEbat/dpistack/panel/internal/auth"
	"github.com/FlexEbat/dpistack/panel/internal/ctl"
	"github.com/FlexEbat/dpistack/panel/internal/eve"
	"github.com/FlexEbat/dpistack/panel/internal/export"
	"github.com/FlexEbat/dpistack/panel/internal/flowstore"
	"github.com/FlexEbat/dpistack/panel/internal/health"
	"github.com/FlexEbat/dpistack/panel/internal/metrics"
	"github.com/FlexEbat/dpistack/panel/internal/system"
	"github.com/FlexEbat/dpistack/panel/internal/update"
)

const (
	sessionCookie = "dpistack_session"
	// csrfCookie is readable by the page script, which echoes it in the
	// X-CSRF-Token header. The server compares the header with the token
	// stored for the session, so a forged cookie proves nothing.
	csrfCookie = "dpistack_csrf"
	sessionTTL = 12 * time.Hour
	loginMax   = 5
	// tokenFailMax is how many wrong API tokens one address may send in the
	// login window before it is turned away, a right token included.
	tokenFailMax = 30
	loginWindow  = 5 * time.Minute
	// accountFailMax wrong passwords or second-factor codes lock one account
	// name for accountLockWindow, whatever the address they came from.
	accountFailMax    = 10
	accountLockWindow = 15 * time.Minute
	maxBody           = 4096
)

// Config is everything the server needs from the outside.
type Config struct {
	DisableAI   bool
	Monitors    *monitor.Manager
	Policy      *auth.Policy
	AuthFile    string
	Audit       *audit.Log     // nil: no audit log
	UsersFile   string         // users.json (users and roles); AuthFile is the fallback of the old one-password panel
	GeoIPShow   string         // GEOIP_SHOW: what a screen shows beside a remote address until the user chooses (full, country, owner, off)
	GeoIPDir    string         // the GEOIP_DIR of the host (with current/country.mmdb ...); empty means no lookup
	PrefsFile   string         // prefs.json: theme, language and the like per user; empty keeps them in memory
	TokensFile  string         // api-tokens.json (panel security), beside users.json; empty means no API tokens
	System      *system.Reader // the host state of /api/system; nil switches it off
	BackupsDir  string         // the archives of `dpistack backup`, for downloading them; empty: no download
	HealthFile  string
	Ctl         *ctl.Runner
	Store       *flowstore.Store
	Eve         *eve.Reader // nil: viewing events is off (EVE_FILE=no)
	Metrics     *metrics.Collector
	Monitor     *metrics.Monitor
	AppHistory  *apphist.Recorder // the history of /api/traffic/history; nil switches it off
	IfHist      *ifhist.Recorder  // the history of /api/system/interfaces/history; nil switches it off
	TestsFile   string            // tests-last.json
	EventsFile  string            // events.jsonl
	Export      *export.Exporter  // nil: GET /metrics is off (METRICS_EXPORT=no)
	ExportToken string            // the bearer token of GET /metrics
	Web         fs.FS
	Now         func() time.Time // nil means time.Now
	// Version is the version of dpistack that started this panel ("0.25.2").
	Version string
	// Build says which sources and when the running binary was built from; it
	// feeds the Build info window. Empty fields are not shown.
	Build BuildInfo
	// Update asks GitHub for a newer release; nil switches the check off.
	Update *update.Checker
	// Require2FA is the policy of PANEL_2FA_REQUIRED: Require2FAAll makes the
	// second factor mandatory for every account, Require2FAPrivileged only for
	// the accounts that may change the system. An account it covers is asked
	// to set one up right after its password, and a session of such an account
	// without one is not valid.
	Require2FA string
	// Grace2FADays is PANEL_2FA_GRACE_DAYS: an account the policy covers and
	// that has no second factor yet may sign in with its password alone until
	// this many days after it was created. 0 is no grace; an account without a
	// creation date has none either.
	Grace2FADays int
}

// The values of Config.Require2FA; the empty string is Require2FANo.
const (
	Require2FANo         = "no"
	Require2FAPrivileged = "privileged"
	Require2FAAll        = "yes"
)

// requires2FA reports whether the policy asks this account for a second factor.
func (s *server) requires2FA(u auth.User) bool {
	switch s.cfg.Require2FA {
	case Require2FAAll:
		return true
	case Require2FAPrivileged:
		return u.Privileged()
	}
	return false
}

// graceEnd is when the grace period of an account ends and whether it is
// still running: only for an account the policy covers and that has no second
// factor, and counted from its creation date.
func (s *server) graceEnd(u auth.User) (time.Time, bool) {
	if s.cfg.Grace2FADays <= 0 || !s.requires2FA(u) || hasTOTP(u) {
		return time.Time{}, false
	}
	created, err := time.Parse(time.RFC3339, u.Created)
	if err != nil {
		return time.Time{}, false
	}
	end := created.Add(time.Duration(s.cfg.Grace2FADays) * 24 * time.Hour)
	return end, s.cfg.Now().Before(end)
}

// mustSetUp2FA reports whether the account may not have a session until it has
// a second factor: the policy covers it, it has none, and no grace is left.
func (s *server) mustSetUp2FA(u auth.User) bool {
	if !s.requires2FA(u) || hasTOTP(u) {
		return false
	}
	_, inGrace := s.graceEnd(u)
	return !inGrace
}

type server struct {
	ai         aiState
	reportSlot chan struct{}
	cfg        Config
	sessions   *auth.Sessions
	users      *auth.Users
	limiter    *auth.Limiter
	// lockout counts failures per account name (the limiter counts per address).
	lockout *auth.Lockout
	prefs   *prefs.Store
	geo     *geoip.Reader // nil when no GeoIPDir is given
	// configMu serialises config saves, see configWrite.
	configMu sync.Mutex
	totp     *totpState
	tokens   *auth.Tokens
	// tokenLimiter counts wrong API tokens per address (a right one is not
	// counted), lastUsed is when each token was last used since this panel
	// started; the panel never writes a file, so that is all it can know.
	tokenLimiter *auth.Limiter
	lastUsed     sync.Map     // token id -> time.Time
	streams      atomic.Int32 // open log streams, capped at maxStreams (logs.go)
	rules        rulesState   // the last rules update started from this panel
	ops          opState      // tests and interface changes, one at a time
}

type ctxKey struct{}

type origin struct{ peer, client netip.Addr }

// New returns the panel handler.
func New(cfg Config) http.Handler {
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	s := &server{
		reportSlot: make(chan struct{}, 1),
		cfg:        cfg,
		sessions:   auth.NewSessions(sessionTTL, cfg.Now),
		users:      &auth.Users{File: cfg.UsersFile, Legacy: cfg.AuthFile},
		limiter:    auth.NewLimiter(loginMax, loginWindow, cfg.Now),
		lockout:    auth.NewLockout(accountFailMax, accountLockWindow, cfg.Now),
		prefs:      &prefs.Store{File: cfg.PrefsFile},
		totp:       newTOTPState(cfg.Now),
		tokens:     &auth.Tokens{File: cfg.TokensFile, Now: cfg.Now},

		tokenLimiter: auth.NewLimiter(tokenFailMax, loginWindow, cfg.Now),
	}
	if cfg.GeoIPDir != "" {
		s.geo = &geoip.Reader{Dir: cfg.GeoIPDir, Now: cfg.Now}
	}
	if cfg.Monitor != nil {
		cfg.Monitor.Sessions = func() int { return len(s.sessions.List("")) }
		cfg.Monitor.Geo = s.geo
	}
	mux := http.NewServeMux()
	mux.HandleFunc("POST /api/login", s.login)
	mux.HandleFunc("POST /api/login/totp", s.loginTOTP)
	mux.HandleFunc("POST /api/login/totp/setup", s.loginTOTPSetup)
	mux.HandleFunc("POST /api/login/totp/enable", s.loginTOTPEnable)
	mux.HandleFunc("POST /api/logout", s.authed(s.logout))
	mux.HandleFunc("GET /api/me", s.authed(s.me))
	mux.HandleFunc("GET /api/me/activity", s.authed(s.meActivity))
	mux.HandleFunc("POST /api/me/password", s.authed(s.mePassword))
	s.aiRoutes(mux)
	mux.HandleFunc("GET /api/me/prefs", s.authed(s.mePrefsGet))
	mux.HandleFunc("GET /api/geoip", s.need(auth.PermView, s.geoipGet))
	mux.HandleFunc("POST /api/geoip/update", s.need(auth.PermComponentsCtl, s.geoipUpdate))
	mux.HandleFunc("PUT /api/me/prefs", s.authed(s.mePrefsPut))
	mux.HandleFunc("POST /api/me/totp/setup", s.authed(s.totpSetup))
	mux.HandleFunc("POST /api/me/totp/enable", s.authed(s.totpEnable))
	mux.HandleFunc("POST /api/me/totp/recovery", s.authed(s.totpRecovery))
	mux.HandleFunc("POST /api/me/totp/disable", s.authed(s.totpDisable))
	mux.HandleFunc("POST /api/users/{name}/totp/reset", s.need(auth.PermUsersManage, s.usersTOTPReset))
	mux.HandleFunc("POST /api/users/{name}/unlock", s.need(auth.PermUsersManage, s.usersUnlock))
	mux.HandleFunc("GET /api/users", s.need(auth.PermUsersManage, s.usersList))
	mux.HandleFunc("POST /api/users", s.need(auth.PermUsersManage, s.usersCreate))
	mux.HandleFunc("PUT /api/users/{name}", s.need(auth.PermUsersManage, s.usersChange))
	mux.HandleFunc("DELETE /api/users/{name}", s.need(auth.PermUsersManage, s.usersDelete))
	mux.HandleFunc("GET /api/audit", s.need(auth.PermAuditView, s.auditList))
	mux.HandleFunc("GET /api/audit/export", s.need(auth.PermAuditView, s.auditExport))
	mux.HandleFunc("GET /api/backups", s.need(auth.PermBackupManage, s.backupsList))
	mux.HandleFunc("POST /api/backups", s.need(auth.PermBackupManage, s.backupsCreate))
	mux.HandleFunc("GET /api/backups/{name}", s.need(auth.PermBackupManage, s.backupsDownload))
	mux.HandleFunc("POST /api/backups/{name}/verify", s.need(auth.PermBackupManage, s.backupsVerify))
	mux.HandleFunc("POST /api/backups/{name}/restore", s.need(auth.PermBackupManage, s.backupsRestore))
	mux.HandleFunc("GET /api/system", s.need(auth.PermView, s.systemGet))
	mux.HandleFunc("GET /api/traffic/history", s.need(auth.PermView, s.trafficHistory))
	mux.HandleFunc("GET /api/system/interfaces/history", s.need(auth.PermView, s.ifaceHistory))
	mux.HandleFunc("GET /api/status", s.need(auth.PermView, s.status))
	mux.HandleFunc("GET /api/version", s.need(auth.PermView, s.versionGet))
	mux.HandleFunc("POST /api/update", s.need(auth.PermUpdateManage, s.updateStart))
	mux.HandleFunc("GET /api/update/plan", s.need(auth.PermUpdateManage, s.updatePlan))
	mux.HandleFunc("GET /api/update/job", s.need(auth.PermView, s.updateJob))
	mux.HandleFunc("POST /api/components/{id}/{action}", s.need(auth.PermComponentsCtl, s.control))
	mux.HandleFunc("POST /api/suricata/reload", s.need(auth.PermComponentsCtl, s.reloadSuricata))
	mux.HandleFunc("GET /api/config", s.need(auth.PermConfigsEdit, s.configList))
	mux.HandleFunc("GET /api/config/{name}", s.need(auth.PermConfigsEdit, s.configGet))
	mux.HandleFunc("PUT /api/config/{name}", s.need(auth.PermConfigsEdit, s.configPut))
	mux.HandleFunc("POST /api/config/{name}/check", s.need(auth.PermConfigsEdit, s.configCheck))
	mux.HandleFunc("POST /api/config/{name}/revert", s.need(auth.PermConfigsEdit, s.configRevert))
	mux.HandleFunc("GET /api/rules/sources", s.need(auth.PermView, s.rulesSources))
	mux.HandleFunc("POST /api/rules/sources", s.need(auth.PermRulesEdit, s.rulesSourceChange))
	mux.HandleFunc("POST /api/rules/update", s.need(auth.PermRulesEdit, s.rulesUpdate))
	mux.HandleFunc("GET /api/rules/search", s.need(auth.PermView, s.rulesSearch))
	mux.HandleFunc("POST /api/rules/groups/{group}/{action}", s.need(auth.PermRulesEdit, s.rulesGroup))
	mux.HandleFunc("POST /api/rules/sid/{sid}/{action}", s.need(auth.PermRulesEdit, s.rulesSID))
	mux.HandleFunc("GET /api/rules/stats", s.need(auth.PermView, s.rulesStats))
	mux.HandleFunc("GET /api/rules/history", s.need(auth.PermView, s.rulesHistory))
	mux.HandleFunc("GET /api/rules/describe", s.need(auth.PermView, s.rulesDescribe))
	mux.HandleFunc("GET /api/rules/find", s.need(auth.PermView, s.rulesFind))
	mux.HandleFunc("GET /api/rules/keywords", s.need(auth.PermView, s.rulesKeywords))
	mux.HandleFunc("GET /api/rules/facets", s.need(auth.PermView, s.rulesFacets))
	mux.HandleFunc("POST /api/rules/local/check", s.need(auth.PermRulesEdit, s.rulesLocalCheck))
	mux.HandleFunc("GET /api/config/{name}/history", s.need(auth.PermConfigsEdit, s.configHistory))
	mux.HandleFunc("GET /api/config/{name}/history/{id}", s.need(auth.PermConfigsEdit, s.configVersion))
	mux.HandleFunc("GET /api/exceptions/suppressed", s.need(auth.PermRulesEdit, s.exceptionsSuppressed))
	mux.HandleFunc("POST /api/exceptions/preview", s.need(auth.PermRulesEdit, s.exceptionsAdd))
	mux.HandleFunc("GET /api/exceptions", s.need(auth.PermView, s.exceptionsList))
	mux.HandleFunc("POST /api/exceptions", s.need(auth.PermRulesEdit, s.exceptionsAdd))
	mux.HandleFunc("POST /api/exceptions/remove", s.need(auth.PermRulesEdit, s.exceptionsRemove))
	mux.HandleFunc("GET /api/ips/{kind}", s.need(auth.PermView, s.hostList))
	mux.HandleFunc("POST /api/ips/{kind}", s.need(auth.PermRulesEdit, s.hostAdd))
	mux.HandleFunc("POST /api/ips/{kind}/remove", s.need(auth.PermRulesEdit, s.hostRemove))
	mux.HandleFunc("GET /metrics", s.metricsExport)
	mux.HandleFunc("GET /api/metrics", s.need(auth.PermView, s.metricsSeries))
	mux.HandleFunc("GET /api/tests/history", s.need(auth.PermView, s.testData))
	mux.HandleFunc("GET /api/tests/custom", s.need(auth.PermTestsRun, s.testData))
	mux.HandleFunc("POST /api/tests/custom", s.need(auth.PermTestsRun, s.testData))
	mux.HandleFunc("DELETE /api/tests/custom/{id}", s.need(auth.PermTestsRun, s.testData))
	mux.HandleFunc("POST /api/tests/{which}", s.need(auth.PermTestsRun, s.testsRun))
	mux.HandleFunc("GET /api/tests/last", s.need(auth.PermView, s.testsLast))
	mux.HandleFunc("GET /api/alerts", s.need(auth.PermView, s.alertsList))
	mux.HandleFunc("GET /api/iface", s.need(auth.PermView, s.ifaceList))
	mux.HandleFunc("POST /api/iface/{action}", s.need(auth.PermSettingsEdit, s.ifaceChange))
	mux.HandleFunc("GET /api/settings", s.need(auth.PermView, s.settingsList))
	mux.HandleFunc("POST /api/settings/check", s.need(auth.PermSettingsEdit, s.settingsCheck))
	mux.HandleFunc("POST /api/settings/apply", s.need(auth.PermSettingsEdit, s.settingsApply))
	mux.HandleFunc("PUT /api/settings/secret/{key}", s.need(auth.PermSettingsEdit, s.settingsSecret))
	mux.HandleFunc("GET /api/settings/job", s.need(auth.PermView, s.settingsJob))
	mux.HandleFunc("GET /api/settings/profiles", s.need(auth.PermView, s.profilesList))
	mux.HandleFunc("GET /api/settings/profiles/{name}", s.need(auth.PermView, s.profileShow))
	mux.HandleFunc("PUT /api/settings/profiles/{name}", s.need(auth.PermSettingsEdit, s.profileSave))
	mux.HandleFunc("DELETE /api/settings/profiles/{name}", s.need(auth.PermSettingsEdit, s.profileDelete))
	mux.HandleFunc("GET /api/mode", s.need(auth.PermView, s.modeGet))
	mux.HandleFunc("POST /api/mode", s.need(auth.PermIPSManage, s.modeSet))
	mux.HandleFunc("POST /api/mode/confirm", s.need(auth.PermIPSManage, s.modeConfirm))
	mux.HandleFunc("GET /api/ips", s.need(auth.PermView, s.ipsStatus))
	mux.HandleFunc("GET /api/security/sessions", s.need(auth.PermView, s.securitySessions))
	mux.HandleFunc("DELETE /api/security/sessions/{handle}", s.need(auth.PermView, s.securitySessionEnd))
	mux.HandleFunc("POST /api/security/sessions/revoke-others", s.need(auth.PermView, s.securitySessionsOthers))
	mux.HandleFunc("POST /api/security/sessions/revoke-all", s.need(auth.PermUsersManage, s.securitySessionsAll))
	mux.HandleFunc("GET /api/security/tokens", s.need(auth.PermView, s.securityTokens))
	mux.HandleFunc("POST /api/security/tokens", s.need(auth.PermView, s.securityTokenCreate))
	mux.HandleFunc("DELETE /api/security/tokens/{id}", s.need(auth.PermView, s.securityTokenRevoke))
	mux.HandleFunc("GET /api/security/logins", s.need(auth.PermView, s.securityLogins))
	mux.HandleFunc("GET /api/security/check", s.need(auth.PermAuditView, s.securityCheck))
	mux.HandleFunc("GET /api/behaviour", s.need(auth.PermView, s.behaviourReport))
	mux.HandleFunc("GET /api/alert-center", s.need(auth.PermView, s.alertCenterList))
	mux.HandleFunc("GET /api/alert-center/deliveries", s.need(auth.PermView, s.alertDeliveries))
	mux.HandleFunc("POST /api/alert-center/test", s.need(auth.PermSettingsEdit, s.alertTest))
	mux.HandleFunc("GET /api/alert-center/history", s.need(auth.PermView, s.alertCenterHistory))
	mux.HandleFunc("POST /api/alert-center", s.need(auth.PermEventsAck, s.alertCenterAct))
	mux.HandleFunc("POST /api/ips/test", s.need(auth.PermTestsRun, s.ipsTest))
	mux.HandleFunc("GET /api/pcap", s.need(auth.PermView, s.packetStatus))
	mux.HandleFunc("POST /api/pcap", s.need(auth.PermPacketDownload, s.packetDownload))
	mux.HandleFunc("POST /api/pcap/analyze", s.need(auth.PermTestsRun, s.pcapAnalyze))
	mux.HandleFunc("GET /api/history/report", s.need(auth.PermView, s.historyReport))
	mux.HandleFunc("GET /api/history/devices", s.need(auth.PermView, s.historyDevices))
	mux.HandleFunc("GET /api/network", s.need(auth.PermView, s.networkReport))
	mux.HandleFunc("PUT /api/network/tags", s.need(auth.PermAssetsEdit, s.assetTags))
	for _, path := range []string{"/api/network/monitors", "/api/network/devices"} {
		mux.HandleFunc("GET "+path, s.need(auth.PermView, s.targets))
		mux.HandleFunc("PUT "+path, s.need(auth.PermUsersManage, s.targets))
		mux.HandleFunc("DELETE "+path, s.need(auth.PermUsersManage, s.targets))
	}
	mux.HandleFunc("GET /api/flow-store", s.need(auth.PermView, s.storeInfo))
	mux.HandleFunc("GET /api/flow-store/events", s.need(auth.PermView, s.storedEvents))
	mux.HandleFunc("GET /api/flow-store/traffic", s.need(auth.PermView, s.trafficReport))
	mux.HandleFunc("GET /api/eve", s.need(auth.PermView, s.eveList))
	mux.HandleFunc("GET /api/eve/stream", s.need(auth.PermView, s.eveStream))
	mux.HandleFunc("GET /api/logs/{id}", s.need(auth.PermView, s.logs))
	mux.HandleFunc("GET /api/diagnose/{id}", s.need(auth.PermView, s.diagnose))
	mux.HandleFunc("GET /api/logs/{id}/stream", s.need(auth.PermView, s.logStream))
	// Every other /api path answers 401 without a session, so the API
	// does not reveal which paths exist.
	mux.HandleFunc("/api/", s.authed(func(w http.ResponseWriter, _ *http.Request) {
		writeError(w, http.StatusNotFound, "no such method")
	}))
	if cfg.Web != nil {
		mux.HandleFunc("GET /rules/templates.json", s.ruleTemplates)
		mux.Handle("/", static(http.FileServerFS(cfg.Web)))
	}
	return s.guard(s.audited(mux))
}

// static serves the embedded site for GET and HEAD only. It is registered
// for every method because "GET /" conflicts with the "/api/" catch-all.
func static(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			w.Header().Set("Allow", "GET, HEAD")
			writeError(w, http.StatusMethodNotAllowed, "method not supported")
			return
		}
		if strings.HasSuffix(r.URL.Path, ".woff2") {
			// The mime table of the host may lack woff2, and the fonts only
			// change with a new version of the panel.
			w.Header().Set("Content-Type", "font/woff2")
			w.Header().Set("Cache-Control", "public, max-age=86400")
		} else {
			w.Header().Set("Cache-Control", "no-cache")
		}
		next.ServeHTTP(w, r)
	})
}

// guard applies the address policy to every request, static files included.
func (s *server) guard(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if s.cfg.Monitor != nil && strings.HasPrefix(r.URL.Path, "/api/") {
			start := time.Now()
			defer func() { s.cfg.Monitor.Latency(time.Since(start)) }()
		}
		h := w.Header()
		h.Set("Content-Security-Policy", "default-src 'self'; img-src 'self' data:; base-uri 'none'; form-action 'self'; frame-ancestors 'none'")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Referrer-Policy", "no-referrer")
		if strings.HasPrefix(r.URL.Path, "/api/") {
			h.Set("Cache-Control", "no-store")
		}

		peer, client, err := s.cfg.Policy.ClientIP(r.RemoteAddr, r.Header.Values("X-Forwarded-For"))
		if err != nil || !s.cfg.Policy.Allowed(peer, client) {
			writeError(w, http.StatusForbidden, "access from this address is forbidden")
			return
		}
		ctx := context.WithValue(r.Context(), ctxKey{}, origin{peer: peer, client: client})
		next.ServeHTTP(w, r.WithContext(ctx))
	})
}

// authed requires a live session and, for methods that change state, the
// session's CSRF token in X-CSRF-Token.
func (s *server) authed(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if h := r.Header.Get("Authorization"); h != "" {
			s.bearer(next, w, r, h)
			return
		}
		var csrf string
		var user auth.User
		ok := false
		if c, err := r.Cookie(sessionCookie); err == nil {
			csrf, ok = s.sessions.Get(c.Value)
			if ok {
				// The account is read on every request: a user who was
				// disabled, removed or given another role by `dpistack
				// users` is cut off at once.
				name, _ := s.sessions.Who(c.Value)
				found := false
				var err error
				user, found, err = s.users.Find(name)
				// With the second factor required, a session of an account
				// that has none is not valid: it ends here and the person
				// signs in again, which asks them to set it up.
				if err != nil || !found || s.mustSetUp2FA(user) {
					s.sessions.Delete(c.Value)
					ok = false
				}
			}
		}
		if !ok {
			writeError(w, http.StatusUnauthorized, "sign-in required")
			return
		}
		if act := actorOf(r); act != nil {
			act.user = user.Name
		}
		r = r.WithContext(context.WithValue(r.Context(), principalKey{}, principal{user: user}))
		switch r.Method {
		case http.MethodGet, http.MethodHead, http.MethodOptions:
		default:
			if subtle.ConstantTimeCompare([]byte(r.Header.Get("X-CSRF-Token")), []byte(csrf)) != 1 {
				writeError(w, http.StatusForbidden, "wrong CSRF token")
				return
			}
		}
		next(w, r)
	}
}

func (s *server) login(w http.ResponseWriter, r *http.Request) {
	o := r.Context().Value(ctxKey{}).(origin)

	// The attempt is counted before anything is read or checked.
	if ok, wait := s.limiter.Attempt(o.client); !ok {
		w.Header().Set("Retry-After", strconv.Itoa(int(wait.Seconds())+1))
		log.Printf("login: too many attempts from %s", o.client)
		writeError(w, http.StatusTooManyRequests, "too many sign-in attempts, try again later")
		return
	}

	if mt, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type")); mt != "application/json" {
		writeError(w, http.StatusUnsupportedMediaType, "Content-Type: application/json is required")
		return
	}
	var body struct {
		Username string `json:"username"`
		Password string `json:"password"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "bad request")
		return
	}

	if body.Username == "" {
		body.Username = auth.DefaultLoginUsername
	}
	auditUser(r, body.Username)
	if locked, wait := s.lockout.Locked(body.Username); locked {
		w.Header().Set("Retry-After", strconv.Itoa(int(wait.Seconds())+1))
		auditDetail(r, "account locked")
		log.Printf("login: account %s is locked, from %s", body.Username, o.client)
		writeError(w, http.StatusTooManyRequests, "too many failed sign-ins for this account, try again later or ask an administrator to unlock it")
		return
	}
	user, good, err := s.users.Login(body.Username, body.Password)
	switch {
	case errors.Is(err, auth.ErrNoUsers):
		writeError(w, http.StatusInternalServerError, "the panel password is not set: set it with the \"Panel password\" item of the dpistack command")
		return
	case errors.Is(err, auth.ErrHashTooHeavy):
		writeError(w, http.StatusInternalServerError, "the password hash needs more memory than the panel has: set the password again with the \"Panel password\" item of the dpistack command")
		return
	case err != nil:
		log.Printf("login: %v", err)
		writeError(w, http.StatusInternalServerError, "could not check the password: the password file is damaged or unreadable")
		return
	case !good:
		log.Printf("login: wrong user name or password from %s", o.client)
		if s.lockout.Fail(body.Username) {
			auditDetail(r, "wrong password, account locked")
		}
		writeError(w, http.StatusUnauthorized, "wrong user name or password")
		return
	}

	s.limiter.Reset(o.client)
	if s.mustSetUp2FA(user) {
		// The password was right but the settings ask for a second factor:
		// a ticket that can only be used to set one up, no session.
		auditDetail(r, "password ok, second factor setup needed")
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":                  false,
			"totp_enrol_required": true,
			"ticket":              s.totp.enrol.Create(user.Name, o.client.String()),
		})
		return
	}
	if hasTOTP(user) {
		// The password was right; the session waits for the second factor.
		auditDetail(r, "password ok, second factor needed")
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":            false,
			"totp_required": true,
			"ticket":        s.totp.tickets.Create(user.Name, o.client.String()),
		})
		return
	}
	s.lockout.Reset(user.Name)
	id, csrf := s.sessions.CreateMeta(user.Name, o.client.String(), r.UserAgent())
	secure := r.TLS != nil || (o.peer.IsLoopback() && r.Header.Get("X-Forwarded-Proto") == "https")
	setCookie(w, sessionCookie, id, true, secure)
	setCookie(w, csrfCookie, csrf, false, secure)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *server) logout(w http.ResponseWriter, r *http.Request) {
	if c, err := r.Cookie(sessionCookie); err == nil {
		s.sessions.Delete(c.Value)
	}
	for _, name := range []string{sessionCookie, csrfCookie} {
		http.SetCookie(w, &http.Cookie{Name: name, Value: "", Path: "/", MaxAge: -1, SameSite: http.SameSiteStrictMode})
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func setCookie(w http.ResponseWriter, name, value string, httpOnly, secure bool) {
	http.SetCookie(w, &http.Cookie{
		Name:     name,
		Value:    value,
		Path:     "/",
		MaxAge:   int(sessionTTL.Seconds()),
		HttpOnly: httpOnly,
		Secure:   secure,
		SameSite: http.SameSiteStrictMode,
	})
}

type statusResponse struct {
	Components []ctl.Component `json:"components"`
	NDPIPlugin string          `json:"ndpi_plugin"`
	Health     *health.Report  `json:"health"`
}

// status merges `ctl status` with health.json. Health is null until the
// watchdog has written its first report.
func (s *server) status(w http.ResponseWriter, r *http.Request) {
	st, err := s.cfg.Ctl.Status(r.Context())
	if err != nil {
		detail := strings.TrimPrefix(err.Error(), ctl.ErrUnavailable.Error()+": ")
		writeError(w, http.StatusBadGateway, "dpistack is unavailable: "+detail)
		return
	}
	rep, err := health.Read(s.cfg.HealthFile)
	if err != nil {
		writeError(w, http.StatusBadGateway, "could not read health.json: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, statusResponse{Components: st.Components, NDPIPlugin: st.NDPIPlugin, Health: rep})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(code)
	if err := json.NewEncoder(w).Encode(v); err != nil {
		log.Printf("write response: %v", err)
	}
}

func writeError(w http.ResponseWriter, code int, text string) {
	writeJSON(w, code, map[string]string{"error": text})
}
