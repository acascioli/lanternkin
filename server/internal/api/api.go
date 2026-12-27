// Package api answers the calls described in protocol/README.md.
package api

import (
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/acascioli/porchlight/server/internal/store"
)

const (
	boxSize      = 136
	maxBody      = 64 << 10
	maxStranger  = 1 << 10 // a registration, the only body read without a token
	maxPositions = 100
	maxOrder     = 1<<53 - 1 // the largest integer that every JSON reader keeps
	maxPause     = 366 * 24 * 60 * 60
	inviteLife   = 10 * time.Minute
)

type server struct {
	store *store.Store
	now   func() time.Time
	log   *log.Logger
	limit limiter
	push  Pusher
}

// failure is an error that the phone is told about.
type failure struct {
	status int
	code   string
}

func (f failure) Error() string { return f.code }

var (
	badRequest   = failure{http.StatusBadRequest, "bad_request"}
	unauthorized = failure{http.StatusUnauthorized, "unauthorized"}
	notFound     = failure{http.StatusNotFound, "not_found"}
	tooLarge     = failure{http.StatusRequestEntityTooLarge, "too_large"}
	// Not 429: the apps drop a request refused with 4xx, and repeat it after 5xx.
	busy = failure{http.StatusServiceUnavailable, "busy"}

	storeFailures = map[error]failure{
		store.ErrInvite:       {http.StatusForbidden, "invalid_invite"},
		store.ErrDeviceExists: {http.StatusConflict, "device_exists"},
		store.ErrNotFound:     notFound,
		store.ErrNotActive:    {http.StatusConflict, "not_active"},
	}
)

type (
	object map[string]any
	// handler returns the status and the body of a successful answer.
	handler       func(r *http.Request) (int, any, error)
	authenticated func(r *http.Request, id store.ID) (int, any, error)
)

// New answers the phones. Without a pusher nobody can be asked for a position, and
// those calls do not exist: this tells the apps not to offer it.
func New(s *store.Store, now func() time.Time, faults *log.Logger, pusher Pusher) http.Handler {
	srv := &server{s, now, faults, limiter{phones: map[store.ID]allowance{}}, pusher}
	mux := http.NewServeMux()
	open := func(pattern string, h handler) { mux.Handle(pattern, srv.answer(pattern, maxStranger, h)) }
	private := func(pattern string, h authenticated) {
		mux.Handle(pattern, srv.answer(pattern, maxBody, srv.authenticate(srv.limited(h))))
	}
	// A phone can always stop sharing, whatever it did before.
	stopping := func(pattern string, h authenticated) {
		mux.Handle(pattern, srv.answer(pattern, maxBody, srv.authenticate(h)))
	}

	open("POST /v1/devices", srv.register)
	stopping("DELETE /v1/devices/me", srv.deleteDevice)
	private("POST /v1/invites", srv.invite)
	private("GET /v1/shares", srv.shares)
	private("POST /v1/shares/{id}/confirm", srv.confirm)
	stopping("DELETE /v1/shares/{id}", srv.revoke)
	stopping("PUT /v1/status", srv.setStatus)
	private("PUT /v1/positions", srv.putPositions)
	private("GET /v1/positions", srv.positions)
	if pusher != nil {
		private("PUT /v1/wake", srv.setWake)
		private("POST /v1/asks", srv.asks)
	}
	open("/", func(*http.Request) (int, any, error) { return 0, nil, notFound })
	return mux
}

// answer writes the result of h. Only faults of the server are logged, with
// the pattern of the call: never its address, path, body or token.
func (s *server) answer(pattern string, limit int64, h handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		r.Body = http.MaxBytesReader(w, r.Body, limit)
		status, body, err := h(r)
		if err != nil {
			f := explain(err)
			if f.status == http.StatusInternalServerError {
				s.log.Printf("%s: %v", pattern, err)
			}
			answer := object{"error": f.code}
			var late *store.OutOfOrderError
			if errors.As(err, &late) {
				answer["last"] = late.Last
			}
			status, body = f.status, answer
		}
		w.Header().Set("Cache-Control", "no-store")
		if body == nil {
			w.WriteHeader(status)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		json.NewEncoder(w).Encode(body)
	})
}

func explain(err error) failure {
	var f failure
	if errors.As(err, &f) {
		return f
	}
	var late *store.OutOfOrderError
	if errors.As(err, &late) {
		return failure{http.StatusConflict, "out_of_order"}
	}
	for known, f := range storeFailures {
		if errors.Is(err, known) {
			return f
		}
	}
	return failure{http.StatusInternalServerError, "internal"}
}

func (s *server) authenticate(h authenticated) handler {
	return func(r *http.Request) (int, any, error) {
		text, bearer := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		token, err := decodeHex(text, 32)
		if !bearer || err != nil {
			return 0, nil, unauthorized
		}
		id, err := s.store.Authenticate(token)
		if errors.Is(err, store.ErrNotFound) {
			return 0, nil, unauthorized
		}
		if err != nil {
			return 0, nil, err
		}
		return h(r, id)
	}
}

func (s *server) limited(h authenticated) authenticated {
	return func(r *http.Request, id store.ID) (int, any, error) {
		if !s.limit.allow(id, s.now()) {
			return 0, nil, busy
		}
		return h(r, id)
	}
}

func (s *server) register(r *http.Request) (int, any, error) {
	var request struct{ Invite, ID, Token string }
	if err := read(r, &request); err != nil {
		return 0, nil, err
	}
	invite, inviteErr := decodeHex(request.Invite, 32)
	id, idErr := decodeID(request.ID)
	token, tokenErr := decodeHex(request.Token, 32)
	if err := errors.Join(inviteErr, idErr, tokenErr); err != nil {
		return 0, nil, err
	}
	created, err := s.store.Register(invite, id, token)
	if created {
		return http.StatusCreated, object{}, err
	}
	return http.StatusOK, object{}, err
}

func (s *server) deleteDevice(_ *http.Request, id store.ID) (int, any, error) {
	return http.StatusNoContent, nil, s.store.DeleteDevice(id)
}

func (s *server) invite(*http.Request, store.ID) (int, any, error) {
	code, expires, err := s.store.NewInvite(inviteLife)
	return http.StatusCreated, object{"invite": hex.EncodeToString(code), "expiresAt": expires.Unix()}, err
}

func (s *server) shares(_ *http.Request, id store.ID) (int, any, error) {
	shares, err := s.store.Shares(id)
	list := []object{}
	for _, share := range shares {
		list = append(list, object{
			"id": encodeID(share.ID), "confirmedByMe": share.ConfirmedByMe, "confirmedByPeer": share.ConfirmedByPeer,
		})
	}
	return http.StatusOK, object{"now": s.now().Unix(), "shares": list}, err
}

func (s *server) confirm(r *http.Request, id store.ID) (int, any, error) {
	peer, err := decodeID(r.PathValue("id"))
	if err != nil {
		return 0, nil, err
	}
	active, err := s.store.Confirm(id, peer)
	return http.StatusOK, object{"active": active}, err
}

func (s *server) revoke(r *http.Request, id store.ID) (int, any, error) {
	peer, err := decodeID(r.PathValue("id"))
	if err != nil {
		return 0, nil, err
	}
	return http.StatusNoContent, nil, s.store.Revoke(id, peer)
}

func (s *server) setStatus(r *http.Request, id store.ID) (int, any, error) {
	var request struct {
		Order   int64
		State   store.State
		Seconds *int64
	}
	if err := read(r, &request); err != nil {
		return 0, nil, err
	}
	if request.Order < 1 || request.Order > maxOrder {
		return 0, nil, badRequest
	}
	switch request.State {
	case store.Active, store.Paused, store.Blocked:
	default:
		return 0, nil, badRequest
	}
	var until time.Time
	if length := request.Seconds; length != nil {
		if request.State != store.Paused || *length < 1 || *length > maxPause {
			return 0, nil, badRequest
		}
		until = s.now().Add(time.Duration(*length) * time.Second)
	}
	return http.StatusNoContent, nil, s.store.SetStatus(id, request.Order, request.State, until)
}

func (s *server) putPositions(r *http.Request, id store.ID) (int, any, error) {
	var request struct {
		Order     int64
		Positions []struct {
			To  string
			Box []byte
		}
	}
	if err := read(r, &request); err != nil {
		return 0, nil, err
	}
	if request.Order < 1 || request.Order > maxOrder || len(request.Positions) == 0 || len(request.Positions) > maxPositions {
		return 0, nil, badRequest
	}
	var positions []store.Sealed
	for _, p := range request.Positions {
		to, err := decodeID(p.To)
		if err != nil || len(p.Box) != boxSize {
			return 0, nil, badRequest
		}
		positions = append(positions, store.Sealed{To: to, Box: p.Box})
	}
	notShared, err := s.store.PutPositions(id, request.Order, positions)
	list := []string{}
	for _, peer := range notShared {
		list = append(list, encodeID(peer))
	}
	return http.StatusOK, object{"notShared": list}, err
}

func (s *server) positions(_ *http.Request, id store.ID) (int, any, error) {
	self, peers, err := s.store.Positions(id)
	list := []object{}
	for _, peer := range peers {
		item := describe(peer.Status)
		item["id"] = encodeID(peer.ID)
		if peer.Box != nil {
			item["box"], item["receivedAt"] = peer.Box, peer.ReceivedAt.Unix()
		}
		list = append(list, item)
	}
	return http.StatusOK, object{"now": s.now().Unix(), "self": describe(self), "peers": list}, err
}

func describe(status store.Status) object {
	o := object{"state": status.State, "since": status.Since.Unix()}
	if !status.Until.IsZero() {
		o["until"] = status.Until.Unix()
	}
	return o
}

// read accepts exactly one JSON object with known fields.
func read(r *http.Request, into any) error {
	decoder := json.NewDecoder(r.Body)
	decoder.DisallowUnknownFields()
	err := decoder.Decode(into)
	if err == nil {
		if _, err = decoder.Token(); errors.Is(err, io.EOF) {
			return nil
		}
	}
	var big *http.MaxBytesError
	if errors.As(err, &big) {
		return tooLarge
	}
	return badRequest
}

func decodeHex(text string, size int) ([]byte, error) {
	b, err := hex.DecodeString(text)
	if err != nil || len(b) != size || hex.EncodeToString(b) != text {
		return nil, badRequest
	}
	return b, nil
}

func decodeID(text string) (store.ID, error) {
	b, err := decodeHex(text, 16)
	if err != nil {
		return store.ID{}, err
	}
	return store.ID(b), nil
}

func encodeID(id store.ID) string { return hex.EncodeToString(id[:]) }
