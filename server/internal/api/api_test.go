package api

import (
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/acascioli/porchlight/server/internal/store"
)

type service struct {
	*testing.T
	store *store.Store
	http  http.Handler
	now   time.Time
	log   *bytes.Buffer
}

func start(t *testing.T) *service {
	t.Helper()
	s := &service{T: t, now: time.Unix(1_800_000_000, 0), log: &bytes.Buffer{}}
	clock := func() time.Time { return s.now }
	var err error
	s.store, err = store.Open(filepath.Join(t.TempDir(), "test.db"), clock)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.store.Close() })
	s.http = New(s.store, clock, log.New(s.log, "", 0), nil)
	return s
}

var lastOrder atomic.Int64

// call numbers the requests that need an order, unless the test does.
func (s *service) call(token, method, path string, body any) (int, map[string]any) {
	s.Helper()
	var content io.Reader
	switch b := body.(type) {
	case nil:
	case object:
		if _, set := b["order"]; !set && method == "PUT" && path != "/v1/wake" {
			b["order"] = lastOrder.Add(1)
		}
		content = bytes.NewReader(encode(s.T, b))
	case string:
		content = strings.NewReader(b)
	default:
		s.Fatalf("unexpected body %T", b)
	}
	request := httptest.NewRequest(method, path, content)
	if token != "" {
		request.Header.Set("Authorization", "Bearer "+token)
	}
	recorder := httptest.NewRecorder()
	s.http.ServeHTTP(recorder, request)
	answer := map[string]any{}
	if recorder.Body.Len() > 0 {
		if err := json.Unmarshal(recorder.Body.Bytes(), &answer); err != nil {
			s.Fatalf("%s %s: answer is not JSON: %q", method, path, recorder.Body)
		}
		if got := recorder.Header().Get("Content-Type"); got != "application/json" {
			s.Errorf("%s %s: content type %q", method, path, got)
		}
	}
	if got := recorder.Header().Get("Cache-Control"); got != "no-store" {
		s.Errorf("%s %s: cache control %q", method, path, got)
	}
	return recorder.Code, answer
}

func encode(t *testing.T, value any) []byte {
	t.Helper()
	encoded, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	return encoded
}

func (s *service) want(status int, code, token, method, path string, body any) map[string]any {
	s.Helper()
	got, answer := s.call(token, method, path, body)
	if got != status || (code != "" && answer["error"] != code) {
		s.Fatalf("%s %s: got %d %v, want %d %s", method, path, got, answer, status, code)
	}
	return answer
}

func random(size int) string {
	b := make([]byte, size)
	rand.Read(b)
	return hex.EncodeToString(b)
}

func box() string {
	b := make([]byte, 136)
	rand.Read(b)
	return base64.StdEncoding.EncodeToString(b)
}

type phone struct{ id, token string }

func (s *service) phone() phone {
	s.Helper()
	code, _, err := s.store.NewInvite(time.Hour)
	if err != nil {
		s.Fatal(err)
	}
	p := phone{random(16), random(32)}
	s.want(201, "", "", "POST", "/v1/devices", object{"invite": hex.EncodeToString(code), "id": p.id, "token": p.token})
	return p
}

func (s *service) share(a, b phone) {
	s.Helper()
	s.want(200, "", a.token, "POST", "/v1/shares/"+b.id+"/confirm", nil)
	if answer := s.want(200, "", b.token, "POST", "/v1/shares/"+a.id+"/confirm", nil); answer["active"] != true {
		s.Fatal("share not active")
	}
}

func (s *service) send(from, to phone, sealed string) object {
	s.Helper()
	return s.want(200, "", from.token, "PUT", "/v1/positions", object{"positions": []object{{"to": to.id, "box": sealed}}})
}

func (s *service) peers(p phone) []any {
	s.Helper()
	return s.want(200, "", p.token, "GET", "/v1/positions", nil)["peers"].([]any)
}

func TestTwoPhonesFromInviteToRevocation(t *testing.T) {
	s := start(t)
	a := s.phone()

	invite := s.want(201, "", a.token, "POST", "/v1/invites", nil)
	if invite["expiresAt"] != float64(s.now.Unix()+600) {
		t.Fatalf("invite %v, want ten minutes", invite)
	}
	b := phone{random(16), random(32)}
	registration := object{"invite": invite["invite"], "id": b.id, "token": b.token}
	s.want(201, "", "", "POST", "/v1/devices", registration)
	s.want(200, "", "", "POST", "/v1/devices", registration)
	s.want(403, "invalid_invite", "", "POST", "/v1/devices",
		object{"invite": invite["invite"], "id": random(16), "token": random(32)})
	s.want(409, "device_exists", "", "POST", "/v1/devices",
		object{"invite": random(32), "id": b.id, "token": random(32)})

	s.want(200, "", a.token, "POST", "/v1/shares/"+b.id+"/confirm", nil)
	shares := s.want(200, "", b.token, "GET", "/v1/shares", nil)
	want := object{"id": a.id, "confirmedByMe": false, "confirmedByPeer": true}
	if got := shares["shares"].([]any); len(got) != 1 || !equal(got[0], want) || shares["now"] != float64(s.now.Unix()) {
		t.Fatalf("shares %v", shares)
	}
	s.want(200, "", b.token, "POST", "/v1/shares/"+a.id+"/confirm", nil)

	sealed := box()
	if answer := s.send(a, b, sealed); len(answer["notShared"].([]any)) != 0 {
		t.Fatalf("answer %v", answer)
	}
	now := float64(s.now.Unix())
	seen := s.want(200, "", b.token, "GET", "/v1/positions", nil)
	if !equal(seen, object{"now": now, "self": object{"state": "active", "since": now}, "peers": []any{
		object{"id": a.id, "state": "active", "since": now, "box": sealed, "receivedAt": now},
	}}) {
		t.Fatalf("b sees %v", seen)
	}

	s.want(204, "", a.token, "PUT", "/v1/status", object{"state": "paused", "seconds": 3600})
	if peers := s.peers(b); !equal(peers, []any{
		object{"id": a.id, "state": "paused", "since": now, "until": now + 3600},
	}) {
		t.Fatalf("during the pause b sees %v", peers)
	}
	s.want(409, "not_active", a.token, "PUT", "/v1/positions", object{"positions": []object{{"to": b.id, "box": box()}}})
	s.want(204, "", a.token, "PUT", "/v1/status", object{"state": "active"})
	s.send(a, b, box())

	s.want(204, "", b.token, "DELETE", "/v1/shares/"+a.id, nil)
	if len(s.peers(a)) != 0 || len(s.peers(b)) != 0 {
		t.Fatal("still visible after the revocation")
	}
	if answer := s.send(a, b, box()); !equal(answer["notShared"], []any{b.id}) {
		t.Fatalf("answer %v, want b listed", answer)
	}

	s.want(204, "", a.token, "DELETE", "/v1/devices/me", nil)
	s.want(401, "unauthorized", a.token, "GET", "/v1/positions", nil)
}

func equal(a, b any) bool {
	x, _ := json.Marshal(a)
	y, _ := json.Marshal(b)
	return bytes.Equal(x, y)
}

func TestEveryCallNeedsAKnownToken(t *testing.T) {
	s := start(t)
	a := s.phone()
	for _, c := range [][2]string{
		{"DELETE", "/v1/devices/me"}, {"POST", "/v1/invites"}, {"GET", "/v1/shares"},
		{"POST", "/v1/shares/" + a.id + "/confirm"}, {"DELETE", "/v1/shares/" + a.id},
		{"PUT", "/v1/status"}, {"PUT", "/v1/positions"}, {"GET", "/v1/positions"},
	} {
		for _, token := range []string{"", random(32), a.id, "zz", a.token[:62], strings.ToUpper(a.token)} {
			s.want(401, "unauthorized", token, c[0], c[1], nil)
		}
	}
	request := httptest.NewRequest("GET", "/v1/shares", nil)
	request.Header.Set("Authorization", a.token)
	recorder := httptest.NewRecorder()
	s.http.ServeHTTP(recorder, request)
	if recorder.Code != 401 {
		t.Fatal("token accepted without Bearer")
	}
}

func TestAThirdPhoneLearnsNothing(t *testing.T) {
	s := start(t)
	a, b, c := s.phone(), s.phone(), s.phone()
	s.share(a, b)
	s.send(a, b, box())
	s.want(200, "", c.token, "POST", "/v1/shares/"+a.id+"/confirm", nil)
	if len(s.peers(c)) != 0 {
		t.Fatal("c sees someone who never confirmed")
	}
	if answer := s.send(c, b, box()); len(answer["notShared"].([]any)) != 1 {
		t.Fatal("c stored a position for b")
	}
	s.want(204, "", c.token, "DELETE", "/v1/shares/"+b.id, nil)
	if len(s.peers(b)) != 1 {
		t.Fatal("c ended a share between a and b")
	}
}

func TestBadRequests(t *testing.T) {
	s := start(t)
	a, b := s.phone(), s.phone()
	s.share(a, b)
	position := func(to, sealed string) object { return object{"positions": []object{{"to": to, "box": sealed}}} }
	short := base64.StdEncoding.EncodeToString(make([]byte, 135))
	long := base64.StdEncoding.EncodeToString(make([]byte, 137))
	many := make([]object, 101)
	for i := range many {
		many[i] = object{"to": b.id, "box": box()}
	}
	for name, c := range map[string]struct {
		method, path string
		body         any
	}{
		"no body":              {"PUT", "/v1/status", nil},
		"not JSON":             {"PUT", "/v1/status", "{"},
		"two values":           {"PUT", "/v1/status", `{"order":1000000,"state":"active"}{}`},
		"unknown field":        {"PUT", "/v1/status", `{"order":1000000,"state":"active","name":"x"}`},
		"unknown state":        {"PUT", "/v1/status", object{"state": "asleep"}},
		"end without a pause":  {"PUT", "/v1/status", object{"state": "active", "seconds": 60}},
		"pause of no length":   {"PUT", "/v1/status", object{"state": "paused", "seconds": 0}},
		"endless number":       {"PUT", "/v1/status", object{"state": "paused", "seconds": 1 << 40}},
		"no order":             {"PUT", "/v1/status", `{"state":"active"}`},
		"order zero":           {"PUT", "/v1/status", object{"order": 0, "state": "active"}},
		"order beyond JSON":    {"PUT", "/v1/status", object{"order": 1 << 53, "state": "active"}},
		"unordered positions":  {"PUT", "/v1/positions", `{"positions":[{"to":"` + b.id + `","box":"` + box() + `"}]}`},
		"no positions":         {"PUT", "/v1/positions", object{}},
		"too many positions":   {"PUT", "/v1/positions", object{"positions": many}},
		"short box":            {"PUT", "/v1/positions", position(b.id, short)},
		"long box":             {"PUT", "/v1/positions", position(b.id, long)},
		"box not base64":       {"PUT", "/v1/positions", position(b.id, "***")},
		"recipient not an id":  {"PUT", "/v1/positions", position("bob", box())},
		"uppercase recipient":  {"PUT", "/v1/positions", position(strings.Repeat("AB", 16), box())},
		"confirm a bad id":     {"POST", "/v1/shares/bob/confirm", nil},
		"revoke a bad id":      {"DELETE", "/v1/shares/bob", nil},
		"register without id":  {"POST", "/v1/devices", object{"invite": random(32), "token": random(32)}},
		"register short token": {"POST", "/v1/devices", object{"invite": random(32), "id": random(16), "token": random(31)}},
	} {
		t.Run(name, func(t *testing.T) {
			s := &service{T: t, store: s.store, http: s.http, now: s.now, log: s.log}
			s.want(400, "bad_request", a.token, c.method, c.path, c.body)
		})
	}
	s.want(413, "too_large", a.token, "PUT", "/v1/positions", `{"positions":"`+strings.Repeat("x", 64<<10)+`"}`)
	s.want(413, "too_large", "", "POST", "/v1/devices", `{"invite":"`+strings.Repeat("x", 1<<10)+`"}`)
	s.want(404, "not_found", a.token, "POST", "/v1/shares/"+random(16)+"/confirm", nil)
	s.want(404, "not_found", "", "GET", "/", nil)
	s.want(404, "not_found", a.token, "PATCH", "/v1/status", nil)
}

func TestALateRequestIsToldTheLastOrder(t *testing.T) {
	s := start(t)
	a := s.phone()
	s.want(204, "", a.token, "PUT", "/v1/status", object{"order": 1 << 40, "state": "paused"})
	answer := s.want(409, "out_of_order", a.token, "PUT", "/v1/status", object{"order": 5, "state": "active"})
	if answer["last"] != float64(1<<40) {
		t.Fatalf("answer %v", answer)
	}
}

func TestRequestsLeaveNoTraceInTheLog(t *testing.T) {
	s := start(t)
	a, b := s.phone(), s.phone()
	s.share(a, b)
	s.send(a, b, box())
	s.call("wrong", "GET", "/v1/positions", nil)
	if s.log.Len() != 0 {
		t.Fatalf("log: %s", s.log)
	}
	s.store.Close()
	s.want(500, "internal", a.token, "POST", "/v1/shares/"+b.id+"/confirm", nil)
	text := s.log.String()
	if text == "" {
		t.Fatal("a server fault must be logged")
	}
	for _, secret := range []string{a.id, a.token, b.id, "192.0.2.1"} {
		if strings.Contains(text, secret) {
			t.Fatalf("the log contains %q: %s", secret, text)
		}
	}
}

func TestPauseWinsAgainstPositionsOnTheirWay(t *testing.T) {
	s := start(t)
	a, b := s.phone(), s.phone()
	s.share(a, b)
	first := lastOrder.Add(100) - 99
	var group sync.WaitGroup
	for i := range int64(20) {
		group.Go(func() {
			s.call(a.token, "PUT", "/v1/status", object{"order": first + 2*i, "state": "active"})
			s.call(a.token, "PUT", "/v1/positions",
				object{"order": first + 2*i + 1, "positions": []object{{"to": b.id, "box": box()}}})
		})
	}
	group.Go(func() { s.call(a.token, "PUT", "/v1/status", object{"order": first + 99, "state": "paused"}) })
	group.Wait()
	if peer := s.peers(b)[0].(map[string]any); peer["state"] != "paused" || peer["box"] != nil {
		t.Fatalf("b sees %v", peer)
	}
}
