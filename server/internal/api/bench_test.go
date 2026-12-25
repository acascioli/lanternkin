package api

import (
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/acascioli/porchlight/server/internal/store"
)

// What a stranger can make the server do, without a token.
func BenchmarkStranger(b *testing.B) {
	s, err := store.Open(filepath.Join(b.TempDir(), "test.db"), time.Now)
	if err != nil {
		b.Fatal(err)
	}
	defer s.Close()
	h := New(s, time.Now, log.New(io.Discard, "", 0), nil)
	for name, request := range map[string]func() *http.Request{
		"unknown token": func() *http.Request {
			r := httptest.NewRequest("GET", "/v1/positions", nil)
			r.Header.Set("Authorization", "Bearer "+random(32))
			return r
		},
		"unknown invite": func() *http.Request {
			return httptest.NewRequest("POST", "/v1/devices", strings.NewReader(
				`{"invite":"`+random(32)+`","id":"`+random(16)+`","token":"`+random(32)+`"}`))
		},
	} {
		b.Run(name, func(b *testing.B) {
			for b.Loop() {
				h.ServeHTTP(httptest.NewRecorder(), request())
			}
		})
	}
}
