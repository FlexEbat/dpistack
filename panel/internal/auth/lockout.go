package auth

import (
	"sync"
	"time"
)

// maxLockoutNames caps how many distinct names are tracked at once, so a
// stream of made-up user names cannot grow the table without end.
const maxLockoutNames = 2048

// Lockout counts wrong passwords and wrong second-factor codes per account
// name, whatever the address. The address limiter stops one source; this
// stops a guess that is spread over many addresses. A name is counted whether
// or not the account exists, so the answer does not tell the two apart.
type Lockout struct {
	mu     sync.Mutex
	fails  map[string][]time.Time
	max    int
	window time.Duration
	now    func() time.Time
}

// NewLockout locks a name for window after max failures inside that window.
func NewLockout(max int, window time.Duration, now func() time.Time) *Lockout {
	if now == nil {
		now = time.Now
	}
	return &Lockout{fails: map[string][]time.Time{}, max: max, window: window, now: now}
}

// recent returns the failures of name that are still inside the window.
// The caller holds the lock.
func (l *Lockout) recent(name string) []time.Time {
	now := l.now()
	kept := l.fails[name][:0]
	for _, t := range l.fails[name] {
		if now.Sub(t) < l.window {
			kept = append(kept, t)
		}
	}
	if len(kept) == 0 {
		delete(l.fails, name)
		return nil
	}
	l.fails[name] = kept
	return kept
}

// Locked says whether name is locked now and for how long.
func (l *Lockout) Locked(name string) (bool, time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()
	k := l.recent(name)
	if len(k) < l.max {
		return false, 0
	}
	return true, k[0].Add(l.window).Sub(l.now())
}

// Fail records a failure and says whether the name is locked by it.
// While a name is locked, further failures are not counted, so the lock ends
// on its own and a stream of guesses cannot keep it shut for ever.
func (l *Lockout) Fail(name string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	k := l.recent(name)
	if len(k) >= l.max {
		return true
	}
	if k == nil && len(l.fails) >= maxLockoutNames {
		for n := range l.fails {
			l.recent(n)
		}
		if len(l.fails) >= maxLockoutNames {
			return false
		}
	}
	l.fails[name] = append(k, l.now())
	return len(l.fails[name]) >= l.max
}

// Reset forgets the failures of name: a right sign-in, or a manager's unlock.
func (l *Lockout) Reset(name string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	delete(l.fails, name)
}

// Until returns when the lock of name ends, and false when it is not locked.
func (l *Lockout) Until(name string) (time.Time, bool) {
	locked, wait := l.Locked(name)
	if !locked {
		return time.Time{}, false
	}
	return l.now().Add(wait), true
}
