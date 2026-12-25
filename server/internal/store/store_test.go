package store

import (
	"bytes"
	"crypto/rand"
	"database/sql"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"
)

type clock struct{ now time.Time }

func (c *clock) read() time.Time         { return c.now }
func (c *clock) advance(d time.Duration) { c.now = c.now.Add(d) }

type fixture struct {
	*testing.T
	*Store
	clock *clock
	path  string
	order int64
}

// setStatus and putPositions number the requests in the order they are made.
func (f *fixture) setStatus(id ID, state State, until time.Time) error {
	f.order++
	return f.SetStatus(id, f.order, state, until)
}

func (f *fixture) putPositions(id ID, positions []Sealed) ([]ID, error) {
	f.order++
	return f.PutPositions(id, f.order, positions)
}

func open(t *testing.T) *fixture {
	t.Helper()
	c := &clock{time.Unix(1_800_000_000, 0)}
	path := filepath.Join(t.TempDir(), "test.db")
	s, err := Open(path, c.read)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	return &fixture{T: t, Store: s, clock: c, path: path}
}

func (f *fixture) ok(err error) {
	f.Helper()
	if err != nil {
		f.Fatal(err)
	}
}

func (f *fixture) want(err, target error) {
	f.Helper()
	if !errors.Is(err, target) {
		f.Fatalf("got error %v, want %v", err, target)
	}
}

func random(size int) []byte {
	b := make([]byte, size)
	rand.Read(b)
	return b
}

func newID() ID { return ID(random(16)) }

func (f *fixture) device() ID {
	f.Helper()
	invite, _, err := f.NewInvite(time.Hour)
	f.ok(err)
	id := newID()
	_, err = f.Register(invite, id, random(32))
	f.ok(err)
	return id
}

func (f *fixture) pair() (ID, ID) {
	f.Helper()
	a, b := f.device(), f.device()
	f.share(a, b)
	return a, b
}

func (f *fixture) share(a, b ID) {
	f.Helper()
	_, err := f.Confirm(a, b)
	f.ok(err)
	active, err := f.Confirm(b, a)
	f.ok(err)
	if !active {
		f.Fatal("share is not active after both confirmed")
	}
}

func (f *fixture) send(from, to ID, box []byte) {
	f.Helper()
	notShared, err := f.putPositions(from, []Sealed{{to, box}})
	f.ok(err)
	if len(notShared) != 0 {
		f.Fatal("position was not stored")
	}
}

func (f *fixture) peers(id ID) []Peer {
	f.Helper()
	_, peers, err := f.Positions(id)
	f.ok(err)
	return peers
}

func TestInviteWorksOnceAndExpires(t *testing.T) {
	f := open(t)
	invite, expires, err := f.NewInvite(10 * time.Minute)
	f.ok(err)
	if want := f.clock.now.Add(10 * time.Minute); !expires.Equal(want) {
		t.Fatalf("expires %v, want %v", expires, want)
	}
	_, err = f.Register(random(32), newID(), random(32))
	f.want(err, ErrInvite)

	_, err = f.Register(invite, newID(), random(32))
	f.ok(err)
	_, err = f.Register(invite, newID(), random(32))
	f.want(err, ErrInvite)

	late, _, err := f.NewInvite(10 * time.Minute)
	f.ok(err)
	f.clock.advance(10 * time.Minute)
	_, err = f.Register(late, newID(), random(32))
	f.want(err, ErrInvite)
}

func TestRegistrationCanBeRepeatedOnlyUnchanged(t *testing.T) {
	f := open(t)
	invite, _, err := f.NewInvite(time.Minute)
	f.ok(err)
	id, token := newID(), random(32)
	created, err := f.Register(invite, id, token)
	f.ok(err)
	if !created {
		t.Fatal("first registration did not create the device")
	}
	f.clock.advance(time.Hour)
	created, err = f.Register(invite, id, token)
	f.ok(err)
	if created {
		t.Fatal("repeated registration created a second device")
	}

	other, _, err := f.NewInvite(time.Minute)
	f.ok(err)
	_, err = f.Register(other, id, random(32))
	f.want(err, ErrDeviceExists)
	_, err = f.Register(other, newID(), token)
	f.want(err, ErrDeviceExists)
	_, err = f.Register(other, newID(), random(32))
	f.ok(err) // the failed attempts did not use up the invite
}

func TestAuthenticate(t *testing.T) {
	f := open(t)
	invite, _, err := f.NewInvite(time.Minute)
	f.ok(err)
	id, token := newID(), random(32)
	_, err = f.Register(invite, id, token)
	f.ok(err)
	got, err := f.Authenticate(token)
	f.ok(err)
	if got != id {
		t.Fatal("token opened another device")
	}
	_, err = f.Authenticate(random(32))
	f.want(err, ErrNotFound)
}

func TestShareNeedsBothSides(t *testing.T) {
	f := open(t)
	a, b := f.device(), f.device()
	active, err := f.Confirm(a, b)
	f.ok(err)
	if active {
		t.Fatal("share active with one confirmation")
	}
	for _, id := range []ID{a, b} {
		notShared, err := f.putPositions(id, []Sealed{{map[ID]ID{a: b, b: a}[id], random(136)}})
		f.ok(err)
		if len(notShared) != 1 || len(f.peers(id)) != 0 {
			t.Fatal("position stored or visible before both confirmed")
		}
	}
	shares, err := f.Shares(b)
	f.ok(err)
	if len(shares) != 1 || shares[0] != (Share{ID: a, ConfirmedByMe: false, ConfirmedByPeer: true}) {
		t.Fatalf("shares of b: %+v", shares)
	}
	active, err = f.Confirm(b, a)
	f.ok(err)
	again, err := f.Confirm(b, a)
	f.ok(err)
	if !active || !again {
		t.Fatal("share not active after both confirmed")
	}
	_, err = f.Confirm(a, newID())
	f.want(err, ErrNotFound)
	_, err = f.Confirm(a, a)
	f.want(err, ErrNotFound)
}

func TestNewPositionReplacesTheOldOne(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	f.send(a, b, random(136))
	f.clock.advance(time.Minute)
	last := random(136)
	f.send(a, b, last)
	peers := f.peers(b)
	if len(peers) != 1 || peers[0].ID != a || !bytes.Equal(peers[0].Box, last) || !peers[0].ReceivedAt.Equal(f.clock.now) {
		t.Fatalf("peers of b: %+v", peers)
	}
	var rows int
	f.ok(f.db.QueryRow("SELECT count(*) FROM positions").Scan(&rows))
	if rows != 1 {
		t.Fatalf("%d rows, want 1", rows)
	}
	if mine := f.peers(a); len(mine) != 1 || mine[0].Box != nil {
		t.Fatalf("a sees %+v, want b without a position", mine)
	}
}

func TestPauseRemovesAndRefusesPositions(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	f.send(a, b, random(136))
	f.send(b, a, random(136))
	until := f.clock.now.Add(time.Hour)
	f.ok(f.setStatus(a, Paused, until))

	peers := f.peers(b)
	if len(peers) != 1 || peers[0].Box != nil || peers[0].State != Paused ||
		!peers[0].Since.Equal(f.clock.now) || !peers[0].Until.Equal(until) {
		t.Fatalf("b sees %+v", peers)
	}
	if len(f.peers(a)) != 0 {
		t.Fatal("a paused phone still sees the others")
	}
	_, err := f.putPositions(a, []Sealed{{b, random(136)}})
	f.want(err, ErrNotActive)

	f.clock.advance(2 * time.Hour)
	_, err = f.putPositions(a, []Sealed{{b, random(136)}})
	f.want(err, ErrNotActive) // the phone ends its pause, not the server

	f.ok(f.setStatus(a, Active, time.Time{}))
	f.send(a, b, random(136))
	if seen := f.peers(a); len(seen) != 1 || seen[0].Box == nil {
		t.Fatal("a does not see b after the pause")
	}
	if seen := f.peers(b); seen[0].State != Active || !seen[0].Until.IsZero() {
		t.Fatalf("b sees %+v", seen)
	}
}

func TestBlockedBehavesLikeAPause(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	f.send(a, b, random(136))
	f.ok(f.setStatus(a, Blocked, time.Time{}))
	if peers := f.peers(b); peers[0].Box != nil || peers[0].State != Blocked {
		t.Fatalf("b sees %+v", peers)
	}
	_, err := f.putPositions(a, []Sealed{{b, random(136)}})
	f.want(err, ErrNotActive)
}

func TestRepeatedStatusKeepsItsStart(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	f.ok(f.setStatus(a, Paused, time.Time{}))
	start := f.clock.now
	f.clock.advance(time.Hour)
	until := f.clock.now.Add(time.Hour)
	f.ok(f.setStatus(a, Paused, until))
	if peers := f.peers(b); !peers[0].Since.Equal(start) || !peers[0].Until.Equal(until) {
		t.Fatalf("since %v until %v, want %v and %v", peers[0].Since, peers[0].Until, start, until)
	}
}

func TestLateRequestsCannotUndoAPause(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	late := func(err error) {
		t.Helper()
		var outOfOrder *OutOfOrderError
		if !errors.As(err, &outOfOrder) || outOfOrder.Last != 1003 {
			t.Fatalf("got error %v, want out of order after 1003", err)
		}
	}
	f.ok(f.SetStatus(a, 1003, Paused, time.Time{}))
	late(f.SetStatus(a, 1001, Active, time.Time{}))
	_, err := f.PutPositions(a, 1002, []Sealed{{b, random(136)}})
	late(err)
	if peers := f.peers(b); peers[0].State != Paused || peers[0].Box != nil {
		t.Fatalf("b sees %+v", peers)
	}
	f.ok(f.SetStatus(a, 1003, Paused, time.Time{})) // the same request, repeated
	f.ok(f.SetStatus(a, 1004, Active, time.Time{}))
	f.ok(f.SetStatus(b, 1, Active, time.Time{})) // each phone has its own numbers
}

func TestAnOlderPositionCannotReplaceANewerOne(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	newer := random(136)
	_, err := f.PutPositions(a, 1002, []Sealed{{b, newer}})
	f.ok(err)
	if _, err = f.PutPositions(a, 1001, []Sealed{{b, random(136)}}); err == nil {
		t.Fatal("older position accepted")
	}
	if !bytes.Equal(f.peers(b)[0].Box, newer) {
		t.Fatal("older position replaced the newer one")
	}
}

func TestOneSideCanRevoke(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	c := f.device()
	f.share(a, c)
	f.send(a, b, random(136))
	f.send(b, a, random(136))
	f.send(c, a, random(136))
	f.ok(f.Revoke(a, b))

	if len(f.peers(b)) != 0 {
		t.Fatal("b still sees a")
	}
	if peers := f.peers(a); len(peers) != 1 || peers[0].ID != c || peers[0].Box == nil {
		t.Fatalf("a sees %+v, want only c", peers)
	}
	shares, err := f.Shares(b)
	f.ok(err)
	if len(shares) != 0 {
		t.Fatal("b still lists the share")
	}
	f.ok(f.Revoke(a, b)) // repeating it is harmless

	f.share(a, b)
	if peers := f.peers(b); len(peers) != 1 || peers[0].Box != nil {
		t.Fatal("an old position came back after sharing again")
	}
}

func TestDeletedDeviceLeavesNothing(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	f.send(a, b, random(136))
	f.send(b, a, random(136))
	f.ok(f.DeleteDevice(a))
	for _, table := range []string{"positions", "confirmations"} {
		var rows int
		f.ok(f.db.QueryRow("SELECT count(*) FROM " + table).Scan(&rows))
		if rows != 0 {
			t.Errorf("%d rows left in %s", rows, table)
		}
	}
	if len(f.peers(b)) != 0 {
		t.Fatal("b still sees a")
	}
}

func TestPositionExpiresAfterSevenDays(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	f.send(a, b, random(136))
	f.clock.advance(7*24*time.Hour - time.Second)
	if f.peers(b)[0].Box == nil {
		t.Fatal("expired too early")
	}
	f.clock.advance(time.Second)
	if f.peers(b)[0].Box != nil {
		t.Fatal("still visible after seven days")
	}
	f.ok(f.Clean())
	var rows int
	f.ok(f.db.QueryRow("SELECT count(*) FROM positions").Scan(&rows))
	if rows != 0 {
		t.Fatal("still stored after the clean-up")
	}
}

func (f *fixture) onDisk(what []byte) bool {
	f.Helper()
	for _, suffix := range []string{"", "-wal", "-shm", "-journal"} {
		content, err := os.ReadFile(f.path + suffix)
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			f.Fatal(err)
		}
		if bytes.Contains(content, what) {
			return true
		}
	}
	return false
}

func TestDeletedPositionsAreNotOnDisk(t *testing.T) {
	for name, remove := range map[string]func(f *fixture, a, b ID) error{
		"pause":  func(f *fixture, a, b ID) error { return f.setStatus(a, Paused, time.Time{}) },
		"revoke": func(f *fixture, a, b ID) error { return f.Revoke(b, a) },
		"delete": func(f *fixture, a, b ID) error { return f.DeleteDevice(a) },
		"replace": func(f *fixture, a, b ID) error {
			_, err := f.putPositions(a, []Sealed{{b, random(136)}})
			return errors.Join(err, f.Clean())
		},
	} {
		t.Run(name, func(t *testing.T) {
			f := open(t)
			a, b := f.pair()
			box := random(136)
			f.send(a, b, box)
			if !f.onDisk(box) {
				t.Fatal("the test cannot see a stored position")
			}
			f.ok(remove(f, a, b))
			if f.onDisk(box) {
				t.Fatal("the removed position is still in the files")
			}
		})
	}
}

// otherProcess opens the same database the way another program would.
func (f *fixture) otherProcess() *sql.DB {
	f.Helper()
	db, err := sql.Open("sqlite", f.path)
	f.ok(err)
	f.Cleanup(func() { db.Close() })
	return db
}

func TestPausePromptlyWhileAnotherProcessReads(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	box := random(136)
	f.send(a, b, box)
	reader, err := f.otherProcess().Begin()
	f.ok(err)
	var rows int
	f.ok(reader.QueryRow("SELECT count(*) FROM positions").Scan(&rows))

	start := time.Now()
	f.ok(f.setStatus(a, Paused, time.Time{}))
	if took := time.Since(start); took > time.Second {
		t.Fatalf("the pause waited %v for the other process", took)
	}
	if f.peers(b)[0].Box != nil {
		t.Fatal("position still visible")
	}
	f.want(f.Clean(), ErrTraces)
	f.ok(reader.Rollback())
	f.ok(f.Clean())
	if f.onDisk(box) {
		t.Fatal("the removed position is still in the files")
	}
}

func ignore[T any](_ T, err error) error { return err }

func TestWaitsForAnotherProcessThatWrites(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	other := f.otherProcess()
	other.SetMaxOpenConns(1)
	for name, change := range map[string]func() error{
		"position": func() error { return ignore(f.putPositions(a, []Sealed{{b, random(136)}})) },
		// It reads before it writes, so it must take the lock from the start.
		"confirmation": func() error { return ignore(f.Confirm(a, b)) },
	} {
		_, err := other.Exec("BEGIN IMMEDIATE; INSERT INTO invites VALUES (randomblob(32), 0)")
		f.ok(err)
		time.AfterFunc(300*time.Millisecond, func() { other.Exec("COMMIT") })
		if err := change(); err != nil {
			t.Fatalf("%s: %v", name, err)
		}
	}
}

func TestCleanRemovesExpiredInvites(t *testing.T) {
	f := open(t)
	_, _, err := f.NewInvite(time.Minute)
	f.ok(err)
	f.clock.advance(time.Minute)
	f.ok(f.Clean())
	var rows int
	f.ok(f.db.QueryRow("SELECT count(*) FROM invites").Scan(&rows))
	if rows != 0 {
		t.Fatal("expired invite still stored")
	}
}

func TestBackupHasNoPositions(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	box := random(136)
	f.send(a, b, box)
	_, _, err := f.NewInvite(time.Hour)
	f.ok(err)

	target := filepath.Join(t.TempDir(), "backup.db")
	f.ok(f.Backup(target))
	content, err := os.ReadFile(target)
	f.ok(err)
	if bytes.Contains(content, box) {
		t.Fatal("the backup contains a position")
	}
	info, err := os.Stat(target)
	f.ok(err)
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("backup mode %v", info.Mode())
	}
	if err := f.Backup(target); err == nil {
		t.Fatal("a backup overwrote an existing file")
	}

	restored, err := Open(target, f.clock.read)
	f.ok(err)
	defer restored.Close()
	_, peers, err := restored.Positions(b)
	f.ok(err)
	if len(peers) != 1 || peers[0].ID != a || peers[0].Box != nil {
		t.Fatalf("restored peers of b: %+v", peers)
	}
	f.send(a, b, random(136)) // the live database still works
}

func TestReopenKeepsEverything(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	box := random(136)
	f.send(a, b, box)
	f.ok(f.Close())
	again, err := Open(f.path, f.clock.read)
	f.ok(err)
	defer again.Close()
	_, peers, err := again.Positions(b)
	f.ok(err)
	if len(peers) != 1 || !bytes.Equal(peers[0].Box, box) {
		t.Fatal("position lost after reopening")
	}
}

func TestRefusesADatabaseFromANewerVersion(t *testing.T) {
	path := filepath.Join(t.TempDir(), "newer.db")
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec("PRAGMA user_version = 99"); err != nil {
		t.Fatal(err)
	}
	db.Close()
	if s, err := Open(path, time.Now); err == nil {
		s.Close()
		t.Fatal("opened a database written by a newer server")
	}
}

func TestDevicesListsWhatHelpsToRecogniseAPhone(t *testing.T) {
	f := open(t)
	a, b := f.pair()
	c := f.device()
	f.clock.advance(time.Hour)
	_, err := f.putPositions(a, []Sealed{{To: b, Box: random(136)}})
	f.ok(err)
	f.ok(f.setStatus(c, Paused, time.Time{}))

	devices, err := f.Devices()
	f.ok(err)
	if len(devices) != 3 {
		t.Fatalf("got %d phones, want 3", len(devices))
	}
	found := map[ID]Device{}
	for _, d := range devices {
		found[d.ID] = d
	}
	if d := found[a]; d.State != Active || d.Shares != 1 || !d.LastSent.Equal(f.clock.now) {
		t.Errorf("sender: %+v", d)
	}
	if d := found[b]; d.Shares != 1 || !d.LastSent.IsZero() {
		t.Errorf("recipient: %+v", d)
	}
	if d := found[c]; d.State != Paused || d.Shares != 0 {
		t.Errorf("paused: %+v", d)
	}
}
