package wire

import (
	"bytes"
	"encoding/hex"
	"os"
	"testing"
)

func TestEncodeLayout(t *testing.T) {
	p := Position{
		Moving:    true,
		Battery:   87,
		Counter:   0x0102030405060708,
		FixedAt:   0x1112131415161718,
		SentAt:    0x2122232425262728,
		LatE7:     -2,
		LonE7:     0x31323334,
		AccuracyM: 0x41424344,
		Figure:    0x51,
	}
	for i := range p.Sender {
		p.Sender[i] = 0xAA
		p.Recipient[i] = 0xBB
	}
	want := "01010157" +
		"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" +
		"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" +
		"0102030405060708" + "1112131415161718" + "2122232425262728" +
		"fffffffe" + "31323334" + "41424344" +
		"51" + "0000000000000000000000000000000000000000000000"
	plain := Encode(p)
	if got := hex.EncodeToString(plain[:]); got != want {
		t.Fatalf("layout\n got %s\nwant %s", got, want)
	}
}

func TestSealedLength(t *testing.T) {
	for _, v := range Vectors().Valid {
		if len(v.Box) != 2*BoxSize {
			t.Errorf("%s: %d hex digits, want %d", v.Name, len(v.Box), 2*BoxSize)
		}
	}
}

func TestVectorsFileIsCurrent(t *testing.T) {
	file, err := os.ReadFile("../../../protocol/vectors.json")
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(file, VectorsJSON()) {
		t.Fatal("protocol/vectors.json is out of date: run go run ./cmd/vectorgen > ../protocol/vectors.json")
	}
}

func TestInvalidVectorsCoverEveryError(t *testing.T) {
	seen := map[string]bool{}
	for _, v := range Vectors().Invalid {
		seen[v.Error] = true
	}
	for _, e := range []string{"damaged", "unsupported", "misdirected", "invalid", "replayed"} {
		if !seen[e] {
			t.Errorf("no vector for error %q", e)
		}
	}
}
