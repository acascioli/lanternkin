package api

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"sync"
	"time"

	"github.com/acascioli/porchlight/server/internal/push"
	"github.com/acascioli/porchlight/server/internal/store"
)

const (
	// Apple does not promise a length.
	maxWakeToken = 100
	// Less than the time in which every answer must be written.
	askTimeout = 10 * time.Second
)

// Pusher reaches a phone through its maker.
type Pusher interface {
	Wake(ctx context.Context, token []byte) error
	Alert(ctx context.Context, token []byte) error
}

func (s *server) setWake(r *http.Request, id store.ID) (int, any, error) {
	var request struct {
		Token  json.RawMessage // raw, to tell null from a missing field
		Alerts bool
	}
	if err := read(r, &request); err != nil {
		return 0, nil, err
	}
	var text *string
	if request.Token == nil || json.Unmarshal(request.Token, &text) != nil {
		return 0, nil, badRequest
	}
	if text == nil {
		return http.StatusNoContent, nil, s.store.SetWake(id, nil, false)
	}
	size := len(*text) / 2
	if size < 1 || size > maxWakeToken {
		return 0, nil, badRequest
	}
	token, err := decodeHex(*text, size)
	if err != nil {
		return 0, nil, err
	}
	return http.StatusNoContent, nil, s.store.SetWake(id, token, request.Alerts)
}

func (s *server) asks(r *http.Request, id store.ID) (int, any, error) {
	var request struct {
		IDs   []string
		Alert bool
	}
	if err := read(r, &request); err != nil {
		return 0, nil, err
	}
	if len(request.IDs) == 0 || len(request.IDs) > maxPositions {
		return 0, nil, badRequest
	}
	var peers []store.ID
	for _, text := range request.IDs {
		peer, err := decodeID(text)
		if err != nil {
			return 0, nil, err
		}
		peers = append(peers, peer)
	}
	// The request is carried out even if who asked closes the app meanwhile.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), askTimeout)
	defer cancel()
	list := make([]object, len(peers))
	var group sync.WaitGroup
	for i, peer := range peers {
		group.Go(func() {
			result, asked := s.ask(ctx, id, peer, request.Alert)
			list[i] = object{"id": encodeID(peer), "result": result}
			if !asked.IsZero() {
				list[i]["askedAt"] = asked.Unix()
			}
		})
	}
	group.Wait()
	return http.StatusOK, object{"now": s.now().Unix(), "asks": list}, nil
}

// ask returns what the phone is told, and when the last request left.
// "unavailable" does not say why.
func (s *server) ask(ctx context.Context, from, to store.ID, alert bool) (string, time.Time) {
	if s.push == nil {
		return "unavailable", time.Time{}
	}
	kind, send := store.Wake, s.push.Wake
	if alert {
		kind, send = store.Alert, s.push.Alert
	}
	turn, err := s.store.Reserve(from, to, kind)
	switch {
	case errors.Is(err, store.ErrRecent):
		return "recent", turn.Asked
	case errors.Is(err, store.ErrUnavailable):
		return "unavailable", time.Time{}
	case err != nil:
		s.log.Printf("asks: %v", err)
		return "failed", time.Time{}
	}
	// No transaction is open here: a slow Apple must not stop the others.
	err = send(ctx, turn.Token)
	if err == nil {
		return "sent", turn.Asked
	}
	s.log.Printf("asks: %v", err)
	result, undo := "failed", s.store.Release
	if errors.Is(err, push.ErrDead) {
		result, undo = "unavailable", s.store.ForgetWake
	}
	if err := undo(turn); err != nil {
		s.log.Printf("asks: %v", err)
	}
	return result, time.Time{}
}
