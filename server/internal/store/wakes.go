package store

import (
	"database/sql"
	"errors"
	"time"
)

const (
	// Apple asks for no more than two or three silent requests an hour.
	WakeGap  = 20 * time.Minute
	AlertGap = 30 * time.Minute
)

// Ask is how a phone is asked for a fresh position.
type Ask string

const (
	Wake  Ask = "asked_at"   // silent
	Alert Ask = "alerted_at" // its owner sees it
)

var (
	ErrUnavailable = errors.New("this phone cannot be asked")
	ErrRecent      = errors.New("this phone was asked a short time ago")
)

// Added without a new schema version: the previous program ignores the table,
// so it can still be put back. Copies leave it out: phones send the token again.
const wakesTable = `CREATE TABLE IF NOT EXISTS wakes (
	device BLOB PRIMARY KEY REFERENCES devices ON DELETE CASCADE,
	token BLOB NOT NULL,
	alerts INTEGER NOT NULL,
	asked_at INTEGER NOT NULL DEFAULT 0,
	alerted_at INTEGER NOT NULL DEFAULT 0
) STRICT, WITHOUT ROWID;`

// Reservation is the right to ask a phone now. The server does not keep who asked.
type Reservation struct {
	Token []byte
	// Asked is when the phone was asked: now or, with ErrRecent, last time.
	Asked        time.Time
	to           ID
	kind         Ask
	at, previous int64
}

// SetWake keeps the address Apple gave to the phone, and whether its owner lets
// it show notifications. A nil token removes both.
func (s *Store) SetWake(id ID, token []byte, alerts bool) error {
	return s.write(func(tx *sql.Tx) error {
		if token == nil {
			_, err := tx.Exec("DELETE FROM wakes WHERE device = ?", id[:])
			return err
		}
		if _, err := tx.Exec("DELETE FROM wakes WHERE token = ? AND device <> ?", token, id[:]); err != nil {
			return err
		}
		_, err := tx.Exec(`INSERT INTO wakes (device, token, alerts) VALUES (?, ?, ?)
			ON CONFLICT DO UPDATE SET token = excluded.token, alerts = excluded.alerts`, id[:], token, alerts)
		return err
	})
}

// Reserve is refused with ErrRecent whoever asked last, so that two people
// asking together count as one.
func (s *Store) Reserve(from, to ID, kind Ask) (Reservation, error) {
	now := s.now()
	r := Reservation{Asked: now, to: to, kind: kind, at: now.Unix()}
	gap := WakeGap
	if kind == Alert {
		gap = AlertGap
	}
	err := s.write(func(tx *sql.Tx) error {
		err := tx.QueryRow("SELECT w.token, w."+string(kind)+` FROM wakes w
			JOIN devices d ON d.id = w.device AND d.state = ?3
			JOIN devices me ON me.id = ?1 AND me.state = ?3
			JOIN confirmations mine ON mine.device = me.id AND mine.peer = d.id
			JOIN confirmations theirs ON theirs.device = d.id AND theirs.peer = me.id
			WHERE w.device = ?2 AND (w.alerts OR NOT ?4)`, from[:], to[:], Active, kind == Alert).Scan(&r.Token, &r.previous)
		if errors.Is(err, sql.ErrNoRows) {
			return ErrUnavailable
		}
		if err != nil {
			return err
		}
		// The clock of the machine can be set back.
		if passed := r.at - r.previous; passed >= 0 && passed < int64(gap/time.Second) {
			r.Asked = time.Unix(r.previous, 0)
			return ErrRecent
		}
		_, err = tx.Exec("UPDATE wakes SET "+string(kind)+" = ? WHERE device = ?", r.at, to[:])
		return err
	})
	return r, err
}

// Release gives the turn back when the request did not leave.
func (s *Store) Release(r Reservation) error {
	_, err := s.db.Exec("UPDATE wakes SET "+string(r.kind)+" = ? WHERE device = ? AND "+string(r.kind)+" = ?", r.previous, r.to[:], r.at)
	return err
}

// ForgetWake removes a token that Apple no longer accepts, unless the phone
// has sent another one in the meantime.
func (s *Store) ForgetWake(r Reservation) error {
	_, err := s.db.Exec("DELETE FROM wakes WHERE device = ? AND token = ?", r.to[:], r.Token)
	return err
}
