package main

import (
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/acascioli/porchlight/server/internal/store"
)

func names(t *testing.T, dir string) []string {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	var list []string
	for _, e := range entries {
		list = append(list, e.Name())
	}
	return list
}

func TestBackupKeepsFourteenDays(t *testing.T) {
	now := time.Date(2027, 1, 20, 3, 0, 0, 0, time.UTC)
	s, err := store.Open(filepath.Join(t.TempDir(), "live.db"), func() time.Time { return now })
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	dir := t.TempDir()
	for _, name := range []string{"backup-20270106T025959Z.db", "backup-20270106T030000Z.db", "notes.txt", "backup-old.db"} {
		if err := os.WriteFile(filepath.Join(dir, name), nil, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if err := backup(s, dir, now); err != nil {
		t.Fatal(err)
	}
	want := []string{"backup-20270106T030000Z.db", "backup-20270120T030000Z.db", "backup-old.db", "notes.txt"}
	if got := names(t, dir); !slices.Equal(got, want) {
		t.Fatalf("got %v, want %v", got, want)
	}
}

func TestAFailedBackupRemovesNothing(t *testing.T) {
	now := time.Date(2027, 1, 20, 3, 0, 0, 0, time.UTC)
	s, err := store.Open(filepath.Join(t.TempDir(), "live.db"), func() time.Time { return now })
	if err != nil {
		t.Fatal(err)
	}
	s.Close()
	dir := t.TempDir()
	old := "backup-20260101T030000Z.db"
	if err := os.WriteFile(filepath.Join(dir, old), nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := backup(s, dir, now); err == nil {
		t.Fatal("no error from a closed database")
	}
	if got := names(t, dir); !slices.Equal(got, []string{old}) {
		t.Fatalf("got %v, want only the old backup", got)
	}
}

func register(t *testing.T, s *store.Store, id store.ID) {
	t.Helper()
	invite, _, err := s.NewInvite(time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	token := make([]byte, 32)
	rand.Read(token)
	if _, err := s.Register(invite, id, token); err != nil {
		t.Fatal(err)
	}
}

func TestRemoveNeedsTheCodeOfExactlyOnePhone(t *testing.T) {
	s, err := store.Open(filepath.Join(t.TempDir(), "live.db"), time.Now)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	one, twin, other := store.ID{0xab, 0xcd, 0xef, 0x01, 1}, store.ID{0xab, 0xcd, 0xef, 0x01, 2}, store.ID{0x12, 0x34, 0x56, 0x78}
	for _, id := range []store.ID{one, twin, other} {
		register(t, s, id)
	}
	for _, code := range []string{"", "1234", "abcdef01", "99999999", "12345678zz", "%"} {
		if err := remove(s, code); err == nil {
			t.Errorf("code %q was accepted", code)
		}
	}
	if err := remove(s, "abcdef01"); !strings.Contains(err.Error(), hex.EncodeToString(twin[:])) {
		t.Errorf("the two phones cannot be told apart: %v", err)
	}
	if devices, _ := s.Devices(); len(devices) != 3 {
		t.Fatalf("%d phones left, want 3", len(devices))
	}
	if err := remove(s, "12345678"); err != nil {
		t.Fatal(err)
	}
	if err := remove(s, strings.ToUpper(hex.EncodeToString(one[:]))); err != nil {
		t.Fatal(err)
	}
	devices, err := s.Devices()
	if err != nil || len(devices) != 1 || devices[0].ID != twin {
		t.Fatalf("left %v, %v", devices, err)
	}
}

func TestListShowsTheCodeThatRemoveAccepts(t *testing.T) {
	s, err := store.Open(filepath.Join(t.TempDir(), "live.db"), time.Now)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	register(t, s, store.ID{0x12, 0x34, 0x56, 0x78, 0x9a})
	var out bytes.Buffer
	if err := list(s, &out); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out.String(), "12345678 ") || strings.Contains(out.String(), "123456789a") {
		t.Fatalf("list:\n%s", out.String())
	}
}

func TestPusherIsConfiguredWhollyOrNotAtAll(t *testing.T) {
	settings := map[string]string{}
	read := func(name string) string { return settings[name] }
	if p, err := pusher(read); p != nil || err != nil {
		t.Fatalf("nothing configured: %v, %v", p, err)
	}
	settings["APNS_KEY_ID"] = "KEY1234567"
	if _, err := pusher(read); err == nil {
		t.Fatal("half a configuration was accepted")
	}
	settings["APNS_TEAM"], settings["APNS_TOPIC"] = "TEAM123456", "app.example"
	settings["APNS_KEY"] = filepath.Join(t.TempDir(), "missing.p8")
	if _, err := pusher(read); err == nil {
		t.Fatal("a missing key was accepted")
	}
}
