package store

import (
	"bytes"
	"database/sql"
	"path/filepath"
	"testing"
	"time"
)

func (f *fixture) ask(from, to ID, kind Ask) Reservation {
	f.Helper()
	r, err := f.Reserve(from, to, kind)
	f.ok(err)
	return r
}

func TestAPhoneIsAskedOnlyEverySoOften(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	c := f.device()
	f.share(b, c)
	token := random(32)
	f.ok(f.SetWake(b, token, true))

	if r := f.ask(a, b, Wake); !bytes.Equal(r.Token, token) {
		t.Fatal("wrong token")
	}
	f.clock.advance(WakeGap - time.Second)
	_, err := f.Reserve(a, b, Wake)
	f.want(err, ErrRecent)
	_, err = f.Reserve(c, b, Wake)
	f.want(err, ErrRecent)
	// The visible one has its own time.
	f.ask(c, b, Alert)
	_, err = f.Reserve(a, b, Alert)
	f.want(err, ErrRecent)
	// Sending the token again, as the app does at every opening, changes nothing.
	f.ok(f.SetWake(b, token, true))
	_, err = f.Reserve(a, b, Wake)
	f.want(err, ErrRecent)

	recent, err := f.Reserve(a, b, Wake)
	f.want(err, ErrRecent)
	if passed := f.clock.read().Sub(recent.Asked); passed != WakeGap-time.Second {
		t.Fatalf("asked %v ago, want %v", passed, WakeGap-time.Second)
	}

	f.clock.advance(time.Second)
	f.ask(a, b, Wake)
	_, err = f.Reserve(a, b, Alert)
	f.want(err, ErrRecent)
	f.clock.advance(AlertGap)
	f.ask(a, b, Alert)
}

func TestWhoCannotBeAsked(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	stranger := f.device()
	_, err := f.Reserve(a, b, Wake)
	f.want(err, ErrUnavailable) // no token
	f.ok(f.SetWake(b, random(32), true))
	_, err = f.Reserve(stranger, b, Wake)
	f.want(err, ErrUnavailable)
	f.ok(f.Confirm2(stranger, b))
	_, err = f.Reserve(stranger, b, Wake)
	f.want(err, ErrUnavailable) // only one side agreed

	for _, state := range []State{Paused, Blocked} {
		f.ok(f.setStatus(b, state, time.Time{}))
		_, err = f.Reserve(a, b, Wake)
		f.want(err, ErrUnavailable)
		f.ok(f.setStatus(b, Active, time.Time{}))
		f.ok(f.setStatus(a, state, time.Time{}))
		_, err = f.Reserve(a, b, Wake)
		f.want(err, ErrUnavailable)
		f.ok(f.setStatus(a, Active, time.Time{}))
	}
	f.ask(a, b, Wake)
	f.ok(f.SetWake(b, nil, false))
	f.clock.advance(WakeGap)
	_, err = f.Reserve(a, b, Wake)
	f.want(err, ErrUnavailable)
}

// Confirm2 confirms from one side only.
func (f *fixture) Confirm2(id, peer ID) error {
	_, err := f.Confirm(id, peer)
	return err
}

func TestAFailedRequestDoesNotUseTheTurn(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	f.ok(f.SetWake(b, random(32), true))
	r := f.ask(a, b, Wake)
	f.ok(f.Release(r))
	second := f.ask(a, b, Wake)

	// A release that comes late does not cancel a newer request.
	f.clock.advance(WakeGap)
	f.ask(a, b, Wake)
	f.ok(f.Release(second))
	_, err := f.Reserve(a, b, Wake)
	f.want(err, ErrRecent)
}

func TestADeadTokenIsForgottenOnlyIfStillInUse(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	f.ok(f.SetWake(b, random(32), true))
	old := f.ask(a, b, Wake)
	f.ok(f.SetWake(b, random(32), true))
	f.ok(f.ForgetWake(old))
	f.clock.advance(WakeGap)
	r := f.ask(a, b, Wake)
	f.ok(f.ForgetWake(r))
	f.clock.advance(WakeGap)
	_, err := f.Reserve(a, b, Wake)
	f.want(err, ErrUnavailable)
}

func TestATokenBelongsToThePhoneThatSentItLast(t *testing.T) {
	f := open(t)
	a, old := f.pair()
	token := random(32)
	f.ok(f.SetWake(old, token, true))
	again := f.device() // the same iPhone, with Lanternkin installed again
	f.share(a, again)
	f.ok(f.SetWake(again, token, true))
	_, err := f.Reserve(a, old, Wake)
	f.want(err, ErrUnavailable)
	f.ask(a, again, Wake)
}

func TestAClockSetBackDoesNotStopTheRequests(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	f.ok(f.SetWake(b, random(32), true))
	f.ask(a, b, Wake)
	f.clock.advance(-48 * time.Hour)
	f.ask(a, b, Wake)
}

func TestTokensLeaveWithThePhoneAndStayOutOfTheCopies(t *testing.T) {
	f := open(t)
	_, b := f.pair()
	f.ok(f.SetWake(b, random(32), true))
	copied := filepath.Join(t.TempDir(), "copy.db")
	f.ok(f.Backup(copied))
	db, err := sql.Open("sqlite", copied)
	f.ok(err)
	defer db.Close()
	var tables int
	f.ok(db.QueryRow("SELECT count(*) FROM sqlite_schema WHERE name = 'wakes'").Scan(&tables))
	if tables != 0 {
		t.Error("the copy has the tokens")
	}
	f.ok(f.DeleteDevice(b))
	var rows int
	f.ok(f.db.QueryRow("SELECT count(*) FROM wakes").Scan(&rows))
	if rows != 0 {
		t.Error("the token outlived its phone")
	}
}

// The installer puts the previous program back when the new one does not
// start: that program refuses a version it does not know.
func TestThePreviousProgramCanStillOpenTheDatabase(t *testing.T) {
	f := open(t)
	var version int
	f.ok(f.db.QueryRow("PRAGMA user_version").Scan(&version))
	if version != 1 {
		t.Fatalf("database version %d", version)
	}
}

func TestADatabaseFromBeforeTheRequestsWorks(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	_, err := f.db.Exec("DROP TABLE wakes")
	f.ok(err)
	f.ok(f.Close())
	again, err := Open(f.path, f.clock.read)
	f.ok(err)
	defer again.Close()
	f.ok(again.SetWake(b, random(32), true))
	_, err = again.Reserve(a, b, Wake)
	f.ok(err)
}

func TestAPhoneThatShowsNoNotificationsIsOnlyWoken(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	token := random(32)
	f.ok(f.SetWake(b, token, false))
	_, err := f.Reserve(a, b, Alert)
	f.want(err, ErrUnavailable)
	f.ask(a, b, Wake)
	f.ok(f.SetWake(b, token, true))
	f.ask(a, b, Alert)
}
