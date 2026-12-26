package main

import (
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestGatewayAdminHTTPForm(t *testing.T) {
	g, err := openGateway(t.TempDir(), "http://gateway.test:8385")
	if err != nil {
		t.Fatal(err)
	}
	defer g.close()
	admin := g.admin("test-password")
	page := httptest.NewRequest("GET", "http://gateway.test:8386/", nil)
	page.SetBasicAuth("admin", "test-password")
	w := httptest.NewRecorder()
	admin.ServeHTTP(w, page)
	if w.Code != 200 || w.Header().Get("Referrer-Policy") != "same-origin" {
		t.Fatalf("HTTP form must retain its origin: status=%d policy=%q", w.Code, w.Header().Get("Referrer-Policy"))
	}
	for _, origin := range []string{"http://gateway.test:8386", "null", "http://other.test:8386", "http://gateway.test:8385"} {
		t.Run(origin, func(t *testing.T) {
			r := httptest.NewRequest("POST", "http://gateway.test:8386/", strings.NewReader("action=invite"))
			r.SetBasicAuth("admin", "test-password")
			r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
			r.Header.Set("Origin", origin)
			w := httptest.NewRecorder()
			admin.ServeHTTP(w, r)
			want := 403
			if origin == "http://gateway.test:8386" {
				want = 200
				if !strings.Contains(w.Body.String(), "http://gateway.test:8385/invite#gw.") {
					t.Fatal("invitation missing")
				}
				if !strings.Contains(w.Body.String(), "<svg ") {
					t.Fatal("inline QR SVG missing from generated invite")
				}
			}
			if w.Code != want {
				t.Fatalf("status=%d want=%d", w.Code, want)
			}
		})
	}
}

func TestGatewayAdminDeviceManageAndDeleteVault(t *testing.T) {
	g, err := openGateway(t.TempDir(), "http://gateway.test:8385")
	if err != nil {
		t.Fatal(err)
	}
	defer g.close()
	link, err := g.manage(url.Values{"action": {"invite"}})
	if err != nil {
		t.Fatal(err)
	}
	vault := strings.Repeat("d", 43)
	key := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{9}, 32))
	pub := base64.StdEncoding.EncodeToString(key.Public().(ed25519.PublicKey))
	dev, _ := gatewayKey(pub)
	if err := g.claim(gatewayClaim{Folder: vault, Device: dev, PublicKey: pub, Invite: strings.Split(link, "#gw.")[1]}); err != nil {
		t.Fatal(err)
	}
	// 管理端撤销再解除撤销。
	if _, err := g.manage(url.Values{"action": {"revoke_device"}, "vault": {vault}, "device": {dev}}); err != nil {
		t.Fatal(err)
	}
	if !g.registry.Vaults[vault].Revoked[dev] {
		t.Fatal("expected device to be revoked")
	}
	if _, err := g.manage(url.Values{"action": {"unrevoke_device"}, "vault": {vault}, "device": {dev}}); err != nil {
		t.Fatal(err)
	}
	if g.registry.Vaults[vault].Revoked[dev] {
		t.Fatal("expected device to be unrevoked")
	}
	// 清理过期邀请。
	g.registry.Invites["expired12345"] = gatewayTicket{Expires: time.Now().Add(-time.Hour)}
	if _, err := g.manage(url.Values{"action": {"clean_invites"}}); err != nil {
		t.Fatal(err)
	}
	if _, ok := g.registry.Invites["expired12345"]; ok {
		t.Fatal("expired invite not cleaned")
	}
	// 删除资料库校验前 8 位确认码。
	if _, err := g.manage(url.Values{"action": {"delete_vault"}, "vault": {vault}, "confirm": {"wrong"}}); err == nil {
		t.Fatal("expected confirmation mismatch error")
	}
	if _, err := g.manage(url.Values{"action": {"delete_vault"}, "vault": {vault}, "confirm": {vault[:8]}}); err != nil {
		t.Fatal(err)
	}
	if _, ok := g.registry.Vaults[vault]; ok {
		t.Fatal("vault still in registry after deletion")
	}
}

func TestGatewayLandingPagesAndHealth(t *testing.T) {
	g, err := openGateway(t.TempDir(), "http://gateway.test:8385")
	if err != nil {
		t.Fatal(err)
	}
	defer g.close()
	w := httptest.NewRecorder()
	g.ServeHTTP(w, httptest.NewRequest("GET", "/healthz", nil))
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"ok":true`) {
		t.Fatalf("healthz failed: %d %s", w.Code, w.Body.String())
	}
	w = httptest.NewRecorder()
	g.ServeHTTP(w, httptest.NewRequest("GET", "/invite", nil))
	if w.Code != 200 || !strings.Contains(w.Body.String(), "7 天内有效") {
		t.Fatalf("invite page missing 7-day copy: %d", w.Code)
	}
	w = httptest.NewRecorder()
	g.ServeHTTP(w, httptest.NewRequest("GET", "/join", nil))
	if w.Code != 200 || !strings.Contains(w.Body.String(), "10 分钟内有效") {
		t.Fatalf("join page missing 10-minute copy: %d", w.Code)
	}
}
