package api

import (
	"bytes"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/acascioli/porchlight/server/internal/store"
)

// Run one with: go test ./internal/api -run '^$' -fuzz FuzzRequest -fuzztime 5m
// Without -fuzz only the seeds are tried, as ordinary tests.

func sealed(mark byte) string {
	return base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{mark}, boxSize))
}

// FuzzRequest sends anything to any call, with and without a token: the answer
// is always well formed, never a fault of the server, and nothing is logged.
func FuzzRequest(f *testing.F) {
	id := hex.EncodeToString(bytes.Repeat([]byte{7}, 16))
	secret := hex.EncodeToString(bytes.Repeat([]byte{7}, 32))
	f.Add(uint8(0), "", []byte(`{"invite":"`+secret+`","id":"`+id+`","token":"`+secret+`"}`), false, "")
	f.Add(uint8(1), "", []byte(nil), true, "")
	f.Add(uint8(4), id, []byte(nil), true, "")
	f.Add(uint8(5), "%2e%2e%2fme", []byte(nil), true, "")
	f.Add(uint8(6), "", []byte(`{"order":1,"state":"paused","seconds":60}`), true, "")
	f.Add(uint8(7), "", []byte(`{"order":1,"positions":[{"to":"`+id+`","box":"`+sealed(1)+`"}]}`), true, "")
	f.Add(uint8(9), "", []byte(`{"token":"`+secret+`","alerts":true}`), true, "")
	f.Add(uint8(9), "", []byte(`{"token":null}`), true, "")
	f.Add(uint8(10), "", []byte(`{"ids":["`+id+`"],"alert":true}`), true, "")
	f.Add(uint8(3), "", []byte(nil), false, "Bearer "+secret)
	calls := []struct{ method, path string }{
		{"POST", "/v1/devices"}, {"DELETE", "/v1/devices/me"}, {"POST", "/v1/invites"}, {"GET", "/v1/shares"},
		{"POST", "/v1/shares/*/confirm"}, {"DELETE", "/v1/shares/*"}, {"PUT", "/v1/status"}, {"PUT", "/v1/positions"},
		{"GET", "/v1/positions"}, {"PUT", "/v1/wake"}, {"POST", "/v1/asks"}, {"GET", "/*"},
	}
	f.Fuzz(func(t *testing.T, call uint8, inPath string, body []byte, known bool, authorization string) {
		s := start(t)
		one := s.phone()
		c := calls[int(call)%len(calls)]
		request := httptest.NewRequest(c.method, "/", bytes.NewReader(body))
		// Set by hand: a path that a real client could not write must not stop the test.
		request.URL.Path = string(bytes.ReplaceAll([]byte(c.path), []byte("*"), []byte(inPath)))
		if known {
			authorization = "Bearer " + one.token
		}
		request.Header.Set("Authorization", authorization)
		recorder := httptest.NewRecorder()
		s.http.ServeHTTP(recorder, request)

		if recorder.Code >= 500 {
			t.Errorf("%s %q %q: status %d", c.method, request.URL.Path, body, recorder.Code)
		}
		if s.log.Len() > 0 {
			t.Errorf("%s %q %q: logged %q", c.method, request.URL.Path, body, s.log)
		}
		redirect := recorder.Code >= 300 && recorder.Code < 400
		if recorder.Body.Len() > 0 && !redirect && !json.Valid(recorder.Body.Bytes()) && recorder.Code != http.StatusMethodNotAllowed {
			t.Errorf("%s %q: the answer is not JSON: %q", c.method, request.URL.Path, recorder.Body)
		}
		if !known && recorder.Code < 300 {
			t.Errorf("%s %q %q: a stranger got %d", c.method, request.URL.Path, body, recorder.Code)
		}
	})
}

// FuzzPrivacy lets four phones do anything in any order and compares every
// reading with a plain model: nobody ever receives a box that was not meant for
// them, that was withdrawn, or from somebody they do not share with.
func FuzzPrivacy(f *testing.F) {
	// Each step is two bytes: what, and who with whom.
	f.Add([]byte{0, 0x01, 0, 0x10, 1, 0x01, 2, 0x10})
	f.Add([]byte{0, 0x01, 0, 0x10, 1, 0x01, 3, 0x10, 2, 0x10, 0, 0x01, 2, 0x10})
	f.Add([]byte{0, 0x01, 0, 0x10, 1, 0x01, 4, 0x00, 2, 0x10, 5, 0x00, 2, 0x10})
	f.Add([]byte{0, 0x01, 0, 0x10, 0, 0x02, 1, 0x01, 1, 0x02, 2, 0x20, 6, 0x00, 2, 0x10})
	f.Add([]byte{0, 0x01, 0, 0x10, 1, 0x01, 7, 0x00, 2, 0x10})
	f.Fuzz(func(t *testing.T, steps []byte) {
		const phones = 4
		s := start(t)
		type pair struct{ from, to int }
		var all [phones]phone
		for i := range all {
			all[i] = s.phone()
		}
		agreed, box := map[pair]bool{}, map[pair]string{}
		var stopped, deleted [phones]bool
		withdraw := func(who int) {
			for p := range box {
				if p.from == who {
					delete(box, p)
				}
			}
		}
		for i := 0; i+1 < len(steps) && i < 120; i += 2 {
			from, to := int(steps[i+1]>>4)%phones, int(steps[i+1]&15)%phones
			me, other := all[from], all[to]
			// Otherwise so many readings would use up the allowance of a phone.
			s.now = s.now.Add(time.Minute)
			if deleted[from] {
				s.want(401, "unauthorized", me.token, "GET", "/v1/positions", nil)
				continue
			}
			switch steps[i] % 8 {
			case 0: // agree
				status, _ := s.call(me.token, "POST", "/v1/shares/"+other.id+"/confirm", nil)
				if ok := from != to && !deleted[to]; ok != (status == 200) {
					t.Fatalf("step %d: confirm answered %d", i, status)
				} else if ok {
					agreed[pair{from, to}] = true
				}
			case 1: // send
				content := sealed(byte(i + 1))
				status, _ := s.call(me.token, "PUT", "/v1/positions", object{"positions": []object{{"to": other.id, "box": content}}})
				if stopped[from] != (status == 409) {
					t.Fatalf("step %d: sending answered %d", i, status)
				}
				if status == 200 && agreed[pair{from, to}] && agreed[pair{to, from}] {
					box[pair{from, to}] = content
				}
			case 2: // read, checked below
			case 3: // stop sharing with somebody
				s.want(204, "", me.token, "DELETE", "/v1/shares/"+other.id, nil)
				for _, p := range []pair{{from, to}, {to, from}} {
					delete(agreed, p)
					delete(box, p)
				}
			case 4, 5: // pause, or lose the permission
				state := []store.State{store.Paused, store.Blocked}[steps[i]%2]
				s.want(204, "", me.token, "PUT", "/v1/status", object{"state": state})
				stopped[from] = true
				withdraw(from)
			case 6: // start again
				s.want(204, "", me.token, "PUT", "/v1/status", object{"state": store.Active})
				stopped[from] = false
			case 7: // leave the server
				s.want(204, "", me.token, "DELETE", "/v1/devices/me", nil)
				deleted[from] = true
				for i := range all {
					for _, p := range []pair{{from, i}, {i, from}} {
						delete(agreed, p)
						delete(box, p)
					}
				}
			}
			for reader := range all {
				if deleted[reader] {
					continue
				}
				answer := s.want(200, "", all[reader].token, "GET", "/v1/positions", nil)
				seen := map[string]map[string]any{}
				for _, peer := range answer["peers"].([]any) {
					peer := peer.(map[string]any)
					seen[peer["id"].(string)] = peer
				}
				for sender := range all {
					shared := agreed[pair{sender, reader}] && agreed[pair{reader, sender}] && !stopped[reader]
					peer, isThere := seen[all[sender].id]
					if isThere != shared {
						t.Fatalf("step %d: %d sees %d: %v, want %v", i, reader, sender, isThere, shared)
					}
					want := ""
					if shared {
						want = box[pair{sender, reader}]
					}
					got, _ := peer["box"].(string)
					if got != want {
						t.Fatalf("step %d: %d reads the wrong box of %d", i, reader, sender)
					}
				}
			}
		}
		if s.log.Len() > 0 {
			t.Errorf("logged %q", s.log)
		}
	})
}
