package api

import (
	"testing"
	"time"
)

func TestAPhoneThatAsksTooMuchMustWait(t *testing.T) {
	s := start(t)
	a, b := s.phone(), s.phone()
	s.share(a, b)
	used := 1 // the confirmation
	for ; used < limitBurst; used++ {
		s.want(200, "", a.token, "GET", "/v1/positions", nil)
	}
	s.want(503, "busy", a.token, "GET", "/v1/positions", nil)
	s.want(503, "busy", a.token, "PUT", "/v1/positions", object{"positions": []object{{"to": b.id, "box": box()}}})

	// The others do not notice.
	s.want(200, "", b.token, "GET", "/v1/positions", nil)

	s.now = s.now.Add(limitRefill)
	s.want(200, "", a.token, "GET", "/v1/positions", nil)
	s.want(503, "busy", a.token, "GET", "/v1/positions", nil)
}

func TestStoppingIsNeverLimited(t *testing.T) {
	s := start(t)
	a, b := s.phone(), s.phone()
	s.share(a, b)
	for used := 1; used < limitBurst; used++ {
		s.want(200, "", a.token, "GET", "/v1/positions", nil)
	}
	s.want(503, "busy", a.token, "GET", "/v1/positions", nil)

	s.want(204, "", a.token, "PUT", "/v1/status", object{"state": "paused"})
	s.want(204, "", a.token, "DELETE", "/v1/shares/"+b.id, nil)
	s.want(204, "", a.token, "DELETE", "/v1/devices/me", nil)
}

func TestTheAllowanceNeverExceedsTheBurst(t *testing.T) {
	s := start(t)
	a := s.phone()
	s.want(200, "", a.token, "GET", "/v1/positions", nil)
	s.now = s.now.Add(30 * 24 * time.Hour)
	for range limitBurst {
		s.want(200, "", a.token, "GET", "/v1/positions", nil)
	}
	s.want(503, "busy", a.token, "GET", "/v1/positions", nil)
}

func TestAClockSetBackDoesNotLockAPhoneOut(t *testing.T) {
	s := start(t)
	a := s.phone()
	s.want(200, "", a.token, "GET", "/v1/positions", nil)
	s.now = s.now.Add(-48 * time.Hour)
	for range limitBurst - 1 {
		s.want(200, "", a.token, "GET", "/v1/positions", nil)
	}
	s.now = s.now.Add(limitRefill)
	s.want(200, "", a.token, "GET", "/v1/positions", nil)
}
