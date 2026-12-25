package api

import (
	"sync"
	"time"

	"github.com/acascioli/porchlight/server/internal/store"
)

// A phone with the map open makes about ten requests a minute, and up to 45 while
// it pairs or waits for an answer.
const (
	limitBurst  = 120
	limitRefill = time.Second
)

// limiter gives each known phone an allowance that refills with time. It stays
// in memory, and only phones with a valid token enter it: it cannot grow.
type limiter struct {
	mu     sync.Mutex
	phones map[store.ID]allowance
}

type allowance struct {
	// spent is the time needed to refill what was used, counted from at.
	spent time.Duration
	at    time.Time
}

func (l *limiter) allow(id store.ID, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	a := l.phones[id]
	// The clock of the machine can be set back: time then counts from here.
	if passed := now.Sub(a.at); passed > 0 {
		a.spent = max(0, a.spent-passed)
	}
	a.at = now
	allowed := a.spent+limitRefill <= limitBurst*limitRefill
	if allowed {
		a.spent += limitRefill
	}
	l.phones[id] = a
	return allowed
}
