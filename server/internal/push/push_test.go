package push

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"math/big"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type apple struct {
	*testing.T
	client  *Client
	key     *ecdsa.PrivateKey
	now     time.Time
	seen    []*http.Request
	bodies  []string
	answer  func(w http.ResponseWriter)
	service *httptest.Server
}

func start(t *testing.T) *apple {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		t.Fatal(err)
	}
	a := &apple{T: t, key: key, now: time.Unix(1_800_000_000, 0)}
	a.answer = func(w http.ResponseWriter) {}
	a.service = httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		a.seen, a.bodies = append(a.seen, r), append(a.bodies, string(body))
		a.answer(w)
	}))
	a.service.EnableHTTP2 = true
	a.service.StartTLS()
	t.Cleanup(a.service.Close)
	a.client, err = New(Config{
		Key: pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), KeyID: "KEY1234567", Team: "TEAM123456",
		Topic: "app.example", Server: a.service.URL,
	}, func() time.Time { return a.now })
	if err != nil {
		t.Fatal(err)
	}
	a.client.http.Transport = a.service.Client().Transport
	return a
}

var token = []byte{0xab, 0xcd, 0xef, 0x01, 0x23}

func (a *apple) refuse(status int, reason string) {
	a.answer = func(w http.ResponseWriter) {
		w.WriteHeader(status)
		io.WriteString(w, `{"reason":"`+reason+`"}`)
	}
}

func TestWakeIsSilent(t *testing.T) {
	a := start(t)
	if err := a.client.Wake(context.Background(), token); err != nil {
		t.Fatal(err)
	}
	r := a.seen[0]
	if r.ProtoMajor != 2 || r.Method != "POST" || r.URL.Path != "/3/device/abcdef0123" {
		t.Errorf("%s %s %s", r.Proto, r.Method, r.URL.Path)
	}
	for name, want := range map[string]string{
		"apns-push-type": "background", "apns-priority": "5", "apns-topic": "app.example",
		"apns-expiration": "1800000900", "apns-collapse-id": "",
	} {
		if got := r.Header.Get(name); got != want {
			t.Errorf("%s: got %q, want %q", name, got, want)
		}
	}
	if want := `{"aps":{"content-available":1}}`; a.bodies[0] != want {
		t.Errorf("body %s, want %s", a.bodies[0], want)
	}
}

func TestAlertIsWrittenByThePhone(t *testing.T) {
	a := start(t)
	if err := a.client.Alert(context.Background(), token); err != nil {
		t.Fatal(err)
	}
	r := a.seen[0]
	for name, want := range map[string]string{
		"apns-push-type": "alert", "apns-priority": "10", "apns-expiration": "1800003600", "apns-collapse-id": "ask",
	} {
		if got := r.Header.Get(name); got != want {
			t.Errorf("%s: got %q, want %q", name, got, want)
		}
	}
	want := `{"aps":{"alert":{"title-loc-key":"ask.title","loc-key":"ask.body"},"sound":"default"}}`
	if a.bodies[0] != want {
		t.Errorf("body %s, want %s", a.bodies[0], want)
	}
}

func TestSignatureIsReusedForFortyMinutes(t *testing.T) {
	a := start(t)
	send := func() string {
		if err := a.client.Wake(context.Background(), token); err != nil {
			t.Fatal(err)
		}
		return a.seen[len(a.seen)-1].Header.Get("Authorization")
	}
	first := send()
	a.now = a.now.Add(39 * time.Minute)
	if send() != first {
		t.Error("signed again too soon")
	}
	a.now = a.now.Add(2 * time.Minute)
	second := send()
	if second == first {
		t.Error("not signed again")
	}

	parts := strings.Split(strings.TrimPrefix(second, "bearer "), ".")
	if len(parts) != 3 {
		t.Fatalf("authorization %q", second)
	}
	var head struct{ Alg, Kid string }
	var claims struct {
		Iss string
		Iat int64
	}
	decode(t, parts[0], &head)
	decode(t, parts[1], &claims)
	if head.Alg != "ES256" || head.Kid != "KEY1234567" || claims.Iss != "TEAM123456" || claims.Iat != a.now.Unix() {
		t.Errorf("head %+v, claims %+v", head, claims)
	}
	signature, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil || len(signature) != 64 {
		t.Fatalf("signature of %d bytes, %v", len(signature), err)
	}
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if !ecdsa.Verify(&a.key.PublicKey, sum[:], new(big.Int).SetBytes(signature[:32]), new(big.Int).SetBytes(signature[32:])) {
		t.Error("signature not valid")
	}
}

func decode(t *testing.T, part string, into any) {
	t.Helper()
	b, err := base64.RawURLEncoding.DecodeString(part)
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(b, into); err != nil {
		t.Fatal(err)
	}
}

func TestOnlyADeadTokenIsReportedAsDead(t *testing.T) {
	a := start(t)
	for _, c := range []struct {
		status int
		reason string
		dead   bool
	}{
		{410, "Unregistered", true}, {410, "ExpiredToken", true}, {400, "BadDeviceToken", true},
		{400, "DeviceTokenNotForTopic", true}, {400, "BadTopic", false}, {403, "InvalidProviderToken", false},
		{429, "TooManyRequests", false}, {503, "ServiceUnavailable", false},
	} {
		a.refuse(c.status, c.reason)
		err := a.client.Wake(context.Background(), token)
		if err == nil || errors.Is(err, ErrDead) != c.dead {
			t.Errorf("%d %s: %v", c.status, c.reason, err)
		}
		if !strings.Contains(err.Error(), c.reason) {
			t.Errorf("the reason %s is lost: %v", c.reason, err)
		}
	}
}

func TestAnExpiredSignatureIsMadeAgain(t *testing.T) {
	a := start(t)
	a.refuse(403, "ExpiredProviderToken")
	a.client.Wake(context.Background(), token)
	first := a.seen[0].Header.Get("Authorization")
	a.answer = func(http.ResponseWriter) {}
	a.now = a.now.Add(time.Second)
	a.client.Wake(context.Background(), token)
	if a.seen[1].Header.Get("Authorization") == first {
		t.Error("the refused signature was used again")
	}
}

func TestErrorsDoNotNameThePhone(t *testing.T) {
	a := start(t)
	a.service.Close()
	err := a.client.Wake(context.Background(), token)
	if err == nil || strings.Contains(err.Error(), "abcdef") {
		t.Fatalf("error %v", err)
	}
	b := start(t)
	b.refuse(500, "abcdef0123 \\n strange")
	if err := b.client.Wake(context.Background(), token); err == nil || strings.Contains(err.Error(), "abcdef") {
		t.Fatalf("error %v", err)
	}
}

func TestRefusesAKeyThatIsNotOne(t *testing.T) {
	for _, key := range []string{"", "text", "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----\n"} {
		_, err := New(Config{Key: []byte(key), KeyID: "K", Team: "T", Topic: "a", Server: Production}, time.Now)
		if err == nil {
			t.Errorf("key %q accepted", key)
		}
	}
}
