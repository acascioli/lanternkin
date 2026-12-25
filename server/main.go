// Command server runs the service that relays sealed positions between phones.
package main

import (
	"context"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"text/tabwriter"
	"time"

	"github.com/acascioli/porchlight/server/internal/api"
	"github.com/acascioli/porchlight/server/internal/push"
	"github.com/acascioli/porchlight/server/internal/store"
)

const (
	usage = `usage:
  server serve          answer the phones
  server invite         print a code that registers the first phone, valid for one hour
  server backup <dir>   save phones and shares, and drop backups older than 14 days
  server list           list the phones: code, state, shares, last position received
  server remove <code>  remove a lost phone with its shares and positions

Environment: DATABASE (required), LISTEN (default 127.0.0.1:8788)
To wake the iPhones, all four: APNS_KEY (path of the .p8 file), APNS_KEY_ID,
APNS_TEAM, APNS_TOPIC (identifier of the app)`

	firstInviteLife = time.Hour
	cleanEvery      = 10 * time.Second
	backupLife      = 14 * 24 * time.Hour
	backupName      = "backup-20060102T150405Z.db"
)

func main() {
	log.SetFlags(0)
	if err := run(os.Args[1:]); err != nil {
		log.Fatal(err)
	}
}

func run(args []string) error {
	path := os.Getenv("DATABASE")
	if len(args) == 0 || path == "" {
		return errors.New(usage)
	}
	s, err := store.Open(path, time.Now)
	if err != nil {
		return err
	}
	defer s.Close()
	switch {
	case args[0] == "serve" && len(args) == 1:
		return serve(s)
	case args[0] == "invite" && len(args) == 1:
		code, _, err := s.NewInvite(firstInviteLife)
		if err == nil {
			fmt.Printf("%s\nvalid for one hour, once\n", hex.EncodeToString(code))
		}
		return err
	case args[0] == "backup" && len(args) == 2:
		return backup(s, args[1], time.Now())
	case args[0] == "list" && len(args) == 1:
		return list(s, os.Stdout)
	case args[0] == "remove" && len(args) == 2:
		return remove(s, args[1])
	}
	return errors.New(usage)
}

func serve(s *store.Store) error {
	stop, cancel := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer cancel()
	address := os.Getenv("LISTEN")
	if address == "" {
		address = "127.0.0.1:8788"
	}
	pusher, err := pusher(os.Getenv)
	if err != nil {
		return err
	}
	server := &http.Server{
		Addr: address, Handler: api.New(s, time.Now, log.Default(), pusher),
		ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 15 * time.Second,
		WriteTimeout: 15 * time.Second, MaxHeaderBytes: 8 << 10,
		// Longer than Caddy keeps a connection, so that it never reuses a closed one.
		IdleTimeout: 5 * time.Minute,
	}
	failed := make(chan error, 1)
	go func() { failed <- server.ListenAndServe() }()

	ticker := time.NewTicker(cleanEvery)
	defer ticker.Stop()
	var last string
	for {
		var problem string
		if err := s.Clean(); err != nil {
			problem = err.Error()
		}
		if problem != "" && problem != last {
			log.Printf("clean-up: %s", problem)
		}
		last = problem
		select {
		case <-ticker.C:
		case err := <-failed:
			return err
		case <-stop.Done():
			finish, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer cancel()
			return server.Shutdown(finish)
		}
	}
}

// pusher returns nil when nothing is configured. Half a configuration is a mistake.
func pusher(setting func(string) string) (api.Pusher, error) {
	path, id, team, topic := setting("APNS_KEY"), setting("APNS_KEY_ID"), setting("APNS_TEAM"), setting("APNS_TOPIC")
	if path+id+team+topic == "" {
		return nil, nil
	}
	if path == "" || id == "" || team == "" || topic == "" {
		return nil, errors.New("APNS_KEY, APNS_KEY_ID, APNS_TEAM and APNS_TOPIC go together")
	}
	key, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	client, err := push.New(push.Config{Key: key, KeyID: id, Team: team, Topic: topic, Server: push.Production}, time.Now)
	if err != nil {
		return nil, err
	}
	return client, nil
}

func backup(s *store.Store, dir string, now time.Time) error {
	if err := s.Backup(filepath.Join(dir, now.UTC().Format(backupName))); err != nil {
		return err
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return err
	}
	for _, e := range entries {
		made, err := time.Parse(backupName, e.Name())
		if err != nil || now.Sub(made) <= backupLife {
			continue
		}
		if err := os.Remove(filepath.Join(dir, e.Name())); err != nil {
			return err
		}
	}
	return nil
}

// codeLength is enough to tell apart the phones of a family.
const codeLength = 8

func list(s *store.Store, out io.Writer) error {
	devices, err := s.Devices()
	if err != nil {
		return err
	}
	table := tabwriter.NewWriter(out, 0, 0, 2, ' ', 0)
	fmt.Fprintln(table, "CODE\tSTATE\tSHARES\tLAST POSITION")
	for _, d := range devices {
		sent := "none"
		if !d.LastSent.IsZero() {
			sent = d.LastSent.Format("2006-01-02 15:04 MST")
		}
		fmt.Fprintf(table, "%s\t%s\t%d\t%s\n", hex.EncodeToString(d.ID[:])[:codeLength], d.State, d.Shares, sent)
	}
	return table.Flush()
}

// remove takes the code shown by list, or a longer part of the id when two
// phones begin alike.
func remove(s *store.Store, code string) error {
	if len(code) < codeLength {
		return fmt.Errorf("the code has at least %d characters: see server list", codeLength)
	}
	devices, err := s.Devices()
	if err != nil {
		return err
	}
	var found []store.ID
	var names []string
	for _, d := range devices {
		if name := hex.EncodeToString(d.ID[:]); strings.HasPrefix(name, strings.ToLower(code)) {
			found, names = append(found, d.ID), append(names, name)
		}
	}
	switch len(found) {
	case 0:
		return errors.New("no phone has this code")
	case 1:
		return s.DeleteDevice(found[0])
	}
	return fmt.Errorf("more than one phone begins with this code, write more of it: %s", strings.Join(names, ", "))
}
