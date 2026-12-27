package api

import (
	"context"
	"encoding/hex"
	"errors"
	"fmt"
	"log"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/acascioli/porchlight/server/internal/push"
	"github.com/acascioli/porchlight/server/internal/store"
)

// fakeApple records what is asked, and answers what the test wants.
type fakeApple struct {
	mu            sync.Mutex
	wakes, alerts []string
	err           error
	hold          chan struct{}
}

func (f *fakeApple) Wake(ctx context.Context, token []byte) error {
	return f.take(ctx, &f.wakes, token)
}
func (f *fakeApple) Alert(ctx context.Context, token []byte) error {
	return f.take(ctx, &f.alerts, token)
}

func (f *fakeApple) take(ctx context.Context, list *[]string, token []byte) error {
	f.mu.Lock()
	*list = append(*list, hex.EncodeToString(token))
	err, hold := f.err, f.hold
	f.mu.Unlock()
	if hold != nil {
		select {
		case <-hold:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	return err
}

func (s *service) withApple() *fakeApple {
	apple := &fakeApple{}
	s.http = New(s.store, func() time.Time { return s.now }, log.New(s.log, "", 0), apple)
	return apple
}

func (s *service) wake(p phone) string {
	s.Helper()
	token := random(32)
	s.want(204, "", p.token, "PUT", "/v1/wake", object{"token": token, "alerts": true})
	return token
}

func (s *service) ask(from phone, alert bool, to ...phone) []string {
	s.Helper()
	ids := []string{}
	for _, p := range to {
		ids = append(ids, p.id)
	}
	answer := s.want(200, "", from.token, "POST", "/v1/asks", object{"ids": ids, "alert": alert})
	var results []string
	for i, item := range answer["asks"].([]any) {
		one := item.(map[string]any)
		if one["id"] != ids[i] {
			s.Fatalf("answers out of order: %v", answer)
		}
		results = append(results, one["result"].(string))
	}
	return results
}

func (s *service) results(got []string, want ...string) {
	s.Helper()
	if strings.Join(got, " ") != strings.Join(want, " ") {
		s.Fatalf("got %v, want %v", got, want)
	}
}

func TestAskingForAFreshPosition(t *testing.T) {
	s := start(t)
	apple := s.withApple()
	a, b, c := s.phone(), s.phone(), s.phone()
	s.share(a, b)
	token := s.wake(b)
	s.wake(c)

	s.results(s.ask(a, false, b, c), "sent", "unavailable")
	first := s.now.Unix()
	s.now = s.now.Add(time.Minute)
	again := s.want(200, "", a.token, "POST", "/v1/asks", object{"ids": []string{b.id}})
	if one := again["asks"].([]any)[0].(map[string]any); one["result"] != "recent" || one["askedAt"] != float64(first) || again["now"] != float64(first+60) {
		t.Fatalf("answer %v", again)
	}
	s.results(s.ask(a, true, b), "sent")
	if len(apple.wakes) != 1 || apple.wakes[0] != token || len(apple.alerts) != 1 || apple.alerts[0] != token {
		t.Fatalf("wakes %v, alerts %v", apple.wakes, apple.alerts)
	}
	if s.log.Len() != 0 {
		t.Fatalf("log: %s", s.log)
	}
}

// The apps hide the button when they get this answer. Otherwise they would blame the other phone.
// They find out with an empty list, which wakes nobody.
func TestWithoutAKeyNobodyCanBeAsked(t *testing.T) {
	s := start(t)
	a, b := s.phone(), s.phone()
	s.share(a, b)
	s.want(404, "not_found", b.token, "PUT", "/v1/wake", object{"token": random(32), "alerts": true})
	s.want(404, "not_found", a.token, "POST", "/v1/asks", object{"ids": []string{b.id}, "alert": false})
	s.want(404, "not_found", a.token, "POST", "/v1/asks", object{"ids": []string{}, "alert": false})
}

func TestAnEmptyListTellsThatThereIsAKey(t *testing.T) {
	s := start(t)
	s.withApple()
	s.want(400, "bad_request", s.phone().token, "POST", "/v1/asks", object{"ids": []string{}, "alert": false})
}

func TestAPausedPhoneIsNotAsked(t *testing.T) {
	s := start(t)
	apple := s.withApple()
	a, b := s.phone(), s.phone()
	s.share(a, b)
	s.wake(b)
	s.want(204, "", b.token, "PUT", "/v1/status", object{"state": "paused"})
	s.results(s.ask(a, false, b), "unavailable")
	s.results(s.ask(a, true, b), "unavailable")
	if len(apple.wakes)+len(apple.alerts) != 0 {
		t.Fatal("a paused phone was asked")
	}
}

func TestAppleRefusing(t *testing.T) {
	s := start(t)
	apple := s.withApple()
	a, b := s.phone(), s.phone()
	s.share(a, b)
	token := s.wake(b)

	apple.err = errors.New("Apple refused: 503 ServiceUnavailable")
	s.results(s.ask(a, false, b), "failed")
	if text := s.log.String(); !strings.Contains(text, "ServiceUnavailable") || strings.Contains(text, token) || strings.Contains(text, b.id) {
		t.Fatalf("log: %s", text)
	}
	apple.err = nil
	s.results(s.ask(a, false, b), "sent")

	s.now = s.now.Add(store.WakeGap)
	apple.err = fmt.Errorf("%w: DeviceTokenNotForTopic", push.ErrDead)
	s.results(s.ask(a, false, b), "unavailable")
	// A wrong APNS_TOPIC looks like this: whoever runs the server has to see it.
	if text := s.log.String(); !strings.Contains(text, "DeviceTokenNotForTopic") || strings.Contains(text, token) || strings.Contains(text, b.id) {
		t.Fatalf("log: %s", text)
	}
	apple.err = nil
	s.results(s.ask(a, false, b), "unavailable")
	s.wake(b)
	s.now = s.now.Add(store.WakeGap)
	s.results(s.ask(a, false, b), "sent")
}

func TestASlowAppleDoesNotStopTheOthers(t *testing.T) {
	s := start(t)
	apple := s.withApple()
	apple.hold = make(chan struct{})
	a, b := s.phone(), s.phone()
	s.share(a, b)
	s.wake(b)
	done := make(chan int)
	go func() {
		status, _ := s.call(a.token, "POST", "/v1/asks", object{"ids": []string{b.id}, "alert": false})
		done <- status
	}()
	for waiting := true; waiting; time.Sleep(time.Millisecond) {
		apple.mu.Lock()
		waiting = len(apple.wakes) == 0
		apple.mu.Unlock()
	}
	s.want(200, "", b.token, "GET", "/v1/positions", nil)
	s.want(200, "", b.token, "PUT", "/v1/positions", object{"positions": []object{{"to": a.id, "box": box()}}})
	close(apple.hold)
	if status := <-done; status != 200 {
		t.Fatalf("status %d", status)
	}
}

func TestWakeAndAsksRefuseNonsense(t *testing.T) {
	s := start(t)
	s.withApple()
	a := s.phone()
	for _, body := range []any{`{}`, `{"token":""}`, `{"token":"xx"}`, `{"token":"AB"}`, `{"token":3}`, `{"token":"` + random(101) + `"}`, `{"token":null,"more":1}`} {
		s.want(400, "bad_request", a.token, "PUT", "/v1/wake", body)
	}
	for _, body := range []any{`{}`, `{"ids":[],"alert":false}`, `{"ids":["xx"],"alert":false}`, `{"ids":["` + strings.Repeat(random(16)+`","`, 100) + random(16) + `"]}`} {
		s.want(400, "bad_request", a.token, "POST", "/v1/asks", body)
	}
	s.want(204, "", a.token, "PUT", "/v1/wake", `{"token":null}`)
	s.want(401, "unauthorized", "", "PUT", "/v1/wake", `{"token":null}`)
	s.want(401, "unauthorized", "", "POST", "/v1/asks", `{"ids":[]}`)
}

func TestAPhoneCanStopBeingAsked(t *testing.T) {
	s := start(t)
	s.withApple()
	a, b := s.phone(), s.phone()
	s.share(a, b)
	s.wake(b)
	s.want(204, "", b.token, "PUT", "/v1/wake", `{"token":null}`)
	s.results(s.ask(a, false, b), "unavailable")
}
