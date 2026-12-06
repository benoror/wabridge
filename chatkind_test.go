package main

import (
	"strings"
	"testing"

	"go.mau.fi/whatsmeow/types"
)

func TestChatKind(t *testing.T) {
	cases := map[string]string{
		"111@s.whatsapp.net":            "dm",
		"222@lid":                       "dm",
		"120363000000000000@g.us":       "group",
		"120363000000000001@newsletter": "newsletter",
		"status@broadcast":              "broadcast",
		"x@example.org":                 "other",
	}
	for raw, want := range cases {
		j, err := types.ParseJID(raw)
		if err != nil {
			t.Fatalf("parse %q: %v", raw, err)
		}
		got := chatKind(j)
		if got != want {
			t.Errorf("chatKind(%q) = %q, want %q", raw, got, want)
		}
		if strings.Contains(got, j.User) {
			t.Errorf("chatKind(%q) leaks the user part", raw)
		}
	}
}
