// Package wire holds the reference encoding of a position message, used to
// generate the test vectors shared with the two apps. The server itself never
// opens a message. The format is described in protocol/README.md.
package wire

import "encoding/binary"

const (
	PlainSize = 96
	BoxSize   = 24 + 16 + PlainSize

	version      = 1
	kindPosition = 1
)

type Position struct {
	Moving            bool
	Battery           uint8 // 0-100, or 255 when unknown
	Sender, Recipient [16]byte
	Counter           int64
	FixedAt, SentAt   int64
	LatE7, LonE7      int32
	AccuracyM         uint32
	Figure            uint8 // 0 for none
}

func Encode(p Position) [PlainSize]byte {
	var b [PlainSize]byte
	b[0], b[1], b[3] = version, kindPosition, p.Battery
	if p.Moving {
		b[2] = 1
	}
	copy(b[4:], p.Sender[:])
	copy(b[20:], p.Recipient[:])
	binary.BigEndian.PutUint64(b[36:], uint64(p.Counter))
	binary.BigEndian.PutUint64(b[44:], uint64(p.FixedAt))
	binary.BigEndian.PutUint64(b[52:], uint64(p.SentAt))
	binary.BigEndian.PutUint32(b[60:], uint32(p.LatE7))
	binary.BigEndian.PutUint32(b[64:], uint32(p.LonE7))
	binary.BigEndian.PutUint32(b[68:], p.AccuracyM)
	b[72] = p.Figure
	return b
}
