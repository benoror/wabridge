package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"

	waE2E "go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	"google.golang.org/protobuf/proto"
)

func TestValidProfileName(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	for _, p := range []string{"work", "my-bot_1.2", "a", "A0", strings.Repeat("a", 64)} {
		if !validProfileName(p) {
			t.Errorf("valid profile %q rejected", p)
		}
	}
	for _, p := range []string{"../evil", "a/b", `a\b`, ".", "..", "", "/abs", "-x", ".hidden", "_x", "a b", "a\x00b", "a\nb", strings.Repeat("a", 65), "~"} {
		if validProfileName(p) {
			t.Errorf("invalid profile %q accepted", p)
		}
	}
}

func TestProfileDirRejectsTraversalBeforeMkdir(t *testing.T) {
	// profileDir dies (os.Exit) on bad names; covered by the CLI check. Here: a bad name must not
	// be creatable through the validator, and a good name lands inside the base dir.
	home := t.TempDir()
	t.Setenv("HOME", home)
	d := profileDir("work")
	if d != filepath.Join(home, ".whatsapp-bridge", "work") {
		t.Fatalf("profileDir = %s", d)
	}
}

func TestLocationClassificationLogHasNoCoordinates(t *testing.T) {
	dir := t.TempDir()
	var logs []string
	var lines []map[string]any
	ss := &SeenSet{Path: filepath.Join(dir, "seen.log")}
	ss.Load()
	defer ss.Close()
	p := &MsgPipe{Seen: ss, Gate: &ReplayGate{},
		Write:  func(x any) { lines = append(lines, x.(map[string]any)) },
		Log:    func(format string, a ...any) { logs = append(logs, fmt.Sprintf(format, a...)) },
		Notify: func(string, string) {}, Settle: func(time.Duration) {},
	}
	lat, lng := 25.123456, -100.654321
	v := &events.Message{
		Info:    types.MessageInfo{MessageSource: types.MessageSource{Chat: types.NewJID("1", types.DefaultUserServer)}, ID: "LOC1", Timestamp: time.Now()},
		Message: &waE2E.Message{LocationMessage: &waE2E.LocationMessage{DegreesLatitude: proto.Float64(lat), DegreesLongitude: proto.Float64(lng)}},
	}
	v.Info.Type = "text"
	p.handle(v, false)
	all := strings.Join(logs, "\n")
	if !strings.Contains(all, "classified location") {
		t.Fatalf("expected classification log, got: %q", all)
	}
	for _, bad := range []string{"25.12", "100.65", "lat", "lng"} {
		if strings.Contains(all, bad) {
			t.Errorf("log leaks %q: %q", bad, all)
		}
	}
}

func TestCheckWebhookURL(t *testing.T) {
	cases := []struct {
		url, key string
		wantErr  bool
		wantWarn bool
	}{
		{"http://127.0.0.1:8787/wake", "k", false, false},
		{"http://127.0.0.1:8787/wake", "", false, true},
		{"http://localhost:8787/wake", "k", false, false},
		{"http://[::1]:8787/wake", "k", false, false},
		{"http://127.0.0.2/wake", "", false, true},
		{"https://example.com/hook", "k", false, false},
		{"https://example.com/hook", "", false, true},
		{"http://example.com/hook", "k", true, false},
		{"http://example.com/hook", "", true, false},
		{"http://localhost.example.com/hook", "k", true, false},
		{"file:///etc/passwd", "", true, false},
		{"ftp://example.com/hook", "k", true, false},
		{"example.com/hook", "", true, false},
		{"://bad", "", true, false},
	}
	for _, c := range cases {
		w, err := checkWebhookURL(c.url, c.key)
		if (err != nil) != c.wantErr {
			t.Errorf("%s key=%v: err=%v, wantErr=%v", c.url, c.key != "", err, c.wantErr)
		}
		if (w != "") != c.wantWarn {
			t.Errorf("%s key=%v: warn=%q, wantWarn=%v", c.url, c.key != "", w, c.wantWarn)
		}
		if err != nil && strings.Contains(err.Error(), "example.com") {
			t.Errorf("error leaks URL: %v", err)
		}
	}
}

func TestAppendBridgeLogPerms(t *testing.T) {
	dir := t.TempDir()
	old := syscall.Umask(0o022)
	defer syscall.Umask(old)
	appendBridgeLog(dir, "one")
	p := filepath.Join(dir, "bridge.log")
	if st, err := os.Stat(p); err != nil || st.Mode().Perm() != 0o600 {
		t.Fatalf("new bridge.log mode: %v %v", st.Mode().Perm(), err)
	}
	if err := os.Chmod(p, 0o644); err != nil {
		t.Fatal(err)
	}
	appendBridgeLog(dir, "two")
	if st, _ := os.Stat(p); st.Mode().Perm() != 0o600 {
		t.Fatalf("existing bridge.log not tightened: %v", st.Mode().Perm())
	}
}
