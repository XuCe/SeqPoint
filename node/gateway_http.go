package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
)

func (g *gateway) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if r.Method == "GET" && r.URL.Path == "/healthz" {
		w.Header().Set("Content-Type", "application/json")
		fmt.Fprint(w, `{"ok":true}`)
		return
	}
	if strings.HasPrefix(r.URL.Path, "/.well-known/") {
		gatewayLinks(w, r)
		return
	}
	if r.URL.Path == "/v1/pair" || strings.HasPrefix(r.URL.Path, "/v1/pair/") {
		g.servePair(w, r)
		return
	}
	if r.Method == "GET" && (r.URL.Path == "/invite" || r.URL.Path == "/join") {
		g.serveInvitePage(w, r)
		return
	}
	if r.Method == "POST" && r.URL.Path == "/v1/enroll" {
		var c gatewayClaim
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&c); err != nil || !c.valid(g.origin) {
			http.Error(w, "invalid proof", 401)
			return
		}
		err := g.claim(c)
		if errors.Is(err, errUnauthorized) {
			http.Error(w, "denied", 403)
			return
		}
		if err != nil {
			http.Error(w, "registry unavailable", 503)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		fmt.Fprintf(w, `{"device":%q}`, c.Device)
		return
	}
	if r.Method == "GET" && r.URL.Path == "/v1/whoami" {
		addr := clientAddr(r)
		w.Header().Set("Content-Type", "application/json")
		ip := ""
		if addr.IsValid() {
			ip = addr.String()
		}
		json.NewEncoder(w).Encode(map[string]string{"ip": ip, "region": g.regions.lookup(addr)})
		return
	}
	if r.URL.Path == gatewayDevicesPath {
		g.serveDevices(w, r)
		return
	}
	if !strings.HasPrefix(r.URL.Path, "/seqpoint/relay/v2/") {
		http.NotFound(w, r)
		return
	}
	select {
	case g.slots <- struct{}{}:
		defer func() { <-g.slots }()
	default:
		http.Error(w, "busy", 503)
		return
	}
	g.mu.RLock()
	if g.registryFailed {
		g.mu.RUnlock()
		http.Error(w, "registry unavailable", 503)
		return
	}
	id := r.URL.Query().Get("vault")
	device := r.Header.Get("X-Seqpoint-Device")
	n := g.nodes[id]
	v := g.registry.Vaults[id]
	acquired := n != nil && n.acquire()
	g.mu.RUnlock()
	if !acquired {
		http.Error(w, "unauthorized", 401)
		return
	}
	defer n.release()
	if v.Devices[device] == "" || v.Revoked[device] {
		http.Error(w, "unauthorized", 401)
		return
	}
	if v.Paused {
		http.Error(w, "vault paused", 403)
		return
	}
	if r.Method == "PUT" || strings.HasSuffix(r.URL.Path, "/checkpoint") {
		if !gatewayHasRoom(g.directory) {
			http.Error(w, "disk reserve", 507)
			return
		}
	}
	n.ServeHTTP(w, r)
}
