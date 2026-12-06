package main

import "go.mau.fi/whatsmeow/types"

// chatKind names the kind of chat a JID points at without revealing it. Log lines use this
// instead of the JID, because a direct-chat JID is the contact's phone number.
func chatKind(j types.JID) string {
	switch j.Server {
	case types.GroupServer:
		return "group"
	case types.DefaultUserServer, types.HiddenUserServer:
		return "dm"
	case types.NewsletterServer:
		return "newsletter"
	case types.BroadcastServer:
		return "broadcast"
	}
	return "other"
}
