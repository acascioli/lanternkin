// Package store keeps phones, shares and the latest sealed position of each
// sender for each recipient. It never sees names, keys or coordinates.
package store

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"os"
	"time"

	_ "modernc.org/sqlite"
)

// PositionLife is how long a position is shown when no newer one arrives.
const PositionLife = 7 * 24 * time.Hour

const schemaVersion = 1

var (
	ErrInvite       = errors.New("invite unknown, expired or already used")
	ErrDeviceExists = errors.New("device id or token already registered")
	ErrNotFound     = errors.New("not found")
	ErrNotActive    = errors.New("sharing is paused or blocked")
	// ErrTraces means that the change was made, but removed positions are still
	// in the write-ahead log because another process is reading.
	ErrTraces = errors.New("another process keeps removed positions on disk")
)

// OutOfOrderError refuses a request older than one already carried out.
type OutOfOrderError struct{ Last int64 }

func (e *OutOfOrderError) Error() string { return "a newer request was already carried out" }

type ID [16]byte

type State string

const (
	Active  State = "active"
	Paused  State = "paused"
	Blocked State = "blocked"
)

// Status says whether a phone is sharing. Until is zero when there is no end.
type Status struct {
	State State
	Since time.Time
	Until time.Time
}

type Share struct {
	ID              ID
	ConfirmedByMe   bool
	ConfirmedByPeer bool
}

// Peer is a phone with an active share. Box is nil when it has no position.
type Peer struct {
	ID ID
	Status
	Box        []byte
	ReceivedAt time.Time
}

// Device is what the person who runs the server can know about a phone.
type Device struct {
	ID ID
	Status
	Shares int
	// LastSent is zero when the server holds no position from it.
	LastSent time.Time
}

type Sealed struct {
	To  ID
	Box []byte
}

type Store struct {
	db  *sql.DB
	now func() time.Time
}

// Open creates the database when it is missing.
func Open(path string, now func() time.Time) (*Store, error) {
	// SQLite gives its side files the same permissions as the database.
	f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return nil, err
	}
	f.Close()

	options := url.Values{"_txlock": {"immediate"}, "_pragma": {
		"busy_timeout(5000)", "journal_mode(WAL)", "secure_delete(1)", "foreign_keys(1)",
	}}
	db, err := sql.Open("sqlite", (&url.URL{Scheme: "file", Path: path, RawQuery: options.Encode()}).String())
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	s := &Store{db, now}
	if err := s.migrate(); err != nil {
		db.Close()
		return nil, err
	}
	return s, nil
}

func (s *Store) Close() error { return s.db.Close() }

// schema creates the tables in the database called name.
func schema(name string) string {
	return fmt.Sprintf(`
CREATE TABLE %[1]s.devices (
	id BLOB PRIMARY KEY,
	token_hash BLOB NOT NULL UNIQUE,
	state TEXT NOT NULL,
	since INTEGER NOT NULL,
	until INTEGER,
	last_order INTEGER NOT NULL DEFAULT 0
) STRICT, WITHOUT ROWID;
CREATE TABLE %[1]s.confirmations (
	device BLOB NOT NULL REFERENCES devices ON DELETE CASCADE,
	peer BLOB NOT NULL REFERENCES devices ON DELETE CASCADE,
	PRIMARY KEY (device, peer)
) STRICT, WITHOUT ROWID;
CREATE INDEX %[1]s.confirmations_by_peer ON confirmations (peer);
CREATE TABLE %[1]s.positions (
	sender BLOB NOT NULL REFERENCES devices ON DELETE CASCADE,
	recipient BLOB NOT NULL REFERENCES devices ON DELETE CASCADE,
	box BLOB NOT NULL,
	received_at INTEGER NOT NULL,
	PRIMARY KEY (sender, recipient)
) STRICT, WITHOUT ROWID;
CREATE INDEX %[1]s.positions_by_recipient ON positions (recipient);
CREATE TABLE %[1]s.invites (
	hash BLOB PRIMARY KEY,
	expires_at INTEGER NOT NULL
) STRICT, WITHOUT ROWID;
PRAGMA %[1]s.user_version = %[2]d;`, name, schemaVersion)
}

func (s *Store) migrate() error {
	return s.write(func(tx *sql.Tx) error {
		var version int
		if err := tx.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
			return err
		}
		switch version {
		case schemaVersion:
			_, err := tx.Exec(wakesTable)
			return err
		case 0:
			_, err := tx.Exec(schema("main") + wakesTable)
			return err
		}
		return fmt.Errorf("database version %d, this server knows version %d", version, schemaVersion)
	})
}

func (s *Store) write(change func(tx *sql.Tx) error) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := change(tx); err != nil {
		return err
	}
	return tx.Commit()
}

// forget empties the write-ahead log, where removed positions would survive.
// It returns ErrTraces when another process is reading.
func (s *Store) forget() error {
	ctx := context.Background()
	conn, err := s.db.Conn(ctx)
	if err != nil {
		return err
	}
	defer conn.Close()
	// All phones wait for this connection: do not let a reader hold them up.
	if _, err := conn.ExecContext(ctx, "PRAGMA busy_timeout = 100"); err != nil {
		return err
	}
	defer conn.ExecContext(ctx, "PRAGMA busy_timeout = 5000")
	var busy bool
	var pages, moved int
	if err := conn.QueryRowContext(ctx, "PRAGMA wal_checkpoint(TRUNCATE)").Scan(&busy, &pages, &moved); err != nil {
		return err
	}
	if busy {
		return ErrTraces
	}
	return nil
}

// forgetSoon leaves the traces to the next Clean when another process is
// reading: the positions are already removed for everyone.
func (s *Store) forgetSoon() error {
	if err := s.forget(); !errors.Is(err, ErrTraces) {
		return err
	}
	return nil
}

// advance accepts a request only when no newer one was carried out, because
// requests given up by the phone can still arrive later.
func advance(tx *sql.Tx, id ID, order int64) error {
	accepted, err := changed(tx.Exec("UPDATE devices SET last_order = ?1 WHERE id = ?2 AND last_order <= ?1", order, id[:]))
	if err != nil || accepted {
		return err
	}
	var last int64
	err = tx.QueryRow("SELECT last_order FROM devices WHERE id = ?", id[:]).Scan(&last)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	return &OutOfOrderError{last}
}

func hash(secret []byte) []byte {
	sum := sha256.Sum256(secret)
	return sum[:]
}

// NewInvite returns a random code that lets one new phone register.
func (s *Store) NewInvite(life time.Duration) (code []byte, expires time.Time, err error) {
	code = make([]byte, 32)
	rand.Read(code)
	expires = s.now().Add(life).Truncate(time.Second)
	_, err = s.db.Exec("INSERT INTO invites VALUES (?, ?)", hash(code), expires.Unix())
	return code, expires, err
}

// Register adds a phone. A phone that lost the answer can repeat the same
// request: created is then false.
func (s *Store) Register(invite []byte, id ID, token []byte) (created bool, err error) {
	err = s.write(func(tx *sql.Tx) error {
		var same bool
		err := tx.QueryRow("SELECT id = ?1 AND token_hash = ?2 FROM devices WHERE id = ?1 OR token_hash = ?2 ORDER BY 1",
			id[:], hash(token)).Scan(&same)
		if err == nil && same {
			return nil
		}
		if err == nil {
			return ErrDeviceExists
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return err
		}
		now := s.now().Unix()
		used, err := changed(tx.Exec("DELETE FROM invites WHERE hash = ? AND expires_at > ?", hash(invite), now))
		if err != nil {
			return err
		}
		if !used {
			return ErrInvite
		}
		created = true
		_, err = tx.Exec("INSERT INTO devices (id, token_hash, state, since) VALUES (?, ?, ?, ?)", id[:], hash(token), Active, now)
		return err
	})
	return created, err
}

func (s *Store) Authenticate(token []byte) (ID, error) {
	var id []byte
	err := s.db.QueryRow("SELECT id FROM devices WHERE token_hash = ?", hash(token)).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return ID{}, ErrNotFound
	}
	if err != nil {
		return ID{}, err
	}
	return ID(id), nil
}

// Devices lists all phones, the ones that sent a position last first.
func (s *Store) Devices() ([]Device, error) {
	rows, err := s.db.Query(`SELECT d.id, d.state, d.since, d.until,
		(SELECT count(*) FROM confirmations a JOIN confirmations b ON b.device = a.peer AND b.peer = a.device WHERE a.device = d.id),
		(SELECT max(received_at) FROM positions WHERE sender = d.id) AS sent
		FROM devices d ORDER BY sent DESC, d.id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var devices []Device
	for rows.Next() {
		var d Device
		var id []byte
		var since int64
		var until, sent sql.NullInt64
		if err := rows.Scan(&id, &d.State, &since, &until, &d.Shares, &sent); err != nil {
			return nil, err
		}
		d.ID, d.Since, d.Until, d.LastSent = ID(id), time.Unix(since, 0), moment(until), moment(sent)
		devices = append(devices, d)
	}
	return devices, rows.Err()
}

// DeleteDevice also removes its shares and positions, in both directions.
func (s *Store) DeleteDevice(id ID) error {
	if _, err := s.db.Exec("DELETE FROM devices WHERE id = ?", id[:]); err != nil {
		return err
	}
	return s.forgetSoon()
}

const mutual = `EXISTS (SELECT 1 FROM confirmations a JOIN confirmations b ON b.device = a.peer AND b.peer = a.device
	WHERE a.device = ? AND a.peer = ?)`

// Confirm records that id accepts to share with peer. The share is active once
// both have confirmed.
func (s *Store) Confirm(id, peer ID) (active bool, err error) {
	if id == peer {
		return false, ErrNotFound
	}
	err = s.write(func(tx *sql.Tx) error {
		var known bool
		if err := tx.QueryRow("SELECT EXISTS (SELECT 1 FROM devices WHERE id = ?)", peer[:]).Scan(&known); err != nil {
			return err
		}
		if !known {
			return ErrNotFound
		}
		if _, err := tx.Exec("INSERT INTO confirmations VALUES (?, ?) ON CONFLICT DO NOTHING", id[:], peer[:]); err != nil {
			return err
		}
		return tx.QueryRow("SELECT "+mutual, id[:], peer[:]).Scan(&active)
	})
	return active, err
}

func (s *Store) Revoke(id, peer ID) error {
	err := s.write(func(tx *sql.Tx) error {
		if _, err := tx.Exec("DELETE FROM confirmations WHERE (device, peer) IN (VALUES (?1, ?2), (?2, ?1))", id[:], peer[:]); err != nil {
			return err
		}
		_, err := tx.Exec("DELETE FROM positions WHERE (sender, recipient) IN (VALUES (?1, ?2), (?2, ?1))", id[:], peer[:])
		return err
	})
	if err != nil {
		return err
	}
	return s.forgetSoon()
}

func (s *Store) Shares(id ID) ([]Share, error) {
	rows, err := s.db.Query(`SELECT other, max(mine), max(theirs) FROM (
		SELECT peer AS other, 1 AS mine, 0 AS theirs FROM confirmations WHERE device = ?1
		UNION ALL
		SELECT device, 0, 1 FROM confirmations WHERE peer = ?1
	) GROUP BY other ORDER BY other`, id[:])
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var shares []Share
	for rows.Next() {
		var other []byte
		var share Share
		if err := rows.Scan(&other, &share.ConfirmedByMe, &share.ConfirmedByPeer); err != nil {
			return nil, err
		}
		share.ID = ID(other)
		shares = append(shares, share)
	}
	return shares, rows.Err()
}

// SetStatus removes the positions sent by the phone unless it is active.
func (s *Store) SetStatus(id ID, order int64, state State, until time.Time) error {
	end := sql.NullInt64{Int64: until.Unix(), Valid: !until.IsZero()}
	err := s.write(func(tx *sql.Tx) error {
		if err := advance(tx, id, order); err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE devices SET since = CASE WHEN state = ?1 THEN since ELSE ?2 END, state = ?1, until = ?3
			WHERE id = ?4`, state, s.now().Unix(), end, id[:]); err != nil {
			return err
		}
		if state == Active {
			return nil
		}
		_, err := tx.Exec("DELETE FROM positions WHERE sender = ?", id[:])
		return err
	})
	if err != nil || state == Active {
		return err
	}
	return s.forgetSoon()
}

// PutPositions replaces the position that id sends to each recipient. It
// returns the recipients that have no active share, whose boxes are dropped.
func (s *Store) PutPositions(id ID, order int64, positions []Sealed) (notShared []ID, err error) {
	err = s.write(func(tx *sql.Tx) error {
		if err := advance(tx, id, order); err != nil {
			return err
		}
		status, err := status(tx, id)
		if err != nil {
			return err
		}
		if status.State != Active {
			return ErrNotActive
		}
		for _, p := range positions {
			stored, err := changed(tx.Exec("INSERT INTO positions SELECT ?1, ?2, ?3, ?4 WHERE "+
				"EXISTS (SELECT 1 FROM confirmations WHERE device = ?1 AND peer = ?2) AND "+
				"EXISTS (SELECT 1 FROM confirmations WHERE device = ?2 AND peer = ?1) "+
				"ON CONFLICT DO UPDATE SET box = excluded.box, received_at = excluded.received_at",
				id[:], p.To[:], p.Box, s.now().Unix()))
			if err != nil {
				return err
			}
			if !stored {
				notShared = append(notShared, p.To)
			}
		}
		return nil
	})
	return notShared, err
}

// Positions returns the status of id and the phones that share with it. While
// id is not sharing it sees nobody.
func (s *Store) Positions(id ID) (Status, []Peer, error) {
	var self Status
	var peers []Peer
	err := s.write(func(tx *sql.Tx) error {
		var err error
		if self, err = status(tx, id); err != nil || self.State != Active {
			return err
		}
		rows, err := tx.Query(`SELECT d.id, d.state, d.since, d.until, p.box, p.received_at
			FROM confirmations mine
			JOIN confirmations theirs ON theirs.device = mine.peer AND theirs.peer = mine.device
			JOIN devices d ON d.id = mine.peer
			LEFT JOIN positions p ON p.sender = d.id AND p.recipient = mine.device AND p.received_at > ?2
			WHERE mine.device = ?1 ORDER BY d.id`, id[:], s.now().Add(-PositionLife).Unix())
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var peer Peer
			var peerID []byte
			var since int64
			var until, received sql.NullInt64
			if err := rows.Scan(&peerID, &peer.State, &since, &until, &peer.Box, &received); err != nil {
				return err
			}
			peer.ID, peer.Since, peer.Until, peer.ReceivedAt = ID(peerID), time.Unix(since, 0), moment(until), moment(received)
			peers = append(peers, peer)
		}
		return rows.Err()
	})
	return self, peers, err
}

// Clean removes expired data and every trace of removed or replaced positions.
func (s *Store) Clean() error {
	now := s.now()
	err := s.write(func(tx *sql.Tx) error {
		if _, err := tx.Exec("DELETE FROM positions WHERE received_at <= ?", now.Add(-PositionLife).Unix()); err != nil {
			return err
		}
		_, err := tx.Exec("DELETE FROM invites WHERE expires_at <= ?", now.Unix())
		return err
	})
	if err != nil {
		return err
	}
	return s.forget()
}

// Backup writes phones and shares, without positions or invites, to a new file.
func (s *Store) Backup(path string) (err error) {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	f.Close()
	defer func() {
		if err != nil {
			os.Remove(path)
		}
	}()

	ctx := context.Background()
	conn, err := s.db.Conn(ctx)
	if err != nil {
		return err
	}
	defer conn.Close()
	if _, err = conn.ExecContext(ctx, "ATTACH ? AS copy", path); err != nil {
		return err
	}
	defer func() {
		_, detachErr := conn.ExecContext(ctx, "DETACH copy")
		err = errors.Join(err, detachErr)
	}()

	tx, err := conn.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.Exec(schema("copy") + `
		INSERT INTO copy.devices SELECT * FROM main.devices;
		INSERT INTO copy.confirmations SELECT * FROM main.confirmations;`); err != nil {
		return err
	}
	return tx.Commit()
}

func status(tx *sql.Tx, id ID) (Status, error) {
	var st Status
	var since int64
	var until sql.NullInt64
	err := tx.QueryRow("SELECT state, since, until FROM devices WHERE id = ?", id[:]).Scan(&st.State, &since, &until)
	if errors.Is(err, sql.ErrNoRows) {
		return st, ErrNotFound
	}
	st.Since, st.Until = time.Unix(since, 0), moment(until)
	return st, err
}

func moment(seconds sql.NullInt64) time.Time {
	if !seconds.Valid {
		return time.Time{}
	}
	return time.Unix(seconds.Int64, 0)
}

func changed(result sql.Result, err error) (bool, error) {
	if err != nil {
		return false, err
	}
	rows, err := result.RowsAffected()
	return rows > 0, err
}
