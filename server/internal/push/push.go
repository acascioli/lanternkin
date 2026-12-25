// Package push asks Apple to wake an iPhone, or to show its owner that somebody
// asks where they are. Apple learns that the phone received a request, and when.
package push

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"sync"
	"time"
)

// Production serves TestFlight and the App Store.
const Production = "https://api.push.apple.com"

const (
	wakeLife  = 15 * time.Minute
	alertLife = time.Hour
	// Apple accepts a signature for an hour, and no more than one every 20 minutes.
	signatureLife = 40 * time.Minute
	timeout       = 10 * time.Second

	wakeBody = `{"aps":{"content-available":1}}`
	// The texts are in the app, in the language of the phone.
	alertBody = `{"aps":{"alert":{"title-loc-key":"ask.title","loc-key":"ask.body"},"sound":"default"}}`
)

// ErrDead means that this phone can no longer be reached with this token.
var ErrDead = errors.New("the token is no longer valid")

type Config struct {
	Key                        []byte // the .p8 file
	KeyID, Team, Topic, Server string
}

type Client struct {
	config Config
	key    *ecdsa.PrivateKey
	http   *http.Client
	now    func() time.Time

	mu        sync.Mutex
	signature string
	signedAt  time.Time
}

func New(config Config, now func() time.Time) (*Client, error) {
	block, _ := pem.Decode(config.Key)
	if block == nil {
		return nil, errors.New("the APNs key is not a .p8 file")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, errors.New("the APNs key cannot be read")
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok || key.Curve != elliptic.P256() {
		return nil, errors.New("the APNs key is not of the expected kind")
	}
	config.Key = nil
	return &Client{
		config: config, key: key, now: now,
		http: &http.Client{Timeout: timeout, Transport: &http.Transport{ForceAttemptHTTP2: true, IdleConnTimeout: 30 * time.Minute}},
	}, nil
}

// Wake gives the app a few seconds in the background, if iOS agrees.
func (c *Client) Wake(ctx context.Context, token []byte) error {
	return c.send(ctx, token, wakeBody, wakeLife, map[string]string{"apns-push-type": "background", "apns-priority": "5"})
}

// Alert shows a notification.
func (c *Client) Alert(ctx context.Context, token []byte) error {
	return c.send(ctx, token, alertBody, alertLife, map[string]string{
		"apns-push-type": "alert", "apns-priority": "10", "apns-collapse-id": "ask",
	})
}

func (c *Client) send(ctx context.Context, token []byte, body string, life time.Duration, headers map[string]string) error {
	signature, err := c.sign()
	if err != nil {
		return err
	}
	request, err := http.NewRequestWithContext(ctx, "POST", c.config.Server+"/3/device/"+hex.EncodeToString(token), bytes.NewReader([]byte(body)))
	if err != nil {
		return errors.New("the request to Apple cannot be made")
	}
	for name, value := range headers {
		request.Header.Set(name, value)
	}
	request.Header.Set("apns-topic", c.config.Topic)
	request.Header.Set("apns-expiration", strconv.FormatInt(c.now().Add(life).Unix(), 10))
	request.Header.Set("Authorization", "bearer "+signature)

	answer, err := c.http.Do(request)
	if err != nil {
		// The address in the error would name the phone.
		var withAddress *url.Error
		if errors.As(err, &withAddress) {
			err = withAddress.Err
		}
		return fmt.Errorf("Apple cannot be reached: %w", err)
	}
	defer answer.Body.Close()
	content, _ := io.ReadAll(io.LimitReader(answer.Body, 4<<10))
	if answer.StatusCode == http.StatusOK {
		return nil
	}
	reason := reasonIn(content)
	switch {
	case answer.StatusCode == http.StatusGone, reason == "BadDeviceToken", reason == "DeviceTokenNotForTopic":
		return fmt.Errorf("%w: %s", ErrDead, reason)
	case reason == "ExpiredProviderToken":
		c.mu.Lock()
		if c.signature == signature {
			c.signature = ""
		}
		c.mu.Unlock()
	}
	return fmt.Errorf("Apple refused: %d %s", answer.StatusCode, reason)
}

var word = regexp.MustCompile(`^[A-Za-z]{1,40}$`)

// reasonIn returns only what looks like a reason of Apple: it goes to the log.
func reasonIn(content []byte) string {
	var answer struct{ Reason string }
	if json.Unmarshal(content, &answer) != nil || !word.MatchString(answer.Reason) {
		return "(no reason)"
	}
	return answer.Reason
}

func (c *Client) sign() (string, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	now := c.now()
	if age := now.Sub(c.signedAt); c.signature != "" && age >= 0 && age < signatureLife {
		return c.signature, nil
	}
	head, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": c.config.KeyID})
	claims, _ := json.Marshal(map[string]any{"iss": c.config.Team, "iat": now.Unix()})
	text := base64.RawURLEncoding.EncodeToString(head) + "." + base64.RawURLEncoding.EncodeToString(claims)
	sum := sha256.Sum256([]byte(text))
	r, s, err := ecdsa.Sign(rand.Reader, c.key, sum[:])
	if err != nil {
		return "", err
	}
	raw := make([]byte, 64)
	r.FillBytes(raw[:32])
	s.FillBytes(raw[32:])
	c.signature, c.signedAt = text+"."+base64.RawURLEncoding.EncodeToString(raw), now
	return c.signature, nil
}
