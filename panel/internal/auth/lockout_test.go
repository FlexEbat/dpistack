package auth

import (
	"fmt"
	"testing"
	"time"
)

func TestLockoutLocksAfterMaxAndEndsOnItsOwn(t *testing.T) {
	now := time.Date(2026, 12, 8, 10, 0, 0, 0, time.UTC)
	l := NewLockout(3, 10*time.Minute, func() time.Time { return now })
	for i := 0; i < 2; i++ {
		if l.Fail("ann") {
			t.Fatalf("locked after %d failures, want 3", i+1)
		}
		now = now.Add(time.Minute)
	}
	if locked, _ := l.Locked("ann"); locked {
		t.Fatal("locked with 2 failures")
	}
	if !l.Fail("ann") {
		t.Fatal("the third failure did not lock")
	}
	locked, wait := l.Locked("ann")
	if !locked || wait != 8*time.Minute {
		t.Fatalf("locked=%v wait=%v, want true and 8m (the first failure leaves the window)", locked, wait)
	}
	if locked, _ := l.Locked("bob"); locked {
		t.Fatal("a lock on ann reached bob")
	}
	now = now.Add(8*time.Minute + time.Second)
	if locked, _ := l.Locked("ann"); locked {
		t.Fatal("the lock did not end when the first failure left the window")
	}
}

func TestLockoutDoesNotCountWhileLockedSoItCannotBeKeptShut(t *testing.T) {
	now := time.Date(2026, 12, 8, 10, 0, 0, 0, time.UTC)
	l := NewLockout(2, 5*time.Minute, func() time.Time { return now })
	l.Fail("ann")
	l.Fail("ann")
	for i := 0; i < 50; i++ {
		now = now.Add(5 * time.Second)
		l.Fail("ann")
	}
	now = now.Add(5 * time.Minute)
	if locked, _ := l.Locked("ann"); locked {
		t.Fatal("guesses during the lock extended it")
	}
}

func TestLockoutResetAndUntil(t *testing.T) {
	now := time.Date(2026, 12, 8, 10, 0, 0, 0, time.UTC)
	l := NewLockout(1, time.Hour, func() time.Time { return now })
	l.Fail("ann")
	until, ok := l.Until("ann")
	if !ok || !until.Equal(now.Add(time.Hour)) {
		t.Fatalf("until=%v ok=%v", until, ok)
	}
	l.Reset("ann")
	if _, ok := l.Until("ann"); ok {
		t.Fatal("still locked after Reset")
	}
}

func TestLockoutTableIsBounded(t *testing.T) {
	now := time.Date(2026, 12, 8, 10, 0, 0, 0, time.UTC)
	l := NewLockout(5, time.Hour, func() time.Time { return now })
	for i := 0; i < maxLockoutNames+500; i++ {
		l.Fail(fmt.Sprintf("n%d", i))
	}
	if n := len(l.fails); n > maxLockoutNames {
		t.Fatalf("%d names tracked, cap is %d", n, maxLockoutNames)
	}
	now = now.Add(2 * time.Hour)
	l.Fail("fresh")
	if len(l.fails) != 1 {
		t.Fatalf("old names were not dropped: %d", len(l.fails))
	}
}
