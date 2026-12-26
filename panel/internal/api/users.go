package api

import (
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/FlexEbat/dpistack/panel/internal/auth"
	"github.com/FlexEbat/dpistack/panel/internal/prefs"
)

var userName = regexp.MustCompile(`^[a-z][a-z0-9_.-]{1,31}$`)

var userRoles = []string{"viewer", "analyst", "operator", "admin", "custom"}

const (
	minPassword = 8
	maxPassword = 256
)

// principal is who a request belongs to, set by authed.
// principal is who a request acts as. token is the id of the API token when it
// came with one, and "" for a session.
type principal struct {
	user  auth.User
	token string
}

type principalKey struct{}

func who(r *http.Request) auth.User {
	p, _ := r.Context().Value(principalKey{}).(principal)
	return p.user
}

// need is authed plus a permission: 403 {"error":"forbidden"} without it.
func (s *server) need(perm string, next http.HandlerFunc) http.HandlerFunc {
	return s.authed(func(w http.ResponseWriter, r *http.Request) {
		if !who(r).Has(perm) {
			writeJSON(w, http.StatusForbidden, map[string]string{"error": "forbidden", "permission": perm})
			return
		}
		next(w, r)
	})
}

type userView struct {
	AI       bool     `json:"ai,omitempty"`
	Name     string   `json:"name"`
	Role     string   `json:"role"`
	Perms    []string `json:"perms"`
	Disabled bool     `json:"disabled"`
	Created  string   `json:"created,omitempty"`
	// TwoFactor says whether the account has a second factor; never what it is.
	TwoFactor bool `json:"two_factor"`
	// LockedUntil is set while too many wrong passwords or codes keep the
	// account from signing in (RFC 3339, UTC); a manager can unlock it.
	LockedUntil string `json:"locked_until,omitempty"`
	// TwoFactorRequired is set on /api/me only: the settings require every
	// account to have a second factor, so it cannot be turned off.
	TwoFactorRequired bool `json:"two_factor_required,omitempty"`
	// TwoFactorGraceUntil is set on /api/me only, while the account may still
	// sign in without the second factor the settings require: when that ends.
	TwoFactorGraceUntil string `json:"two_factor_grace_until,omitempty"`
}

func viewOf(u auth.User) userView {
	return userView{Name: u.Name, Role: u.Role, Perms: u.Effective(), Disabled: u.Disabled, Created: u.Created, TwoFactor: hasTOTP(u)}
}

// me handles GET /api/me.
func (s *server) me(w http.ResponseWriter, r *http.Request) {
	v := viewOf(who(r))
	v.AI = !s.cfg.DisableAI && who(r).Has(auth.PermAI)
	v.TwoFactorRequired = s.requires2FA(who(r))
	if end, ok := s.graceEnd(who(r)); ok {
		v.TwoFactorGraceUntil = end.UTC().Format(time.RFC3339)
	}
	writeJSON(w, http.StatusOK, v)
}

// usersList handles GET /api/users: never a hash.
func (s *server) usersList(w http.ResponseWriter, r *http.Request) {
	list, err := s.users.List()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "could not read the users")
		return
	}
	out := make([]userView, 0, len(list))
	for _, u := range list {
		v := viewOf(u)
		if until, locked := s.lockout.Until(u.Name); locked {
			v.LockedUntil = until.UTC().Format(time.RFC3339)
		}
		out = append(out, v)
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"users": out, "roles": userRoles, "permissions": auth.AllPerms,
	})
}

type userBody struct {
	Name     string   `json:"name"`
	Role     string   `json:"role"`
	Perms    []string `json:"perms"`
	Password string   `json:"password"`
	Disabled *bool    `json:"disabled"`
}

func decodeUser(w http.ResponseWriter, r *http.Request) (userBody, bool) {
	var b userBody
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody)).Decode(&b); err != nil {
		writeError(w, http.StatusBadRequest, "bad request")
		return b, false
	}
	return b, true
}

func checkRole(w http.ResponseWriter, b userBody) bool {
	if !slices.Contains(userRoles, b.Role) {
		writeError(w, http.StatusBadRequest, "the role is one of: "+strings.Join(userRoles, ", "))
		return false
	}
	if b.Role == "custom" {
		if len(b.Perms) == 0 {
			writeError(w, http.StatusBadRequest, "the role custom needs a list of permissions")
			return false
		}
		for _, p := range b.Perms {
			if !slices.Contains(auth.AllPerms, p) {
				writeError(w, http.StatusBadRequest, "unknown permission: "+p)
				return false
			}
		}
	}
	return true
}

func checkPassword(w http.ResponseWriter, pw string) bool {
	n := utf8.RuneCountInString(pw)
	// The length in bytes is held to what Verify takes: 256 characters of
	// Chinese are 768 bytes, and an account whose password cannot be checked
	// at sign-in is locked out for good.
	if n < minPassword || n > maxPassword || len(pw) > auth.MaxPasswordBytes || strings.ContainsAny(pw, "\r\n") {
		writeError(w, http.StatusBadRequest, "the password has 8 to 256 characters (at most 512 bytes) and one line")
		return false
	}
	return true
}

// usersCreate handles POST /api/users.
func (s *server) usersCreate(w http.ResponseWriter, r *http.Request) {
	b, ok := decodeUser(w, r)
	if !ok {
		return
	}
	if !userName.MatchString(b.Name) {
		writeError(w, http.StatusBadRequest, "the name has 2 to 32 characters: a letter first, then letters, digits, dot, hyphen or underscore (lower case)")
		return
	}
	if !checkRole(w, b) || !checkPassword(w, b.Password) {
		return
	}
	auditDetail(r, "user="+b.Name+" role="+b.Role)
	if _, err := s.cfg.Ctl.UsersAdd(r.Context(), b.Name, b.Role, b.Perms, b.Password); err != nil {
		ctlError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]bool{"ok": true})
}

// usersChange handles PUT /api/users/{name}: a role, a password and the
// disabled flag, whichever are in the body.
func (s *server) usersChange(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	if !userName.MatchString(name) {
		writeError(w, http.StatusBadRequest, "bad user name")
		return
	}
	b, ok := decodeUser(w, r)
	if !ok {
		return
	}
	self := who(r).Name == name
	if self && b.Disabled != nil && *b.Disabled {
		writeError(w, http.StatusConflict, "you cannot disable your own account")
		return
	}
	if b.Role != "" && !checkRole(w, b) {
		return
	}
	if b.Password != "" && !checkPassword(w, b.Password) {
		return
	}
	if b.Role == "" && b.Password == "" && b.Disabled == nil {
		writeError(w, http.StatusBadRequest, "nothing to change")
		return
	}
	auditDetail(r, "user="+name+auditChanges(b))
	// A new role is applied first: the last-manager guard of dpistack refuses
	// it before anything else is touched.
	if b.Role != "" {
		if _, err := s.cfg.Ctl.UsersRole(r.Context(), name, b.Role, b.Perms); err != nil {
			ctlError(w, err)
			return
		}
	}
	if b.Password != "" {
		if _, err := s.cfg.Ctl.UsersPasswd(r.Context(), name, b.Password); err != nil {
			ctlError(w, err)
			return
		}
	}
	if b.Disabled != nil {
		action := "enable"
		if *b.Disabled {
			action = "disable"
		}
		if _, err := s.cfg.Ctl.UsersState(r.Context(), action, name); err != nil {
			ctlError(w, err)
			return
		}
	}
	s.sessions.DeleteUser(name)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// usersDelete handles DELETE /api/users/{name}.
func (s *server) usersDelete(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	if !userName.MatchString(name) {
		writeError(w, http.StatusBadRequest, "bad user name")
		return
	}
	if who(r).Name == name {
		writeError(w, http.StatusConflict, "you cannot remove your own account")
		return
	}
	auditDetail(r, "user="+name)
	if _, err := s.cfg.Ctl.UsersState(r.Context(), "remove", name); err != nil {
		ctlError(w, err)
		return
	}
	s.sessions.DeleteUser(name)
	s.prefs.Forget(name)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// mePassword handles POST /api/me/password: a user changes their own
// password with the current one; the sessions of the user end.
func (s *server) mePassword(w http.ResponseWriter, r *http.Request) {
	var b struct {
		Current string `json:"current"`
		New     string `json:"new"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody)).Decode(&b); err != nil {
		writeError(w, http.StatusBadRequest, "bad request")
		return
	}
	if !checkPassword(w, b.New) {
		return
	}
	me := who(r)
	// A stolen session must not become a way to guess the password: the
	// wrong ones count against the account like a wrong sign-in does.
	if locked, wait := s.lockout.Locked(me.Name); locked {
		w.Header().Set("Retry-After", strconv.Itoa(int(wait.Seconds())+1))
		writeError(w, http.StatusTooManyRequests, "too many wrong passwords for this account, try again later or ask an administrator to unlock it")
		return
	}
	if _, good, err := s.users.Login(me.Name, b.Current); err != nil || !good {
		if s.lockout.Fail(me.Name) {
			auditDetail(r, "wrong current password, account locked")
		}
		writeError(w, http.StatusForbidden, "the current password is wrong")
		return
	}
	s.lockout.Reset(me.Name)
	if _, err := s.cfg.Ctl.UsersPasswd(r.Context(), me.Name, b.New); err != nil {
		ctlError(w, err)
		return
	}
	s.sessions.DeleteUser(me.Name)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// auditChanges names what a change touches, never the new password.
func auditChanges(b userBody) string {
	var s string
	if b.Role != "" {
		s += " role=" + b.Role
	}
	if b.Password != "" {
		s += " password=changed"
	}
	if b.Disabled != nil {
		s += " disabled=" + strconv.FormatBool(*b.Disabled)
	}
	return s
}

// usersUnlock handles POST /api/users/{name}/unlock: a manager clears the
// lock that wrong passwords put on an account, without waiting for it to end.
func (s *server) usersUnlock(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	if !userName.MatchString(name) {
		writeError(w, http.StatusBadRequest, "bad user name")
		return
	}
	if _, locked := s.lockout.Until(name); !locked {
		writeError(w, http.StatusConflict, "the account is not locked")
		return
	}
	s.lockout.Reset(name)
	auditDetail(r, "user="+name+" unlocked")
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// mePrefsGet handles GET /api/me/prefs: the preferences kept for the user.
func (s *server) mePrefsGet(w http.ResponseWriter, r *http.Request) {
	if !sessionOnly(w, r) {
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"prefs": s.prefs.Get(who(r).Name)})
}

// mePrefsPut handles PUT /api/me/prefs with {"theme":"dark",...}: only the
// keys that are sent change, and "" removes one. Unknown keys and values are
// refused, so the answer to a screen of an older version is an error, not a
// file that fills with whatever it sent.
func (s *server) mePrefsPut(w http.ResponseWriter, r *http.Request) {
	if !sessionOnly(w, r) {
		return
	}
	var changes map[string]string
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&changes); err != nil || len(changes) == 0 {
		writeError(w, http.StatusBadRequest, `the body is {"theme":"light|dark|system","lang":"en|ru","system_box":"0|1","geo":"off|country|owner|full","tips":"0|1","tour":"done","range":"screen|1h|6h|24h|7d","start":"a screen","metrics_suricata":"0|1","metrics_pipeline":"0|1","metrics_traffic":"0|1","metrics_alerts":"0|1"}, "" removes a key`)
		return
	}
	if err := s.prefs.Set(who(r).Name, changes); err != nil {
		if errors.Is(err, prefs.ErrBad) {
			writeError(w, http.StatusBadRequest, "a preference is refused: unknown key or value")
			return
		}
		log.Printf("prefs: %v", err)
		writeError(w, http.StatusInternalServerError, "the preferences could not be saved")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"prefs": s.prefs.Get(who(r).Name)})
}
